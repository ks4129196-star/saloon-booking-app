import { Router } from 'express';
import { z } from 'zod';

import { currentUser, requireAuth, requireRole } from '../auth/rbac.js';
import { bookingInclude } from '../bookings/service.js';
import { prisma } from '../db.js';
import {
  BookingStatus,
  ComplaintStatus,
  PaymentStatus,
  Role,
  SubscriptionStatus,
} from '../generated/prisma/enums.js';
import { forbidden, notFound } from '../lib/errors.js';
import { localDate, zonedInstant } from '../lib/time.js';
import { bookingJson, profileJson } from '../lib/serialize.js';
import { reportJson } from '../reports/routes.js';

const STATS_TIME_ZONE = 'Asia/Kolkata';

const roleBody = z.object({ role: z.enum(Role) });

const userFilter = z.object({
  role: z.enum(Role).optional(),
  q: z.string().trim().max(100).optional(),
});

const bookingFilter = z.object({
  status: z.enum(BookingStatus).optional(),
  salon_id: z.coerce.number().int().positive().optional(),
  limit: z.coerce.number().int().min(1).max(500).default(200),
});

const reportFilter = z.object({
  status: z.enum(ComplaintStatus).optional(),
  limit: z.coerce.number().int().min(1).max(500).default(200),
});

const reportUpdate = z.object({
  status: z.enum(ComplaintStatus),
  admin_notes: z.string().trim().max(2000).optional(),
});

const subscriptionUpdate = z
  .object({
    status: z.enum(SubscriptionStatus),
    trial_ends_at: z.iso.datetime({ offset: true }).optional(),
    current_period_end: z.iso.datetime({ offset: true }).optional(),
    admin_note: z.string().trim().max(1000).optional(),
  })
  .refine(
    (body) =>
      body.status !== SubscriptionStatus.active ||
      body.current_period_end !== undefined,
    { message: 'Set the paid-through date when activating a subscription.' },
  )
  .refine(
    (body) =>
      body.status !== SubscriptionStatus.trial ||
      body.trial_ends_at !== undefined,
    { message: 'Set the trial end date when starting a trial.' },
  );

/** Admin-only: everything here needs the admin role. */
export const adminRouter = Router();
adminRouter.use(requireAuth, requireRole(Role.admin));

function userId(raw: unknown): string {
  const id = z.uuid().safeParse(raw);
  if (!id.success) throw notFound('User not found.');
  return id.data;
}

/** Headline numbers for the admin dashboard. */
adminRouter.get('/stats', async (_req, res) => {
  // "Today" is the day in India, where the salons are (their default zone).
  const dayStart = zonedInstant(localDate(new Date(), STATS_TIME_ZONE), 0, STATS_TIME_ZONE);
  const dayEnd = new Date(dayStart.getTime() + 86_400_000);

  const [roles, salons, salonsWithoutOwner, statuses, today, paid, refundsDue, openReports, activeSubscriptions, activeTrials] = await Promise.all([
    prisma.user.groupBy({ by: ['role'], _count: { _all: true } }),
    prisma.salon.count(),
    prisma.salon.count({ where: { ownerId: null } }),
    prisma.booking.groupBy({ by: ['status'], _count: { _all: true } }),
    prisma.booking.count({
      where: { slotStart: { gte: dayStart, lt: dayEnd }, status: BookingStatus.confirmed },
    }),
    prisma.booking.aggregate({ where: { paymentStatus: PaymentStatus.paid }, _sum: { total: true } }),
    prisma.booking.count({ where: { paymentStatus: PaymentStatus.refund_due } }),
    prisma.customerReport.count({ where: { status: { in: [ComplaintStatus.open, ComplaintStatus.in_review] } } }),
    prisma.salonSubscription.count({
      where: {
        status: SubscriptionStatus.active,
        currentPeriodEnd: { gt: new Date() },
      },
    }),
    prisma.salonSubscription.count({
      where: { status: SubscriptionStatus.trial, trialEndsAt: { gt: new Date() } },
    }),
  ]);

  const users = { customer: 0, owner: 0, admin: 0, staff: 0 } as Record<Role, number>;
  for (const row of roles) users[row.role] = row._count._all;
  const bookings = { confirmed: 0, pending_payment: 0, cancelled: 0, expired: 0 } as Record<BookingStatus, number>;
  for (const row of statuses) bookings[row.status] = row._count._all;

  res.json({
    users: {
      ...users,
      total: users.customer + users.owner + users.admin + users.staff,
    },
    salons: { total: salons, without_owner: salonsWithoutOwner },
    bookings: {
      ...bookings,
      total: Object.values(bookings).reduce((a, b) => a + b, 0),
      today,
    },
    revenue_paid_online: paid._sum.total ?? 0,
    refunds_due: refundsDue,
    reports_open: openReports,
    subscriptions: {
      active: activeSubscriptions,
      trial: activeTrials,
    },
  });
});

/** Every user; optionally only one role, or matching a search. */
adminRouter.get('/users', async (req, res) => {
  const filter = userFilter.parse(req.query);
  const users = await prisma.user.findMany({
    where: {
      ...(filter.role ? { role: filter.role } : {}),
      ...(filter.q
        ? {
            OR: [
              { email: { contains: filter.q, mode: 'insensitive' as const } },
              { fullName: { contains: filter.q, mode: 'insensitive' as const } },
            ],
          }
        : {}),
    },
    orderBy: { email: 'asc' },
  });
  res.json(users.map(profileJson));
});

/** Admins cannot change their own role, so the app never loses its last admin by accident. */
adminRouter.patch('/users/:id/role', async (req, res) => {
  const body = roleBody.parse(req.body);
  const id = userId(req.params.id);
  if (id === currentUser(req).id) throw forbidden('You cannot change your own role.');

  const user = await prisma.user.findUnique({ where: { id } });
  if (!user) throw notFound('User not found.');
  // Staff memberships only mean something while the role is staff.
  const updated = await prisma.$transaction(async (tx) => {
    if (body.role !== Role.staff) await tx.salonStaff.deleteMany({ where: { userId: user.id } });
    return tx.user.update({ where: { id: user.id }, data: { role: body.role } });
  });
  res.json(profileJson(updated));
});

/**
 * Deletes an account. Their bookings and sign-in sessions go with it; salons
 * they owned stay, without an owner, for an admin to reassign. Admins cannot
 * delete themselves.
 */
adminRouter.delete('/users/:id', async (req, res) => {
  const id = userId(req.params.id);
  if (id === currentUser(req).id) throw forbidden('You cannot delete your own account.');

  const user = await prisma.user.findUnique({ where: { id } });
  if (!user) throw notFound('User not found.');
  await prisma.user.delete({ where: { id } });
  res.status(204).end();
});

/** Bookings across every salon, newest appointment first. */
adminRouter.get('/bookings', async (req, res) => {
  const filter = bookingFilter.parse(req.query);
  const bookings = await prisma.booking.findMany({
    where: {
      ...(filter.status ? { status: filter.status } : {}),
      ...(filter.salon_id ? { salonId: filter.salon_id } : {}),
    },
    include: bookingInclude,
    orderBy: { slotStart: 'desc' },
    take: filter.limit,
  });
  res.json(bookings.map(bookingJson));
});

adminRouter.get('/reports', async (req, res) => {
  const filter = reportFilter.parse(req.query);
  const reports = await prisma.customerReport.findMany({
    where: filter.status ? { status: filter.status } : {},
    select: {
      id: true,
      subject: true,
      message: true,
      status: true,
      adminNotes: true,
      createdAt: true,
      updatedAt: true,
      customer: { select: { id: true, email: true, fullName: true } },
      salon: { select: { id: true, name: true } },
      booking: { select: { id: true, slotStart: true, status: true } },
    },
    orderBy: { createdAt: 'desc' },
    take: filter.limit,
  });
  res.json(reports.map(reportJson));
});

adminRouter.patch('/reports/:id', async (req, res) => {
  const id = z.uuid().safeParse(req.params.id);
  if (!id.success) throw notFound('Report not found.');
  const body = reportUpdate.parse(req.body);
  const report = await prisma.customerReport.update({
    where: { id: id.data },
    data: {
      status: body.status,
      ...(body.admin_notes === undefined ? {} : { adminNotes: body.admin_notes }),
    },
    select: {
      id: true,
      subject: true,
      message: true,
      status: true,
      adminNotes: true,
      createdAt: true,
      updatedAt: true,
      customer: { select: { id: true, email: true, fullName: true } },
      salon: { select: { id: true, name: true } },
      booking: { select: { id: true, slotStart: true, status: true } },
    },
  });
  res.json(reportJson(report));
});

adminRouter.get('/subscriptions', async (_req, res) => {
  const subscriptions = await prisma.salonSubscription.findMany({
    include: {
      salon: {
        select: {
          id: true,
          name: true,
          owner: { select: { id: true, email: true, fullName: true } },
        },
      },
    },
    orderBy: [{ status: 'asc' }, { trialEndsAt: 'asc' }],
  });
  const now = new Date();
  res.json(
    subscriptions.map((subscription) => {
      const expired =
        (subscription.status === SubscriptionStatus.trial &&
          subscription.trialEndsAt <= now) ||
        (subscription.status === SubscriptionStatus.active &&
          (!subscription.currentPeriodEnd ||
            subscription.currentPeriodEnd <= now));
      return {
        salon_id: subscription.salonId,
        salon_name: subscription.salon.name,
        owner: subscription.salon.owner,
        plan_name: subscription.planName,
        monthly_price: subscription.monthlyPrice,
        status: expired ? SubscriptionStatus.expired : subscription.status,
        trial_ends_at: subscription.trialEndsAt.toISOString(),
        current_period_end:
          subscription.currentPeriodEnd?.toISOString() ?? null,
        admin_note: subscription.adminNote,
      };
    }),
  );
});

adminRouter.patch('/subscriptions/:salonId', async (req, res) => {
  const salonId = Number(req.params.salonId);
  if (!Number.isInteger(salonId) || salonId <= 0) {
    throw notFound('Salon subscription not found.');
  }
  const body = subscriptionUpdate.parse(req.body);
  const salon = await prisma.salon.findUnique({
    where: { id: salonId },
    select: { id: true },
  });
  if (!salon) throw notFound('Salon subscription not found.');

  const trialEndsAt = body.trial_ends_at
    ? new Date(body.trial_ends_at)
    : undefined;
  const currentPeriodEnd = body.current_period_end
    ? new Date(body.current_period_end)
    : undefined;
  if (
    (trialEndsAt && trialEndsAt <= new Date()) ||
    (currentPeriodEnd && currentPeriodEnd <= new Date())
  ) {
    throw forbidden('The access end date must be in the future.');
  }

  const subscription = await prisma.salonSubscription.upsert({
    where: { salonId },
    create: {
      salonId,
      status: body.status,
      trialEndsAt:
        trialEndsAt ?? new Date(Date.now() + 14 * 86_400_000),
      currentPeriodEnd:
        body.status === SubscriptionStatus.active ? currentPeriodEnd : null,
      ...(body.admin_note === undefined ? {} : { adminNote: body.admin_note }),
    },
    update: {
      status: body.status,
      ...(trialEndsAt ? { trialEndsAt } : {}),
      currentPeriodEnd:
        body.status === SubscriptionStatus.active ? currentPeriodEnd : null,
      ...(body.admin_note === undefined ? {} : { adminNote: body.admin_note }),
    },
  });
  res.json({
    salon_id: subscription.salonId,
    status: subscription.status,
    trial_ends_at: subscription.trialEndsAt.toISOString(),
    current_period_end:
      subscription.currentPeriodEnd?.toISOString() ?? null,
    monthly_price: subscription.monthlyPrice,
    admin_note: subscription.adminNote,
  });
});
