import { Router } from 'express';
import { z } from 'zod';

import { currentUser, requireAuth } from '../auth/rbac.js';
import { prisma } from '../db.js';
import { BookingStatus } from '../generated/prisma/enums.js';
import { conflict, notFound } from '../lib/errors.js';

const reviewBody = z.object({
  rating: z.number().int().min(1).max(5),
  comment: z.string().trim().max(1000).default(''),
});

export const salonReviewsRouter = Router({ mergeParams: true });

salonReviewsRouter.get('/', async (req, res) => {
  const salonId = Number((req.params as { id?: string }).id);
  if (!Number.isInteger(salonId) || salonId <= 0) throw notFound('Salon not found.');
  const salon = await prisma.salon.findUnique({
    where: { id: salonId },
    select: { id: true },
  });
  if (!salon) throw notFound('Salon not found.');

  const reviews = await prisma.salonReview.findMany({
    where: { salonId },
    orderBy: { createdAt: 'desc' },
    take: 100,
    select: { id: true, rating: true, comment: true, createdAt: true },
  });
  res.json(
    reviews.map((review) => ({
      id: review.id,
      rating: review.rating,
      comment: review.comment,
      customer_name: 'Verified customer',
      created_at: review.createdAt.toISOString(),
    })),
  );
});

export const bookingReviewRouter = Router({ mergeParams: true });
bookingReviewRouter.use(requireAuth);

bookingReviewRouter.post('/', async (req, res) => {
  const bookingId = z.uuid().safeParse((req.params as { id?: string }).id);
  if (!bookingId.success) throw notFound('Booking not found.');
  const body = reviewBody.parse(req.body);
  const customer = currentUser(req);

  const booking = await prisma.booking.findUnique({
    where: { id: bookingId.data },
    select: {
      id: true,
      customerId: true,
      salonId: true,
      slotStart: true,
      minutes: true,
      status: true,
    },
  });
  if (!booking || booking.customerId !== customer.id) {
    throw notFound('Booking not found.');
  }
  if (
    booking.status !== BookingStatus.confirmed ||
    booking.slotStart.getTime() + booking.minutes * 60_000 > Date.now()
  ) {
    throw conflict('You can review this salon after your appointment is complete.');
  }

  try {
    const review = await prisma.$transaction(async (tx) => {
      const created = await tx.salonReview.create({
        data: {
          salonId: booking.salonId,
          customerId: customer.id,
          bookingId: booking.id,
          rating: body.rating,
          comment: body.comment,
        },
      });
      const aggregate = await tx.salonReview.aggregate({
        where: { salonId: booking.salonId },
        _avg: { rating: true },
        _count: { _all: true },
      });
      await tx.salon.update({
        where: { id: booking.salonId },
        data: {
          rating: Number((aggregate._avg.rating ?? body.rating).toFixed(1)),
          reviews: aggregate._count._all,
        },
      });
      return created;
    });
    res.status(201).json({
      id: review.id,
      rating: review.rating,
      comment: review.comment,
      created_at: review.createdAt.toISOString(),
    });
  } catch (error) {
    if (
      typeof error === 'object' &&
      error !== null &&
      (error as { code?: string }).code === 'P2002'
    ) {
      throw conflict('You have already reviewed this appointment.');
    }
    throw error;
  }
});
