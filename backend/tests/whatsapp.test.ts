import request from 'supertest';
import { afterEach, describe, expect, it, vi } from 'vitest';

import {
  processPendingWhatsAppNotifications,
  sendWhatsAppTemplate,
  setWhatsAppSenderForTests,
} from '../src/bookings/whatsapp.js';
import { prisma } from '../src/db.js';
import { app, auth, createSalon, signUp, tomorrowAt } from './helpers.js';

afterEach(() => {
  setWhatsAppSenderForTests(undefined);
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
});

describe('WhatsApp booking notifications', () => {
  it('sends the configured customer template with a normalized international number', async () => {
    const fetch = vi.fn(async (_input: RequestInfo | URL, _init?: RequestInit) => new Response('{}', { status: 200 }));
    vi.stubGlobal('fetch', fetch);
    await sendWhatsAppTemplate(
      {
        bookingId: 'booking-123',
        recipientPhone: '9876543210',
        customerName: 'Jamie',
        salonName: 'Test Salon',
        slotStart: new Date('2026-12-03T10:00:00.000Z'),
        timezone: 'UTC',
      },
      {
        accessToken: 'test-token',
        phoneNumberId: '12345',
        apiVersion: 'v23.0',
        customerTemplate: 'booking_confirmation',
        templateLanguage: 'en',
        defaultCountryCode: '91',
      },
    );

    expect(fetch).toHaveBeenCalledOnce();
    const [url, options] = fetch.mock.calls[0]!;
    expect(url).toBe('https://graph.facebook.com/v23.0/12345/messages');
    expect(JSON.parse((options as RequestInit).body as string)).toMatchObject({
      messaging_product: 'whatsapp',
      to: '919876543210',
      type: 'template',
      template: {
        name: 'booking_confirmation',
        language: { code: 'en' },
        components: [
          {
            type: 'body',
            parameters: [
              { type: 'text', text: 'Jamie' },
              { type: 'text', text: 'Test Salon' },
              { type: 'text', text: '03 Dec 2026' },
              { type: 'text', text: '10:00 am' },
              { type: 'text', text: 'booking-123' },
            ],
          },
        ],
      },
    });

  });

  it('delivers only the opted-in customer confirmation', async () => {
    const customer = await signUp('whatsapp@example.com');
    const salon = await createSalon();
    await request(app)
      .post('/bookings')
      .set(auth(customer))
      .send({
        salon_id: salon.id,
        slot_start: tomorrowAt(13),
        service_ids: [salon.services[0]!.id],
        customer_name: 'Jamie',
        customer_phone: '+91 98765 43210',
        whatsapp_opt_in: true,
      })
      .expect(201);
    const delivered: Array<{ recipientPhone: string; salonName: string }> = [];
    setWhatsAppSenderForTests(async (notification) => {
      delivered.push({
        recipientPhone: notification.recipientPhone,
        salonName: notification.salonName,
      });
    });
    await processPendingWhatsAppNotifications();

    expect(delivered).toEqual([
      {
        recipientPhone: '919876543210',
        salonName: 'Test Salon',
      },
    ]);
    expect(await prisma.bookingConfirmationNotification.findMany()).toMatchObject([
      { recipientPhone: '+91 98765 43210', status: 'sent' },
    ]);
  });

  it('keeps failed sends queued for retry and records the provider error', async () => {
    const customer = await signUp('whatsapp-retry@example.com');
    const salon = await createSalon();
    await request(app)
      .post('/bookings')
      .set(auth(customer))
      .send({
        salon_id: salon.id,
        slot_start: tomorrowAt(14),
        service_ids: [salon.services[0]!.id],
        customer_phone: '9876543210',
        whatsapp_opt_in: true,
      })
      .expect(201);
    setWhatsAppSenderForTests(async () => {
      throw new Error('WhatsApp API unavailable');
    });
    vi.spyOn(console, 'error').mockImplementation(() => {});

    await processPendingWhatsAppNotifications();

    expect(await prisma.bookingConfirmationNotification.findFirst()).toMatchObject({
      status: 'pending',
      attempts: 1,
      lastError: 'WhatsApp API unavailable',
    });
  });

  it('does not send a queued confirmation after its booking is cancelled', async () => {
    const customer = await signUp('whatsapp-cancel@example.com');
    const salon = await createSalon();
    const response = await request(app)
      .post('/bookings')
      .set(auth(customer))
      .send({
        salon_id: salon.id,
        slot_start: tomorrowAt(15),
        service_ids: [salon.services[0]!.id],
        customer_phone: '9876543210',
        whatsapp_opt_in: true,
      })
      .expect(201);
    await request(app).post(`/bookings/${response.body.booking.id}/cancel`).set(auth(customer)).expect(200);
    const sender = vi.fn(async () => {});
    setWhatsAppSenderForTests(sender);

    await processPendingWhatsAppNotifications();

    expect(sender).not.toHaveBeenCalled();
    expect(await prisma.bookingConfirmationNotification.findFirst()).toMatchObject({
      status: 'skipped',
      lastError: 'Booking is no longer confirmed.',
    });
  });
});
