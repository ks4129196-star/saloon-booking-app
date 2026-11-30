// Milestone 4 (staff flow): staff start and complete services at the salons
// they work at, and nothing more.

import request from 'supertest';
import { describe, expect, it } from 'vitest';

import { prisma } from '../src/db.js';
import { Role } from '../src/generated/prisma/enums.js';
import { app, auth, createSalon, signUp, type TestUser } from './helpers.js';

function addStaff(owner: TestUser, salonId: number, email: string) {
  return request(app).post(`/salons/${salonId}/staff`).set(auth(owner)).send({ email });
}

async function setup() {
  const owner = await signUp('owner@example.com', Role.owner);
  const stylist = await signUp('stylist@example.com');
  const salon = await createSalon(owner);
  const res = await addStaff(owner, salon.id, 'stylist@example.com').expect(201);
  expect(res.body).toMatchObject({ email: 'stylist@example.com', role: 'staff', salon_id: salon.id });
  const chairs = await prisma.chair.findMany({ where: { salonId: salon.id }, orderBy: { id: 'asc' } });
  return { owner, stylist, salon, chairs };
}

describe('staff', () => {
  it('adding someone as staff gives them the staff role', async () => {
    const { owner, stylist, salon } = await setup();
    const me = await request(app).get('/me').set(auth(stylist)).expect(200);
    expect(me.body.role).toBe('staff');
    const list = await request(app).get(`/salons/${salon.id}/staff`).set(auth(owner)).expect(200);
    expect(list.body.map((m: { email: string }) => m.email)).toEqual(['stylist@example.com']);
    await addStaff(owner, salon.id, 'stylist@example.com').expect(409);
  });

  it('staff see only the salons they work at', async () => {
    const { stylist, salon } = await setup();
    await createSalon(null);
    const res = await request(app).get('/salons/managed').set(auth(stylist)).expect(200);
    expect(res.body.map((s: { id: number }) => s.id)).toEqual([salon.id]);
  });

  it('staff add walk-ins, then start and complete the service', async () => {
    const { stylist, salon, chairs } = await setup();
    const walkIn = await request(app)
      .post(`/salons/${salon.id}/queue/walk-in`)
      .set(auth(stylist))
      .send({ customer_name: 'Ravi' })
      .expect(201);
    const id = walkIn.body.id;
    await request(app).get(`/salons/${salon.id}/queue/manage`).set(auth(stylist)).expect(200);
    await request(app).post(`/queue/${id}/call`).set(auth(stylist)).send({}).expect(200);
    const started = await request(app)
      .post(`/queue/${id}/start`)
      .set(auth(stylist))
      .send({ chair_id: chairs[0].id })
      .expect(200);
    expect(started.body.status).toBe('serving');
    const done = await request(app).post(`/queue/${id}/done`).set(auth(stylist)).send({}).expect(200);
    expect(done.body.status).toBe('done');
    await request(app)
      .get(`/salons/${salon.id}/bookings`)
      .query({ from: new Date().toISOString() })
      .set(auth(stylist))
      .expect(200);
  });

  it('staff set chair status but cannot rename, add or remove chairs', async () => {
    const { stylist, salon, chairs } = await setup();
    await request(app).patch(`/chairs/${chairs[0].id}`).set(auth(stylist)).send({ status: 'on_break' }).expect(200);
    await request(app).patch(`/chairs/${chairs[0].id}`).set(auth(stylist)).send({ name: 'VIP' }).expect(403);
    await request(app).post(`/salons/${salon.id}/chairs`).set(auth(stylist)).send({}).expect(403);
    await request(app).delete(`/chairs/${chairs[0].id}`).set(auth(stylist)).expect(403);
  });

  it('staff cannot change the salon, its prices or its staff', async () => {
    const { stylist, salon } = await setup();
    const service = await prisma.service.findFirstOrThrow({ where: { salonId: salon.id } });
    await request(app)
      .patch(`/salons/${salon.id}`)
      .set(auth(stylist))
      .send({ name: 'Mine now', lat: 28.6, lon: 77.2, open_min: 0, close_min: 1440 })
      .expect(403);
    await request(app)
      .patch(`/services/${service.id}`)
      .set(auth(stylist))
      .send({ name: 'Haircut', price: 1, minutes: 30 })
      .expect(403);
    await request(app).post(`/salons/${salon.id}/services`).set(auth(stylist)).send({ name: 'X', price: 1, minutes: 10 }).expect(403);
    await request(app).delete(`/salons/${salon.id}`).set(auth(stylist)).expect(403);
    await request(app).get(`/salons/${salon.id}/staff`).set(auth(stylist)).expect(403);
    await addStaff(stylist, salon.id, 'owner@example.com').expect(403);
    await request(app).post('/salons').set(auth(stylist)).send({}).expect(403);
  });

  it("staff cannot run another salon's queue", async () => {
    const { stylist } = await setup();
    const other = await createSalon(null);
    const otherChair = await prisma.chair.findFirstOrThrow({ where: { salonId: other.id } });
    await request(app).get(`/salons/${other.id}/queue/manage`).set(auth(stylist)).expect(403);
    await request(app).post(`/salons/${other.id}/queue/walk-in`).set(auth(stylist)).send({ customer_name: 'A' }).expect(403);
    await request(app).patch(`/chairs/${otherChair.id}`).set(auth(stylist)).send({ status: 'busy' }).expect(403);
    await request(app)
      .get(`/salons/${other.id}/bookings`)
      .query({ from: new Date().toISOString() })
      .set(auth(stylist))
      .expect(403);
  });

  it('only customers or staff can be added, and only by the salon owner', async () => {
    const { owner, salon } = await setup();
    await signUp('owner2@example.com', Role.owner);
    const outsider = await signUp('outsider@example.com', Role.owner);
    await addStaff(owner, salon.id, 'owner2@example.com').expect(400);
    await addStaff(owner, salon.id, 'nobody@example.com').expect(404);
    await signUp('friend@example.com');
    await addStaff(outsider, salon.id, 'friend@example.com').expect(403);
  });

  it('removed staff lose access and go back to being customers', async () => {
    const { owner, stylist, salon } = await setup();
    await request(app).delete(`/salons/${salon.id}/staff/${stylist.id}`).set(auth(owner)).expect(204);
    const me = await request(app).get('/me').set(auth(stylist)).expect(200);
    expect(me.body.role).toBe('customer');
    await request(app).get(`/salons/${salon.id}/queue/manage`).set(auth(stylist)).expect(403);
  });

  it('staff of a deleted salon go back to being customers', async () => {
    const { owner, stylist, salon } = await setup();
    await request(app).delete(`/salons/${salon.id}`).set(auth(owner)).expect(204);
    const me = await request(app).get('/me').set(auth(stylist)).expect(200);
    expect(me.body.role).toBe('customer');
  });
});
