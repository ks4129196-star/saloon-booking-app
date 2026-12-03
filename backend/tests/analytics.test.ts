import request from 'supertest';
import { describe, expect, it } from 'vitest';

import { prisma } from '../src/db.js';
import { BookingStatus, PaymentMethod, PaymentStatus, Role, TokenStatus } from '../src/generated/prisma/enums.js';
import { app, auth, createSalon, signUp } from './helpers.js';

describe('salon analytics', () => {
  it('reports booking value, confirmed online payments and completed walk-ins', async () => {
    const owner = await signUp('owner@example.com', Role.owner);
    const customer = await signUp('customer@example.com');
    const salon = await createSalon(owner);
    const completedAt = new Date(Date.now() - 60 * 60_000);

    await prisma.booking.create({
      data: {
        salonId: salon.id,
        customerId: customer.id,
        customerEmail: customer.email,
        slotStart: new Date(completedAt.getTime() - 45 * 60_000),
        services: [{ name: 'Haircut', price: 300, minutes: 30 }],
        total: 300,
        minutes: 30,
        status: BookingStatus.confirmed,
        paymentMethod: PaymentMethod.online,
        paymentStatus: PaymentStatus.paid,
      },
    });
    await prisma.queueToken.create({
      data: {
        salonId: salon.id,
        day: completedAt.toISOString().slice(0, 10),
        number: 1,
        customerName: 'Walk-in',
        services: [{ name: 'Shave', price: 150, minutes: 15 }],
        minutes: 15,
        status: TokenStatus.done,
        finishedAt: completedAt,
      },
    });

    const response = await request(app)
      .get(`/salons/${salon.id}/analytics`)
      .set(auth(owner))
      .expect(200);
    expect(response.body.last_30_days).toMatchObject({
      confirmed_appointments: 1,
      confirmed_booking_value: 300,
      paid_online: 300,
      completed_walk_ins: 1,
      completed_walk_in_service_value: 150,
    });
  });
});
