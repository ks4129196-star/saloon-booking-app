import request from 'supertest';
import { describe, expect, it } from 'vitest';

import { prisma } from '../src/db.js';
import { Role, SubscriptionStatus } from '../src/generated/prisma/enums.js';
import { app, auth, createSalon, signUp } from './helpers.js';

describe('admin-managed salon subscriptions', () => {
  it('starts a new salon on trial and requires admin renewal after expiry', async () => {
    const owner = await signUp('owner@example.com', Role.owner);
    const admin = await signUp('admin@example.com', Role.admin);
    const salon = await createSalon(owner);
    const subscription = await prisma.salonSubscription.findUniqueOrThrow({
      where: { salonId: salon.id },
    });
    expect(subscription.status).toBe(SubscriptionStatus.trial);
    expect(subscription.trialEndsAt.getTime()).toBeGreaterThan(Date.now());
    expect(subscription.monthlyPrice).toBe(499);

    await prisma.salonSubscription.update({
      where: { salonId: salon.id },
      data: { trialEndsAt: new Date(Date.now() - 1000) },
    });
    await request(app)
      .get(`/salons/${salon.id}/queue/manage`)
      .set(auth(owner))
      .expect(403);

    await request(app)
      .patch(`/admin/subscriptions/${salon.id}`)
      .set(auth(admin))
      .send({
        status: 'active',
        current_period_end: new Date(Date.now() + 30 * 86_400_000).toISOString(),
        admin_note: 'Paid offline.',
      })
      .expect(200)
      .then((response) =>
        expect(response.body).toMatchObject({
          status: 'active',
          monthly_price: 499,
          admin_note: 'Paid offline.',
        }),
      );
    await request(app)
      .get(`/salons/${salon.id}/queue/manage`)
      .set(auth(owner))
      .expect(200);
  });

  it('shows effective expiry and requires a future paid-through date', async () => {
    const admin = await signUp('admin@example.com', Role.admin);
    const owner = await signUp('owner@example.com', Role.owner);
    const salon = await createSalon(owner);

    await request(app).get('/admin/subscriptions').set(auth(admin)).expect(200);
    await request(app)
      .patch(`/admin/subscriptions/${salon.id}`)
      .set(auth(admin))
      .send({ status: 'active' })
      .expect(400);

    await request(app)
      .patch(`/admin/subscriptions/${salon.id}`)
      .set(auth(owner))
      .send({ status: 'active', current_period_end: new Date(Date.now() + 1000).toISOString() })
      .expect(403);
  });
});
