import { Router } from 'express';
import { z } from 'zod';

import { currentUser, requireAuth, requireRole } from '../auth/rbac.js';
import { bookingInclude } from '../bookings/service.js';
import { prisma } from '../db.js';
import { BookingStatus, PaymentStatus, Role } from '../generated/prisma/enums.js';
import { forbidden, notFound } from '../lib/errors.js';
import { localDate, zonedInstant } from '../lib/time.js';
import { bookingJson, profileJson } from '../lib/serialize.js';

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

  const [roles, salons, salonsWithoutOwner, statuses, today, paid, refundsDue] = await Promise.all([
    prisma.user.groupBy({ by: ['role'], _count: { _all: true } }),
    prisma.salon.count(),
    prisma.salon.count({ where: { ownerId: null } }),
    prisma.booking.groupBy({ by: ['status'], _count: { _all: true } }),
    prisma.booking.count({
      where: { slotStart: { gte: dayStart, lt: dayEnd }, status: BookingStatus.confirmed },
    }),
    prisma.booking.aggregate({ where: { paymentStatus: PaymentStatus.paid }, _sum: { total: true } }),
    prisma.booking.count({ where: { paymentStatus: PaymentStatus.refund_due } }),
  ]);

  const users = { customer: 0, owner: 0, admin: 0 } as Record<Role, number>;
  for (const row of roles) users[row.role] = row._count._all;
  const bookings = { confirmed: 0, pending_payment: 0, cancelled: 0, expired: 0 } as Record<BookingStatus, number>;
  for (const row of statuses) bookings[row.status] = row._count._all;

  res.json({
    users: { ...users, total: users.customer + users.owner + users.admin },
    salons: { total: salons, without_owner: salonsWithoutOwner },
    bookings: {
      ...bookings,
      total: Object.values(bookings).reduce((a, b) => a + b, 0),
      today,
    },
    revenue_paid_online: paid._sum.total ?? 0,
    refunds_due: refundsDue,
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
