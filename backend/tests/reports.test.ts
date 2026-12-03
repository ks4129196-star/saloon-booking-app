import request from 'supertest';
import { describe, expect, it } from 'vitest';

import { prisma } from '../src/db.js';
import { Role } from '../src/generated/prisma/enums.js';
import { app, auth, createSalon, signUp } from './helpers.js';

describe('customer reports', () => {
  it('lets a customer submit and follow a report while admins resolve it', async () => {
    const customer = await signUp('customer@example.com');
    const admin = await signUp('admin@example.com', Role.admin);
    const salon = await createSalon();

    const submitted = await request(app)
      .post('/reports')
      .set(auth(customer))
      .send({
        subject: 'staff',
        message: 'The service did not match what I booked.',
        salon_id: salon.id,
      })
      .expect(201);
    expect(submitted.body).toMatchObject({
      status: 'open',
      subject: 'staff',
      salon: { id: salon.id, name: salon.name },
    });

    const inbox = await request(app)
      .get('/admin/reports')
      .set(auth(admin))
      .query({ status: 'open' })
      .expect(200);
    expect(inbox.body).toHaveLength(1);
    await request(app)
      .patch(`/admin/reports/${submitted.body.id}`)
      .set(auth(admin))
      .send({ status: 'resolved', admin_notes: 'Refund arranged.' })
      .expect(200)
      .then((response) =>
        expect(response.body).toMatchObject({
          status: 'resolved',
          admin_notes: 'Refund arranged.',
        }),
      );

    const mine = await request(app).get('/reports/mine').set(auth(customer)).expect(200);
    expect(mine.body[0]).toMatchObject({ id: submitted.body.id, status: 'resolved' });
  });

  it('rejects invalid reports and blocks non-admin report management', async () => {
    const customer = await signUp('customer@example.com');
    const stranger = await signUp('stranger@example.com');
    const salon = await createSalon();
    const submitted = await request(app)
      .post('/reports')
      .set(auth(customer))
      .send({
        subject: 'other',
        message: 'Please investigate this service.',
        salon_id: salon.id,
      })
      .expect(201);

    await request(app)
      .patch(`/admin/reports/${submitted.body.id}`)
      .set(auth(stranger))
      .send({ status: 'resolved' })
      .expect(403);
    await request(app)
      .post('/reports')
      .set(auth(customer))
      .send({ subject: 'other', message: 'short' })
      .expect(400);

    const reports = await prisma.customerReport.count();
    expect(reports).toBe(1);
  });
});
