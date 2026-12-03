import type { RequestHandler } from 'express';

import { prisma } from '../db.js';
import { Role } from '../generated/prisma/enums.js';
import type { User } from '../generated/prisma/client.js';
import { forbidden, unauthorized } from '../lib/errors.js';
import { verifyAccessToken } from './tokens.js';

declare global {
  // eslint-disable-next-line @typescript-eslint/no-namespace
  namespace Express {
    interface Request {
      user?: User;
    }
  }
}

/**
 * Requires a valid access token. The user (and their current role) is loaded
 * from the database on every request, so a role change applies immediately.
 */
export const requireAuth: RequestHandler = async (req, _res, next) => {
  const header = req.headers.authorization ?? '';
  const token = header.startsWith('Bearer ') ? header.slice(7) : '';
  if (!token) throw unauthorized();

  const user = await prisma.user.findUnique({ where: { id: verifyAccessToken(token) } });
  if (!user) throw unauthorized();
  req.user = user;
  next();
};

/** Allows only the listed roles. Use after [requireAuth]. */
export const requireRole =
  (...roles: Role[]): RequestHandler =>
  (req, _res, next) => {
    if (!req.user || !roles.includes(req.user.role)) throw forbidden();
    next();
  };

/** The signed-in user. Only call in handlers behind [requireAuth]. */
export function currentUser(req: Express.Request): User {
  if (!req.user) throw unauthorized();
  return req.user;
}

/** Admins manage every salon; owners manage the salons they own. */
export function canManageSalon(user: User, salon: { ownerId: string | null }): boolean {
  return user.role === Role.admin || (user.role === Role.owner && salon.ownerId === user.id);
}

/**
 * Who may run a salon day to day: the queue (call, start, complete, no-show,
 * walk-ins), chair status and the bookings list. Everyone who manages it,
 * plus the staff added to it. Staff cannot edit the salon itself.
 */
export async function canRunSalon(user: User, salon: { id: number; ownerId: string | null }): Promise<boolean> {
  if (user.role === Role.admin) return true;
  if (user.role === Role.owner && salon.ownerId === user.id) return hasSalonAccess(salon.id);
  if (user.role !== Role.staff) return false;
  const member = await prisma.salonStaff.findUnique({
    where: { salonId_userId: { salonId: salon.id, userId: user.id } },
  });
  return member !== null && (await hasSalonAccess(salon.id));
}

/** A salon can operate during its free trial or a current admin-approved period. */
export async function hasSalonAccess(salonId: number): Promise<boolean> {
  const subscription = await prisma.salonSubscription.findUnique({
    where: { salonId },
    select: { status: true, trialEndsAt: true, currentPeriodEnd: true },
  });
  if (!subscription) return false;
  const now = new Date();
  return (
    (subscription.status === 'trial' && subscription.trialEndsAt > now) ||
    (subscription.status === 'active' &&
      subscription.currentPeriodEnd !== null &&
      subscription.currentPeriodEnd > now)
  );
}

/**
 * A staff member who no longer works at any salon goes back to being a
 * customer, so a leftover role never grants anything.
 */
export async function demoteStaffWithoutSalons(userIds: string[]) {
  if (userIds.length === 0) return;
  await prisma.user.updateMany({
    where: { id: { in: userIds }, role: Role.staff, staffAt: { none: {} } },
    data: { role: Role.customer },
  });
}
