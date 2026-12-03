import { Router } from 'express';
import { z } from 'zod';

import { currentUser, requireAuth } from '../auth/rbac.js';
import { prisma } from '../db.js';
import { badRequest, notFound } from '../lib/errors.js';

const reportBody = z.object({
  subject: z.enum(['service', 'staff', 'booking', 'payment', 'safety', 'other']),
  message: z.string().trim().min(10).max(2000),
  salon_id: z.number().int().positive().optional(),
  booking_id: z.uuid().optional(),
});

const reportSelect = {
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
} as const;

export const reportsRouter = Router();
reportsRouter.use(requireAuth);

reportsRouter.get('/mine', async (req, res) => {
  const reports = await prisma.customerReport.findMany({
    where: { customerId: currentUser(req).id },
    select: reportSelect,
    orderBy: { createdAt: 'desc' },
    take: 100,
  });
  res.json(reports.map(reportJson));
});

reportsRouter.post('/', async (req, res) => {
  const body = reportBody.parse(req.body);
  const customer = currentUser(req);
  let salonId = body.salon_id;

  if (body.booking_id) {
    const booking = await prisma.booking.findUnique({
      where: { id: body.booking_id },
      select: { customerId: true, salonId: true },
    });
    if (!booking || booking.customerId !== customer.id) {
      throw notFound('Booking not found.');
    }
    if (salonId !== undefined && salonId !== booking.salonId) {
      throw badRequest('The selected booking does not belong to this salon.');
    }
    salonId = booking.salonId;
  }
  if (salonId !== undefined) {
    const salonExists = await prisma.salon.count({ where: { id: salonId } });
    if (!salonExists) throw notFound('Salon not found.');
  }

  const report = await prisma.customerReport.create({
    data: {
      customerId: customer.id,
      salonId,
      bookingId: body.booking_id,
      subject: body.subject,
      message: body.message,
    },
    select: reportSelect,
  });
  res.status(201).json(reportJson(report));
});

function reportJson(report: {
  id: string;
  subject: string;
  message: string;
  status: string;
  adminNotes: string;
  createdAt: Date;
  updatedAt: Date;
  customer: { id: string; email: string; fullName: string | null };
  salon: { id: number; name: string } | null;
  booking: { id: string; slotStart: Date; status: string } | null;
}) {
  return {
    id: report.id,
    subject: report.subject,
    message: report.message,
    status: report.status,
    admin_notes: report.adminNotes,
    created_at: report.createdAt.toISOString(),
    updated_at: report.updatedAt.toISOString(),
    salon: report.salon,
    booking: report.booking
      ? {
          id: report.booking.id,
          slot_start: report.booking.slotStart.toISOString(),
          status: report.booking.status,
        }
      : null,
    customer: {
      id: report.customer.id,
      email: report.customer.email,
      full_name: report.customer.fullName,
    },
  };
}

export { reportJson };
