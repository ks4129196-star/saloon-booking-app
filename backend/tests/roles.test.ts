import request from 'supertest';
import { describe, expect, it } from 'vitest';

import { Role } from '../src/generated/prisma/enums.js';
import { app, auth, createSalon, sentCodes, signUp, tomorrowAt } from './helpers.js';

const newSalon = {
  name: 'New Salon',
  type: 'Barber Shop',
  lat: 28.61,
  lon: 77.2,
  open_min: 600,
  close_min: 1200,
  staff: 2,
  highlights: ['AC'],
};

describe('salons and roles', () => {
  it('anyone can browse salons, signed in or not', async () => {
    const customer = await signUp('c@example.com');
    const salon = await createSalon();
    const guest = await request(app).get('/salons').expect(200);
    expect(guest.body).toHaveLength(1);
    await request(app).get(`/salons/${salon.id}`).expect(200);
    const from = new Date();
    const to = new Date(from.getTime() + 86_400_000);
    await request(app)
      .get('/bookings/taken-slots')
      .query({ from: from.toISOString(), to: to.toISOString() })
      .expect(200);
    const res = await request(app).get('/salons').set(auth(customer)).expect(200);
    expect(res.body).toHaveLength(1);
    expect(res.body[0].services.map((s: { name: string }) => s.name)).toEqual(['Haircut', 'Shave']);
  });

  it('signed-out visitors cannot book or change anything', async () => {
    const salon = await createSalon();
    await request(app).post('/bookings').send({}).expect(401);
    await request(app).get('/bookings/mine').expect(401);
    await request(app).get('/salons/managed').expect(401);
    await request(app).post('/salons').send(newSalon).expect(401);
    await request(app).post(`/salons/${salon.id}/queue`).send({}).expect(401);
    await request(app).post(`/salons/${salon.id}/queue/walk-in`).send({ customer_name: 'A' }).expect(401);
    await request(app).get(`/salons/${salon.id}/queue/manage`).expect(401);
    await request(app).get('/queue/mine').expect(401);
    await request(app).delete(`/salons/${salon.id}`).expect(401);
    await request(app).get(`/salons/${salon.id}/bookings`).expect(401);
  });

  it('customers cannot create salons', async () => {
    const customer = await signUp('c@example.com');
    await request(app).post('/salons').set(auth(customer)).send(newSalon).expect(403);
  });

  it("an owner's new salon always belongs to them", async () => {
    const owner = await signUp('o@example.com', Role.owner);
    const other = await signUp('o2@example.com', Role.owner);
    const res = await request(app)
      .post('/salons')
      .set(auth(owner))
      .send({ ...newSalon, owner_id: other.id })
      .expect(201);
    expect(res.body.owner_id).toBe(owner.id);
    expect(res.body.rating).toBe(0);
  });

  it("owners edit their own salons only; ratings can't be set", async () => {
    const owner = await signUp('o@example.com', Role.owner);
    const other = await signUp('o2@example.com', Role.owner);
    const mine = await createSalon(owner);
    const theirs = await createSalon(other);

    const res = await request(app)
      .patch(`/salons/${mine.id}`)
      .set(auth(owner))
      .send({ ...newSalon, name: 'Renamed', rating: 5, reviews: 999 })
      .expect(200);
    expect(res.body).toMatchObject({ name: 'Renamed', rating: 0, reviews: 0, owner_id: owner.id });

    await request(app).patch(`/salons/${theirs.id}`).set(auth(owner)).send(newSalon).expect(403);
    await request(app).post(`/salons/${theirs.id}/queue/walk-in`).set(auth(owner)).send({ customer_name: 'A' }).expect(403);
    await request(app).get(`/salons/${theirs.id}/queue/manage`).set(auth(owner)).expect(403);
    await request(app).delete(`/salons/${theirs.id}`).set(auth(owner)).expect(403);
    await request(app)
      .post(`/salons/${theirs.id}/services`)
      .set(auth(owner))
      .send({ name: 'X', price: 1, minutes: 10 })
      .expect(403);
    await request(app).delete(`/services/${theirs.services[0]!.id}`).set(auth(owner)).expect(403);
  });

  it('owners manage the live queue and services of their salon', async () => {
    const owner = await signUp('o@example.com', Role.owner);
    const salon = await createSalon(owner);
    for (const name of ['A', 'B', 'C', 'D']) {
      await request(app).post(`/salons/${salon.id}/queue/walk-in`).set(auth(owner)).send({ customer_name: name }).expect(201);
    }
    // The queue length is counted from the tokens; nobody types it in.
    const res = await request(app).get(`/salons/${salon.id}`).expect(200);
    expect(res.body.queue).toBe(4);

    const service = await request(app)
      .post(`/salons/${salon.id}/services`)
      .set(auth(owner))
      .send({ name: 'Facial', price: 800, minutes: 45, category: 'Skin' })
      .expect(201);
    await request(app)
      .patch(`/services/${service.body.id}`)
      .set(auth(owner))
      .send({ name: 'Gold Facial', price: 1500, minutes: 60, category: 'Skin' })
      .expect(200);
    await request(app).delete(`/services/${service.body.id}`).set(auth(owner)).expect(204);
  });

  it('validates salon fields', async () => {
    const owner = await signUp('o@example.com', Role.owner);
    const res = await request(app)
      .post('/salons')
      .set(auth(owner))
      .send({ ...newSalon, open_min: 1200, close_min: 600 })
      .expect(400);
    expect(res.body.error).toMatch(/Closing time/);
  });

  it('admins edit any salon and can only assign owners as owners', async () => {
    const admin = await signUp('a@example.com', Role.admin);
    const owner = await signUp('o@example.com', Role.owner);
    const customer = await signUp('c@example.com');
    const salon = await createSalon();

    await request(app)
      .patch(`/salons/${salon.id}`)
      .set(auth(admin))
      .send({ ...newSalon, owner_id: customer.id })
      .expect(400);
    const res = await request(app)
      .patch(`/salons/${salon.id}`)
      .set(auth(admin))
      .send({ ...newSalon, owner_id: owner.id })
      .expect(200);
    expect(res.body.owner_id).toBe(owner.id);

    const managed = await request(app).get('/salons/managed').set(auth(owner)).expect(200);
    expect(managed.body.map((s: { id: number }) => s.id)).toEqual([salon.id]);
  });
});

describe('admin: users and roles', () => {
  it('only admins list users and change roles', async () => {
    const admin = await signUp('a@example.com', Role.admin);
    const customer = await signUp('c@example.com');

    await request(app).get('/admin/users').set(auth(customer)).expect(403);
    const list = await request(app).get('/admin/users').set(auth(admin)).expect(200);
    expect(list.body).toHaveLength(2);

    await request(app).patch(`/admin/users/${customer.id}/role`).set(auth(customer)).send({ role: 'admin' }).expect(403);
    const res = await request(app)
      .patch(`/admin/users/${customer.id}/role`)
      .set(auth(admin))
      .send({ role: 'owner' })
      .expect(200);
    expect(res.body.role).toBe('owner');

    // The role change applies to the very next request.
    await request(app).get('/salons/managed').set(auth(customer)).expect(200);
  });

  it('admins cannot change their own role', async () => {
    const admin = await signUp('a@example.com', Role.admin);
    const res = await request(app)
      .patch(`/admin/users/${admin.id}/role`)
      .set(auth(admin))
      .send({ role: 'customer' })
      .expect(403);
    expect(res.body.error).toMatch(/own role/);
  });
});

describe('shopkeeper self sign-up', () => {
  async function register(body: Record<string, unknown>) {
    await request(app).post('/auth/register').send({ password: 'correct-horse-1', ...body }).expect(202);
    const res = await request(app)
      .post('/auth/register/verify')
      .send({ email: body.email, code: sentCodes.get(body.email as string) })
      .expect(200);
    return res.body as { user: { role: string; full_name: string | null }; access_token: string };
  }

  it('signs up as a customer by default', async () => {
    const { user } = await register({ email: 'c@example.com' });
    expect(user.role).toBe('customer');
  });

  it('a shopkeeper signs up, then adds and manages their own salon', async () => {
    const { user, access_token } = await register({
      email: 'shop@example.com',
      role: 'shopkeeper',
      full_name: 'Ravi Kumar',
    });
    expect(user).toMatchObject({ role: 'owner', full_name: 'Ravi Kumar' });

    const headers = { Authorization: `Bearer ${access_token}` };
    const salon = await request(app).post('/salons').set(headers).send(newSalon).expect(201);
    const managed = await request(app).get('/salons/managed').set(headers).expect(200);
    expect(managed.body.map((s: { id: number }) => s.id)).toEqual([salon.body.id]);
    // Shopkeepers are not admins.
    await request(app).get('/admin/users').set(headers).expect(403);
  });

  it('nobody can sign themselves up as an admin', async () => {
    await request(app)
      .post('/auth/register')
      .send({ email: 'x@example.com', password: 'correct-horse-1', role: 'admin' })
      .expect(400);
  });
});

describe('admin: full access', () => {
  it('only admins see stats and every booking', async () => {
    const admin = await signUp('a@example.com', Role.admin);
    const owner = await signUp('o@example.com', Role.owner);
    const customer = await signUp('c@example.com');
    const salon = await createSalon(owner);
    await request(app)
      .post('/bookings')
      .set(auth(customer))
      .send({ salon_id: salon.id, slot_start: tomorrowAt(10), service_ids: [salon.services[0]!.id] })
      .expect(201);

    for (const user of [owner, customer]) {
      await request(app).get('/admin/stats').set(auth(user)).expect(403);
      await request(app).get('/admin/bookings').set(auth(user)).expect(403);
    }

    const stats = await request(app).get('/admin/stats').set(auth(admin)).expect(200);
    expect(stats.body.users).toEqual({ customer: 1, owner: 1, staff: 0, admin: 1, total: 3 });
    expect(stats.body.salons).toEqual({ total: 1, without_owner: 0 });
    expect(stats.body.bookings.confirmed).toBe(1);

    const all = await request(app).get('/admin/bookings').set(auth(admin)).expect(200);
    expect(all.body).toHaveLength(1);
    expect(all.body[0].salons.name).toBe('Test Salon');

    // Admins can cancel any booking.
    await request(app).post(`/bookings/${all.body[0].id}/cancel`).set(auth(admin)).expect(200);
    const cancelled = await request(app).get('/admin/bookings').query({ status: 'cancelled' }).set(auth(admin)).expect(200);
    expect(cancelled.body).toHaveLength(1);
  });

  it('admins filter users by role', async () => {
    const admin = await signUp('a@example.com', Role.admin);
    await signUp('o@example.com', Role.owner);
    await signUp('c@example.com');
    const owners = await request(app).get('/admin/users').query({ role: 'owner' }).set(auth(admin)).expect(200);
    expect(owners.body.map((u: { email: string }) => u.email)).toEqual(['o@example.com']);
  });

  it("admins delete users but not themselves; a deleted owner's salon stays", async () => {
    const admin = await signUp('a@example.com', Role.admin);
    const owner = await signUp('o@example.com', Role.owner);
    const customer = await signUp('c@example.com');
    const salon = await createSalon(owner);

    await request(app).delete(`/admin/users/${owner.id}`).set(auth(customer)).expect(403);
    await request(app).delete(`/admin/users/${admin.id}`).set(auth(admin)).expect(403);
    await request(app).delete(`/admin/users/${owner.id}`).set(auth(admin)).expect(204);
    await request(app).delete(`/admin/users/${owner.id}`).set(auth(admin)).expect(404);

    // Their token no longer works, and their salon is left for an admin to reassign.
    await request(app).get('/me').set(auth(owner)).expect(401);
    const res = await request(app).get(`/salons/${salon.id}`).expect(200);
    expect(res.body.owner_id).toBeNull();
  });
});
