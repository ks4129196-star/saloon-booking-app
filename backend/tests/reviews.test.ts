import request from 'supertest';
import { describe, expect, it } from 'vitest';

import { prisma } from '../src/db.js';
import { BookingStatus, PaymentMethod, PaymentStatus, Role } from '../src/generated/prisma/enums.js';
import { app, auth, createSalon, signUp } from './helpers.js';

async function pastBooking(customerId: string, salonId: number) {
  const salon = await prisma.salon.findUniqueOrThrow({
    where: { id: salonId },
    include: { services: true },
  });
  const slotStart = new Date(Date.now() - 3 * 3_600_000);
  return prisma.booking.create({
    data: {
      salonId,
      customerId,
      customerEmail: 'customer@example.com',
      slotStart,
      services: salon.services.map((service) => ({
        name: service.name,
        price: service.price,
        minutes: service.minutes,
      })),
      total: 300,
      minutes: 30,
      status: BookingStatus.confirmed,
      paymentMethod: PaymentMethod.salon,
      paymentStatus: PaymentStatus.unpaid,
    },
  });
}

describe('salon reviews', () => {
  it('lets a customer review a completed appointment once and updates salon rating', async () => {
    const customer = await signUp('customer@example.com');
    const salon = await createSalon();
    const booking = await pastBooking(customer.id, salon.id);

    await request(app)
      .post(`/bookings/${booking.id}/review`)
      .set(auth(customer))
      .send({ rating: 5, comment: 'Excellent service.' })
      .expect(201);
    await request(app)
      .post(`/bookings/${booking.id}/review`)
      .set(auth(customer))
      .send({ rating: 4 })
      .expect(409);

    const listed = await request(app).get(`/salons/${salon.id}/reviews`).expect(200);
    expect(listed.body).toMatchObject([
      { rating: 5, comment: 'Excellent service.', customer_name: 'Verified customer' },
    ]);
    const updated = await prisma.salon.findUniqueOrThrow({ where: { id: salon.id } });
    expect(Number(updated.rating)).toBe(5);
    expect(updated.reviews).toBe(1);
  });

  it('does not allow another customer or an unfinished booking to be reviewed', async () => {
    const customer = await signUp('customer@example.com');
    const other = await signUp('other@example.com');
    const salon = await createSalon();
    const booking = await pastBooking(customer.id, salon.id);

    await request(app)
      .post(`/bookings/${booking.id}/review`)
      .set(auth(other))
      .send({ rating: 5 })
      .expect(404);

    const future = await prisma.booking.create({
      data: {
        salonId: salon.id,
        customerId: customer.id,
        customerEmail: customer.email,
        slotStart: new Date(Date.now() + 3_600_000),
        services: [],
        total: 0,
        minutes: 30,
        status: BookingStatus.confirmed,
        paymentMethod: PaymentMethod.salon,
        paymentStatus: PaymentStatus.unpaid,
      },
    });
    await request(app)
      .post(`/bookings/${future.id}/review`)
      .set(auth(customer))
      .send({ rating: 5 })
      .expect(409);
  });
});
