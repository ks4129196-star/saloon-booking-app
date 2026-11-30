import request from 'supertest';
import { describe, expect, it } from 'vitest';

import { prisma } from '../src/db.js';
import { Role } from '../src/generated/prisma/enums.js';
import { quote } from '../src/salons/catalog.js';
import { app, auth, createSalon, signUp, tomorrowAt } from './helpers.js';

const salonBody = { name: 'Fresh Cuts', lat: 28.6, lon: 77.2, open_min: 600, close_min: 1200 };

describe('salon category, amenities and photos', () => {
  it('are saved by the owner and shown to everyone', async () => {
    const owner = await signUp('o@example.com', Role.owner);
    const created = await request(app)
      .post('/salons')
      .set(auth(owner))
      .send({
        ...salonBody,
        category: 'male',
        amenities: ['ac', 'parking', 'ac'],
        images: ['https://example.com/a.jpg'],
      })
      .expect(201);
    expect(created.body).toMatchObject({
      category: 'male',
      amenities: ['ac', 'parking'],
      images: ['https://example.com/a.jpg'],
      offers: [],
    });

    // An update that leaves them out (older app) keeps them.
    const updated = await request(app)
      .patch(`/salons/${created.body.id}`)
      .set(auth(owner))
      .send({ ...salonBody, name: 'Fresh Cuts 2' })
      .expect(200);
    expect(updated.body).toMatchObject({ name: 'Fresh Cuts 2', category: 'male', amenities: ['ac', 'parking'] });
  });

  it('rejects unknown amenities, plain-http photos and unknown categories', async () => {
    const owner = await signUp('o@example.com', Role.owner);
    for (const bad of [
      { amenities: ['jacuzzi'] },
      { images: ['http://example.com/a.jpg'] },
      { images: ['javascript:alert(1)'] },
      { category: 'kids' },
    ]) {
      await request(app).post('/salons').set(auth(owner)).send({ ...salonBody, ...bad }).expect(400);
    }
  });
});

describe('offers', () => {
  it('owners manage them; customers see only live ones', async () => {
    const owner = await signUp('o@example.com', Role.owner);
    const salon = await createSalon(owner);
    const live = await request(app)
      .post(`/salons/${salon.id}/offers`)
      .set(auth(owner))
      .send({ title: '10% off', kind: 'percent', value: 10 })
      .expect(201);
    await request(app)
      .post(`/salons/${salon.id}/offers`)
      .set(auth(owner))
      .send({ title: 'Paused', kind: 'flat', value: 50, active: false })
      .expect(201);
    await request(app)
      .post(`/salons/${salon.id}/offers`)
      .set(auth(owner))
      .send({ title: 'Ended', kind: 'flat', value: 50, ends_at: new Date(Date.now() - 60_000).toISOString() })
      .expect(201);

    const pub = await request(app).get(`/salons/${salon.id}`).expect(200);
    expect(pub.body.offers.map((o: { title: string }) => o.title)).toEqual(['10% off']);

    const all = await request(app).get(`/salons/${salon.id}/offers`).set(auth(owner)).expect(200);
    expect(all.body).toHaveLength(3);

    await request(app)
      .patch(`/offers/${live.body.id}`)
      .set(auth(owner))
      .send({ title: '15% off', kind: 'percent', value: 15 })
      .expect(200);
    await request(app).delete(`/offers/${live.body.id}`).set(auth(owner)).expect(204);
  });

  it('only the salon owner (or an admin) can change them', async () => {
    const owner = await signUp('o@example.com', Role.owner);
    const other = await signUp('x@example.com', Role.owner);
    const customer = await signUp('c@example.com');
    const salon = await createSalon(owner);
    const body = { title: 'Deal', kind: 'flat', value: 20 };
    await request(app).post(`/salons/${salon.id}/offers`).set(auth(other)).send(body).expect(403);
    await request(app).post(`/salons/${salon.id}/offers`).set(auth(customer)).send(body).expect(403);
    await request(app).get(`/salons/${salon.id}/offers`).set(auth(customer)).expect(403);
    const offer = await request(app).post(`/salons/${salon.id}/offers`).set(auth(owner)).send(body).expect(201);
    await request(app).delete(`/offers/${offer.body.id}`).set(auth(other)).expect(403);
  });

  it('validates values and the service', async () => {
    const owner = await signUp('o@example.com', Role.owner);
    const salon = await createSalon(owner);
    const elsewhere = await createSalon(null);
    const post = (body: object) => request(app).post(`/salons/${salon.id}/offers`).set(auth(owner)).send(body);
    await post({ title: 'Too much', kind: 'percent', value: 95 }).expect(400);
    await post({ title: 'Zero', kind: 'flat', value: 0 }).expect(400);
    await post({ title: 'Wrong', kind: 'flat', value: 10, service_id: elsewhere.services[0]!.id }).expect(400);
    await post({
      title: 'Backwards',
      kind: 'flat',
      value: 10,
      starts_at: '2030-01-02T00:00:00Z',
      ends_at: '2030-01-01T00:00:00Z',
    }).expect(400);
  });

  it('the quote and the booking charge the best offer, worked out by the server', async () => {
    const owner = await signUp('o@example.com', Role.owner);
    const customer = await signUp('c@example.com');
    const salon = await createSalon(owner); // Haircut 300, Shave 150
    const [haircut, shave] = salon.services;
    await prisma.offer.createMany({
      data: [
        { salonId: salon.id, title: '10% off', kind: 'percent', value: 10 }, // 45 on 450
        { salonId: salon.id, title: '₹100 off haircut', kind: 'flat', value: 100, serviceId: haircut!.id },
        { salonId: salon.id, title: 'Big spender', kind: 'flat', value: 200, minTotal: 1000 },
      ],
    });

    const ids = `${haircut!.id},${shave!.id}`;
    const q = await request(app).get(`/salons/${salon.id}/quote?service_ids=${ids}`).expect(200);
    expect(q.body).toMatchObject({ subtotal: 450, discount: 100, total: 350, offer: { title: '₹100 off haircut' } });

    const shaveOnly = await request(app).get(`/salons/${salon.id}/quote?service_ids=${shave!.id}`).expect(200);
    expect(shaveOnly.body).toMatchObject({ subtotal: 150, discount: 15, total: 135 });

    const booked = await request(app)
      .post('/bookings')
      .set(auth(customer))
      // Extra fields such as a price are ignored.
      .send({ salon_id: salon.id, slot_start: tomorrowAt(10), service_ids: [haircut!.id, shave!.id], total: 1 })
      .expect(201);
    expect(booked.body.booking).toMatchObject({
      subtotal: 450,
      discount: 100,
      total: 350,
      offer_title: '₹100 off haircut',
    });

    await request(app).get(`/salons/${salon.id}/quote?service_ids=abc`).expect(400);
    await request(app).get(`/salons/${salon.id}/quote?service_ids=999999`).expect(400);
  });

  it('always leaves at least ₹1 to pay', () => {
    const offer = {
      id: 1,
      salonId: 1,
      title: 'Free',
      kind: 'flat' as const,
      value: 10_000,
      serviceId: null,
      minTotal: 0,
      startsAt: null,
      endsAt: null,
      active: true,
      createdAt: new Date(),
    };
    expect(quote([{ id: 1, price: 300 }], [offer])).toMatchObject({ discount: 299, total: 1 });
  });
});

describe('favourites', () => {
  it('a signed-in user saves and removes salons', async () => {
    const customer = await signUp('c@example.com');
    const a = await createSalon(null);
    const b = await createSalon(null);

    await request(app).get('/me/favorites').expect(401);
    await request(app).put(`/me/favorites/${a.id}`).set(auth(customer)).expect(204);
    await request(app).put(`/me/favorites/${b.id}`).set(auth(customer)).expect(204);
    await request(app).put(`/me/favorites/${b.id}`).set(auth(customer)).expect(204); // idempotent
    await request(app).put('/me/favorites/999999').set(auth(customer)).expect(404);

    const list = await request(app).get('/me/favorites').set(auth(customer)).expect(200);
    expect(new Set(list.body)).toEqual(new Set([a.id, b.id]));

    await request(app).delete(`/me/favorites/${a.id}`).set(auth(customer)).expect(204);
    const after = await request(app).get('/me/favorites').set(auth(customer)).expect(200);
    expect(after.body).toEqual([b.id]);

    // Someone else's list is separate.
    const other = await signUp('d@example.com');
    expect((await request(app).get('/me/favorites').set(auth(other)).expect(200)).body).toEqual([]);
  });
});
