import { config } from '../config.js';
import { prisma } from '../db.js';
import type { Booking, Prisma } from '../generated/prisma/client.js';
import { BookingStatus, NotificationStatus } from '../generated/prisma/enums.js';

const MAX_ATTEMPTS = 5;
const LOCK_TIMEOUT_MS = 5 * 60_000;

type ConfirmationInfo = {
  bookingId: string;
  recipientPhone: string;
  customerName: string;
  salonName: string;
  slotStart: Date;
  timezone: string;
};

type WhatsAppConfig = NonNullable<typeof config.whatsapp>;
type NotificationSender = (info: ConfirmationInfo) => Promise<void>;

class InvalidRecipientError extends Error {}

let testSender: NotificationSender | undefined;

export function setWhatsAppSenderForTests(sender: NotificationSender | undefined) {
  testSender = sender;
}

function normalizePhone(phone: string, defaultCountryCode = config.whatsapp?.defaultCountryCode ?? '91') {
  let digits = phone.replace(/\D/g, '');
  if (digits.startsWith('00')) digits = digits.slice(2);
  if (digits.length === 10) digits = `${defaultCountryCode}${digits}`;
  else if (digits.length === 11 && digits.startsWith('0')) digits = `${defaultCountryCode}${digits.slice(1)}`;
  return /^\d{8,15}$/.test(digits) ? digits : undefined;
}

export async function enqueueBookingConfirmation(
  tx: Prisma.TransactionClient,
  booking: Pick<Booking, 'id' | 'status' | 'whatsappOptIn' | 'customerPhone'>,
) {
  if (
    booking.status !== BookingStatus.confirmed ||
    !booking.whatsappOptIn ||
    !booking.customerPhone
  ) {
    return;
  }
  await tx.bookingConfirmationNotification.createMany({
    data: { bookingId: booking.id, recipientPhone: booking.customerPhone },
    skipDuplicates: true,
  });
}

function formatBookingTime(slotStart: Date, timezone: string) {
  return {
    date: new Intl.DateTimeFormat('en-IN', {
      timeZone: timezone,
      day: '2-digit',
      month: 'short',
      year: 'numeric',
    }).format(slotStart),
    time: new Intl.DateTimeFormat('en-IN', {
      timeZone: timezone,
      hour: 'numeric',
      minute: '2-digit',
    }).format(slotStart),
  };
}

export async function sendWhatsAppTemplate(info: ConfirmationInfo, whatsapp: WhatsAppConfig) {
  const to = normalizePhone(info.recipientPhone, whatsapp.defaultCountryCode);
  if (!to) {
    throw new InvalidRecipientError(
      'The WhatsApp recipient number is not valid. Use an international number or a local 10-digit number.',
    );
  }

  const { date, time } = formatBookingTime(info.slotStart, info.timezone);
  const parameters = [info.customerName || 'Customer', info.salonName, date, time, info.bookingId];
  const response = await fetch(
    `https://graph.facebook.com/${whatsapp.apiVersion}/${whatsapp.phoneNumberId}/messages`,
    {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${whatsapp.accessToken}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        messaging_product: 'whatsapp',
        to,
        type: 'template',
        template: {
          name: whatsapp.customerTemplate,
          language: { code: whatsapp.templateLanguage },
          components: [
            {
              type: 'body',
              parameters: parameters.map((text) => ({ type: 'text', text })),
            },
          ],
        },
      }),
      signal: AbortSignal.timeout(10_000),
    },
  );
  if (!response.ok) {
    const responseText = (await response.text()).slice(0, 500);
    throw new Error(`WhatsApp API returned HTTP ${response.status}: ${responseText}`);
  }
}

async function send(info: ConfirmationInfo) {
  if (testSender) return testSender(info);
  if (!config.whatsapp) throw new Error('WhatsApp is not configured.');
  return sendWhatsAppTemplate(info, config.whatsapp);
}

export async function processPendingWhatsAppNotifications() {
  if (!config.whatsapp && !testSender) return;

  const staleLock = new Date(Date.now() - LOCK_TIMEOUT_MS);
  await prisma.bookingConfirmationNotification.updateMany({
    where: { status: NotificationStatus.processing, lockedAt: { lt: staleLock } },
    data: { status: NotificationStatus.pending, lockedAt: null },
  });

  const pending = await prisma.bookingConfirmationNotification.findMany({
    where: { status: NotificationStatus.pending, nextAttemptAt: { lte: new Date() } },
    orderBy: { createdAt: 'asc' },
    take: 10,
  });

  for (const item of pending) {
    const claimed = await prisma.bookingConfirmationNotification.updateMany({
      where: {
        id: item.id,
        status: NotificationStatus.pending,
        nextAttemptAt: { lte: new Date() },
      },
      data: { status: NotificationStatus.processing, lockedAt: new Date(), attempts: { increment: 1 } },
    });
    if (claimed.count !== 1) continue;

    try {
      const notification = await prisma.bookingConfirmationNotification.findUniqueOrThrow({
        where: { id: item.id },
        include: { booking: { include: { salon: { select: { name: true, timezone: true } } } } },
      });
      if (notification.booking.status !== BookingStatus.confirmed) {
        await prisma.bookingConfirmationNotification.update({
          where: { id: item.id },
          data: {
            status: NotificationStatus.skipped,
            lockedAt: null,
            lastError: 'Booking is no longer confirmed.',
          },
        });
        continue;
      }
      const to = normalizePhone(notification.recipientPhone);
      if (!to) {
        throw new InvalidRecipientError(
          'The WhatsApp recipient number is invalid. Add a country code or a valid 10-digit number.',
        );
      }
      await send({
        bookingId: notification.bookingId,
        recipientPhone: to,
        customerName: notification.booking.customerName,
        salonName: notification.booking.salon.name,
        slotStart: notification.booking.slotStart,
        timezone: notification.booking.salon.timezone,
      });
      await prisma.bookingConfirmationNotification.update({
        where: { id: item.id },
        data: { status: NotificationStatus.sent, sentAt: new Date(), lockedAt: null, lastError: null },
      });
    } catch (error) {
      const attemptCount = item.attempts + 1;
      const exhausted = error instanceof InvalidRecipientError || attemptCount >= MAX_ATTEMPTS;
      const delayMinutes = Math.min(2 ** attemptCount, 60);
      const message = error instanceof Error ? error.message : String(error);
      await prisma.bookingConfirmationNotification.update({
        where: { id: item.id },
        data: {
          status: exhausted ? NotificationStatus.failed : NotificationStatus.pending,
          lockedAt: null,
          lastError: message.slice(0, 1000),
          nextAttemptAt: new Date(Date.now() + delayMinutes * 60_000),
        },
      });
      console.error(`WhatsApp confirmation for booking ${item.bookingId} failed:`, message);
    }
  }
}
