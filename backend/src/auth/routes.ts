import bcrypt from 'bcryptjs';
import { Router } from 'express';
import { rateLimit } from 'express-rate-limit';
import { z } from 'zod';

import { config } from '../config.js';
import { prisma } from '../db.js';
import { CodePurpose, Role } from '../generated/prisma/enums.js';
import { ApiError, conflict, forbidden, notFound } from '../lib/errors.js';
import { profileJson } from '../lib/serialize.js';
import { acceptPendingStaffInvitations } from '../salons/staff-invitations.js';
import { consumeCode, sendCode } from './codes.js';
import { currentUser, requireAuth } from './rbac.js';
import { issueTokens, revokeRefreshToken, rotateRefreshToken } from './tokens.js';

const BCRYPT_ROUNDS = 12;

const email = z
  .string()
  .trim()
  .toLowerCase()
  .pipe(z.email({ message: 'Enter a valid email address.' }));
const password = z
  .string()
  .min(8, 'Use at least 8 characters.')
  .max(72, 'Use at most 72 characters.'); // bcrypt only reads 72 bytes
const code = z.string().trim().regex(/^\d{6}$/, 'Enter the 6-digit code from your email.');

const normalizePhone = (value: string) => {
  let digits = value.replace(/\D/g, '');
  if (value.trim().startsWith('00')) digits = digits.slice(2);
  if (digits.length === 10) digits = `${config.phoneDefaultCountryCode}${digits}`;
  else if (digits.length === 11 && digits.startsWith('0')) {
    digits = `${config.phoneDefaultCountryCode}${digits.slice(1)}`;
  }
  return /^\d{8,15}$/.test(digits) ? `+${digits}` : undefined;
};
const phone = z.string().trim().transform((value, context) => {
  const normalized = normalizePhone(value);
  if (!normalized) {
    context.addIssue({ code: 'custom', message: 'Enter a valid mobile number with country code.' });
    return z.NEVER;
  }
  return normalized;
});

const credentials = z.object({ email, password });
const phoneCredentials = z.object({ phone, password });

/**
 * Who can sign themselves up: customers, and shopkeepers (stored as the
 * `owner` role) who then add and run their own salon. Admin is never
 * self-assigned; an existing admin grants it under Users & roles.
 */
const selfServiceRole = z
  .enum(['customer', 'owner', 'shopkeeper'], {
    message: 'Choose customer or shopkeeper.',
  })
  .default('customer')
  .transform((role) => (role === 'customer' ? Role.customer : Role.owner));

const registration = credentials.extend({
  role: selfServiceRole,
  full_name: z.string().trim().max(80).optional(),
  phone: phone.optional(),
});
const emailOnly = z.object({ email });
const emailAndCode = z.object({ email, code });
const refreshBody = z.object({ refresh_token: z.string().min(1) });
const profileUpdate = z.object({
  full_name: z.string().trim().max(80).nullable().optional(),
  phone: phone.nullable().optional(),
});

// Slows down password guessing and email flooding from one address.
const authLimiter = rateLimit({
  windowMs: 15 * 60 * 1000,
  limit: 30,
  standardHeaders: 'draft-8',
  legacyHeaders: false,
  skip: () => config.env === 'test',
  message: { error: 'Too many attempts. Please wait a few minutes and try again.', code: 'rate_limited' },
});

export const authRouter = Router();

/**
 * Creates an account (or updates an unverified one) and emails a code. The
 * account is a customer unless `role` is `shopkeeper` (or `owner`).
 */
authRouter.post('/register', authLimiter, async (req, res) => {
  const body = registration.parse(req.body);
  const passwordHash = await bcrypt.hash(body.password, BCRYPT_ROUNDS);
  const fullName = body.full_name || null;

  const existing = await prisma.user.findUnique({ where: { email: body.email } });
  if (existing?.emailVerified) {
    throw conflict('An account with this email already exists. Log in instead.');
  }
  if (body.phone) {
    const phoneOwner = await prisma.user.findUnique({ where: { phone: body.phone }, select: { id: true } });
    if (phoneOwner && phoneOwner.id !== existing?.id) {
      throw conflict('This mobile number is already linked to another account.');
    }
  }
  // An unverified account was never used, so signing up again may change its type.
  const data = { passwordHash, role: body.role, fullName, phone: body.phone };
  const user = existing
    ? await prisma.user.update({ where: { id: existing.id }, data })
    : await prisma.user.create({ data: { email: body.email, ...data } });

  await sendCode(user, CodePurpose.signup);
  res.status(202).json({ message: `A verification code was sent to ${user.email}.` });
});

authRouter.post('/register/resend', authLimiter, async (req, res) => {
  const body = emailOnly.parse(req.body);
  const user = await prisma.user.findUnique({ where: { email: body.email } });
  if (!user) throw notFound('No account found for this email. Create an account first.');
  if (user.emailVerified) throw conflict('This email is already verified. Log in instead.');

  await sendCode(user, CodePurpose.signup);
  res.status(202).json({ message: `A new code has been sent to ${user.email}.` });
});

authRouter.post('/register/verify', authLimiter, async (req, res) => {
  const body = emailAndCode.parse(req.body);
  const user = await prisma.user.findUnique({ where: { email: body.email } });
  if (!user) throw notFound('No account found for this email. Create an account first.');

  await consumeCode(user.id, CodePurpose.signup, body.code);
  const verified = await prisma.user.update({
    where: { id: user.id },
    data: { emailVerified: true },
  });
  const signedIn = await acceptPendingStaffInvitations(verified.id, verified.email);
  res.json({ user: profileJson(signedIn ?? verified), ...(await issueTokens(user.id)) });
});

/** Emails a login code. Never creates an account. */
authRouter.post('/login/code', authLimiter, async (req, res) => {
  const body = emailOnly.parse(req.body);
  const user = await prisma.user.findUnique({ where: { email: body.email } });
  if (!user) throw notFound('No account found for this email. Create an account first.');

  await sendCode(user, CodePurpose.login);
  res.status(202).json({ message: `A login code was sent to ${user.email}.` });
});

/** Signs in with an emailed code. Also verifies the email if it was not yet. */
authRouter.post('/login/code/verify', authLimiter, async (req, res) => {
  const body = emailAndCode.parse(req.body);
  const user = await prisma.user.findUnique({ where: { email: body.email } });
  if (!user) throw notFound('No account found for this email. Create an account first.');

  await consumeCode(user.id, CodePurpose.login, body.code);
  const signedIn = user.emailVerified
    ? user
    : await prisma.user.update({ where: { id: user.id }, data: { emailVerified: true } });
  const verified = await acceptPendingStaffInvitations(signedIn.id, signedIn.email);
  res.json({ user: profileJson(verified ?? signedIn), ...(await issueTokens(user.id)) });
});

authRouter.post('/login', authLimiter, async (req, res) => {
  const body = credentials.parse(req.body);
  const user = await prisma.user.findUnique({ where: { email: body.email } });
  const ok = user ? await bcrypt.compare(body.password, user.passwordHash) : false;
  if (!user || !ok) throw new ApiError(401, 'Wrong email or password.', 'invalid_credentials');
  if (!user.emailVerified) {
    throw forbidden('Your email is not verified yet. Log in with an email code to verify it.');
  }
  res.json({ user: profileJson(user), ...(await issueTokens(user.id)) });
});

authRouter.post('/login/phone', authLimiter, async (req, res) => {
  const body = phoneCredentials.parse(req.body);
  const user = await prisma.user.findUnique({ where: { phone: body.phone } });
  const ok = user ? await bcrypt.compare(body.password, user.passwordHash) : false;
  if (!user || !ok) throw new ApiError(401, 'Wrong mobile number or password.', 'invalid_credentials');
  if (!user.emailVerified) {
    throw forbidden('Verify your account using the email code before logging in.');
  }
  res.json({ user: profileJson(user), ...(await issueTokens(user.id)) });
});

authRouter.post('/refresh', async (req, res) => {
  const body = refreshBody.parse(req.body);
  res.json(await rotateRefreshToken(body.refresh_token));
});

authRouter.post('/logout', async (req, res) => {
  const body = refreshBody.parse(req.body);
  await revokeRefreshToken(body.refresh_token);
  res.status(204).end();
});

// ----------------------------------- Me -------------------------------------

export const meRouter = Router();
meRouter.use(requireAuth);

meRouter.get('/', (req, res) => {
  res.json(profileJson(currentUser(req)));
});

/** Ids of the salons this user saved, newest first. */
meRouter.get('/favorites', async (req, res) => {
  const rows = await prisma.favorite.findMany({
    where: { userId: currentUser(req).id },
    orderBy: { createdAt: 'desc' },
    select: { salonId: true },
  });
  res.json(rows.map((r) => r.salonId));
});

const favoriteSalonId = (value: unknown) => {
  const id = Number(value);
  if (!Number.isInteger(id) || id <= 0) throw notFound('This salon no longer exists.');
  return id;
};

meRouter.put('/favorites/:salonId', async (req, res) => {
  const salonId = favoriteSalonId(req.params.salonId);
  if (!(await prisma.salon.findUnique({ where: { id: salonId }, select: { id: true } }))) {
    throw notFound('This salon no longer exists.');
  }
  const userId = currentUser(req).id;
  await prisma.favorite.upsert({
    where: { userId_salonId: { userId, salonId } },
    create: { userId, salonId },
    update: {},
  });
  res.status(204).end();
});

meRouter.delete('/favorites/:salonId', async (req, res) => {
  const salonId = favoriteSalonId(req.params.salonId);
  await prisma.favorite.deleteMany({ where: { userId: currentUser(req).id, salonId } });
  res.status(204).end();
});

meRouter.patch('/', async (req, res) => {
  const body = profileUpdate.parse(req.body);
  const current = currentUser(req);
  if (body.phone) {
    const phoneOwner = await prisma.user.findUnique({ where: { phone: body.phone }, select: { id: true } });
    if (phoneOwner && phoneOwner.id !== current.id) {
      throw conflict('This mobile number is already linked to another account.');
    }
  }
  const user = await prisma.user.update({
    where: { id: current.id },
    data: {
      ...(body.full_name === undefined ? {} : { fullName: body.full_name || null }),
      ...(body.phone === undefined ? {} : { phone: body.phone }),
    },
  });
  res.json(profileJson(user));
});
