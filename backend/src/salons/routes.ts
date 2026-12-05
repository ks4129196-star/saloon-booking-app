import { Router } from 'express';
import { z } from 'zod';

import {
  canManageSalon,
  canRunSalon,
  currentUser,
  demoteStaffWithoutSalons,
  requireAuth,
  requireRole,
} from '../auth/rbac.js';
import { getMailer } from '../auth/mailer.js';
import { prisma } from '../db.js';
import { ChairStatus, OfferKind, Role, SalonCategory } from '../generated/prisma/enums.js';
import { activeBookingWhere, availableSlots, bookingsOutsideHours } from '../bookings/service.js';
import { loadLive, loadLiveOne, type SalonWithDetails } from '../queue/live.js';
import { ApiError, badRequest, conflict, forbidden, notFound } from '../lib/errors.js';
import { chairJson, offerJson, serviceJson, salonJson, staffMemberJson } from '../lib/serialize.js';
import { AMENITIES, quote } from './catalog.js';
import { isValidTimeZone, SLOT_MINUTES } from '../lib/time.js';
import { emitSalonChanged, emitSalonDeleted } from '../realtime.js';

const salonFields = z
  .object({
    owner_id: z.uuid().nullable().optional(),
    name: z.string().trim().min(2).max(80),
    type: z.string().trim().min(1).max(60).default('Salon'),
    address: z.string().trim().max(200).default(''),
    phone: z.string().trim().max(30).default(''),
    lat: z.number().min(-90).max(90),
    lon: z.number().min(-180).max(180),
    timezone: z.string().refine(isValidTimeZone, 'Unknown time zone.').default('Asia/Kolkata'),
    open_min: z.number().int().min(0).max(1439),
    close_min: z.number().int().min(1).max(1440),
    staff: z.number().int().min(1).max(100).default(1),
    highlights: z.array(z.string().trim().min(1).max(40)).max(12).default([]),
    // Optional so older app versions that don't send them leave them as is.
    category: z.enum(SalonCategory).optional(),
    amenities: z.array(z.enum(AMENITIES)).max(AMENITIES.length).optional(),
    images: z
      .array(z.url({ protocol: /^https$/, error: 'Photo links must start with https://' }).max(500))
      .max(10, 'Add at most 10 photos.')
      .optional(),
  })
  .refine((salon) => salon.close_min > salon.open_min, {
    message: 'Closing time must be after opening time.',
    path: ['close_min'],
  });

const serviceFields = z.object({
  name: z.string().trim().min(1).max(80),
  price: z.number().int().min(0).max(1_000_000),
  minutes: z.number().int().min(5).max(600),
  category: z.string().trim().min(1).max(40).default('Other'),
});

const idParam = (value: unknown) => {
  const id = Number(value);
  if (!Number.isInteger(id) || id <= 0) throw notFound();
  return id;
};

const salonDetails = {
  services: { orderBy: { id: 'asc' as const } },
  chairs: { orderBy: { id: 'asc' as const } },
  offers: { orderBy: { id: 'asc' as const } },
};

const dedupe = <T>(values: T[] | undefined) => (values === undefined ? undefined : [...new Set(values)]);

const MAX_CHAIRS = 50;

const chairName = z.string().trim().min(1).max(40);
const newChair = z.object({ name: chairName.optional() });
const chairUpdate = z
  .object({ name: chairName.optional(), status: z.enum(ChairStatus).optional() })
  .refine((body) => body.name !== undefined || body.status !== undefined, {
    message: 'Send a name or a status.',
  });

async function loadManagedSalon(req: Express.Request, id: number) {
  const salon = await prisma.salon.findUnique({ where: { id } });
  if (!salon) throw notFound('This salon no longer exists.');
  if (!canManageSalon(currentUser(req), salon)) throw forbidden();
  return salon;
}

/** Salons as JSON with their live queue and wait estimate. */
async function salonsJson(salons: SalonWithDetails[]) {
  const live = await loadLive(salons);
  return salons.map((salon) => salonJson(salon, live.get(salon.id)));
}

/** Sends a salon's current state to every client and returns it as JSON. */
export async function broadcastSalon(id: number) {
  const salon = await prisma.salon.findUnique({ where: { id }, include: salonDetails });
  if (!salon) return null;
  const live = await loadLiveOne(salon);
  emitSalonChanged(salon, live);
  return salonJson(salon, live);
}

/**
 * Only admins choose a salon's owner. An owner's salons always belong to
 * them, and the new owner must have the owner role.
 */
async function resolveOwnerId(req: Express.Request, requested: string | null | undefined) {
  const user = currentUser(req);
  if (user.role !== Role.admin) return user.id;
  if (!requested) return null;
  const owner = await prisma.user.findUnique({ where: { id: requested } });
  if (!owner || owner.role !== Role.owner) throw badRequest('The new owner must be a salon owner.');
  return owner.id;
}

export const salonsRouter = Router();

salonsRouter.get('/', async (_req, res) => {
  const salons = await prisma.salon.findMany({ include: salonDetails, orderBy: { id: 'asc' } });
  res.json(await salonsJson(salons));
});

/**
 * Salons this user may work on: every salon for admins, owned ones for
 * owners, and for staff the salons they were added to.
 */
salonsRouter.get('/managed', requireAuth, requireRole(Role.owner, Role.staff, Role.admin), async (req, res) => {
  const user = currentUser(req);
  const salons = await prisma.salon.findMany({
    where:
      user.role === Role.admin
        ? {}
        : user.role === Role.staff
          ? { staffers: { some: { userId: user.id } } }
          : { ownerId: user.id },
    include: salonDetails,
    orderBy: { name: 'asc' },
  });
  res.json(await salonsJson(salons));
});

salonsRouter.get('/:id', async (req, res) => {
  const salon = await prisma.salon.findUnique({
    where: { id: idParam(req.params.id) },
    include: salonDetails,
  });
  if (!salon) throw notFound('This salon no longer exists.');
  res.json(salonJson(salon, await loadLiveOne(salon)));
});

const availabilityQuery = z.object({
  date: z.iso.date(),
  minutes: z.coerce.number().int().min(5).max(600).default(SLOT_MINUTES),
});

/**
 * Bookable start times on one day for an appointment of [minutes], with the
 * chairs free for all of it. Public: shows times, never who booked.
 */
salonsRouter.get('/:id/availability', async (req, res) => {
  const salon = await prisma.salon.findUnique({
    where: { id: idParam(req.params.id) },
    include: { chairs: { orderBy: { id: 'asc' } } },
  });
  if (!salon) throw notFound('This salon no longer exists.');
  const query = availabilityQuery.parse(req.query);
  const slots = await availableSlots(salon, salon.chairs, query.date, query.minutes);
  res.json({
    date: query.date,
    timezone: salon.timezone,
    minutes: query.minutes,
    slot_minutes: SLOT_MINUTES,
    slots: slots.map((slot) => ({ start: slot.start.toISOString(), chair_ids: slot.chairIds })),
  });
});

salonsRouter.post('/', requireAuth, requireRole(Role.owner, Role.admin), async (req, res) => {
  const body = salonFields.parse(req.body);
  const salon = await prisma.salon.create({
    data: {
      ownerId: await resolveOwnerId(req, body.owner_id),
      name: body.name,
      type: body.type,
      address: body.address,
      phone: body.phone,
      lat: body.lat,
      lon: body.lon,
      timezone: body.timezone,
      openMin: body.open_min,
      closeMin: body.close_min,
      staff: body.staff,
      highlights: body.highlights,
      category: body.category,
      amenities: dedupe(body.amenities),
      images: dedupe(body.images),
      // One chair per stylist to start with; owners rename or add more.
      chairs: {
        create: Array.from({ length: Math.min(body.staff, MAX_CHAIRS) }, (_, i) => ({
          name: `Chair ${i + 1}`,
        })),
      },
    },
    include: salonDetails,
  });
  const live = await loadLiveOne(salon);
  emitSalonChanged(salon, live);
  res.status(201).json(salonJson(salon, live));
});

salonsRouter.patch('/:id', requireAuth, async (req, res) => {
  const existing = await loadManagedSalon(req, idParam(req.params.id));
  const body = salonFields.parse(req.body);
  const ownerId =
    currentUser(req).role === Role.admin
      ? await resolveOwnerId(req, body.owner_id === undefined ? existing.ownerId : body.owner_id)
      : existing.ownerId;
  // Customers already booked must still fit inside the new hours.
  if (
    body.open_min !== existing.openMin ||
    body.close_min !== existing.closeMin ||
    body.timezone !== existing.timezone
  ) {
    const stranded = await bookingsOutsideHours(existing.id, body.open_min, body.close_min, body.timezone);
    if (stranded > 0) {
      throw conflict(
        `${stranded} upcoming ${stranded === 1 ? 'appointment falls' : 'appointments fall'} outside the new ` +
          'opening hours. Cancel or move them first, or keep the current hours.',
      );
    }
  }
  await prisma.salon.update({
    where: { id: existing.id },
    data: {
      ownerId,
      name: body.name,
      type: body.type,
      address: body.address,
      phone: body.phone,
      lat: body.lat,
      lon: body.lon,
      timezone: body.timezone,
      openMin: body.open_min,
      closeMin: body.close_min,
      staff: body.staff,
      highlights: body.highlights,
      category: body.category,
      amenities: dedupe(body.amenities),
      images: dedupe(body.images),
    },
  });
  res.json(await broadcastSalon(existing.id));
});

salonsRouter.delete('/:id', requireAuth, async (req, res) => {
  const existing = await loadManagedSalon(req, idParam(req.params.id));
  const staff = await prisma.salonStaff.findMany({ where: { salonId: existing.id }, select: { userId: true } });
  await prisma.salon.delete({ where: { id: existing.id } });
  await demoteStaffWithoutSalons(staff.map((s) => s.userId));
  emitSalonDeleted(existing.id);
  res.status(204).end();
});

// --------------------------------- Pricing ------------------------------------

const quoteQuery = z.object({
  service_ids: z
    .string()
    .regex(/^\d+(,\d+)*$/, 'Send service ids like 1,2,3.')
    .transform((v) => [...new Set(v.split(',').map(Number))])
    .refine((ids) => ids.length <= 20, 'Too many services.'),
});

/**
 * What [service_ids] cost at this salon now, with the best offer applied:
 * the same sum a booking made now will charge.
 */
salonsRouter.get('/:id/quote', async (req, res) => {
  const id = idParam(req.params.id);
  const { service_ids } = quoteQuery.parse(req.query);
  const [services, offers] = await Promise.all([
    prisma.service.findMany({ where: { salonId: id, id: { in: service_ids } } }),
    prisma.offer.findMany({ where: { salonId: id, active: true } }),
  ]);
  if (services.length !== service_ids.length) {
    throw badRequest('One of the selected services is no longer offered.');
  }
  const q = quote(services, offers);
  res.json({
    subtotal: q.subtotal,
    discount: q.discount,
    total: q.total,
    offer: q.offer ? offerJson(q.offer) : null,
  });
});

// --------------------------------- Offers -------------------------------------

const offerFields = z
  .object({
    title: z.string().trim().min(2).max(60),
    kind: z.enum(OfferKind),
    value: z.number().int().min(1).max(100_000),
    service_id: z.number().int().positive().nullable().default(null),
    min_total: z.number().int().min(0).max(1_000_000).default(0),
    starts_at: z.iso.datetime({ offset: true }).nullable().default(null),
    ends_at: z.iso.datetime({ offset: true }).nullable().default(null),
    active: z.boolean().default(true),
  })
  .refine((o) => o.kind !== OfferKind.percent || o.value <= 90, {
    message: 'A percentage offer can be at most 90% off.',
    path: ['value'],
  })
  .refine((o) => !o.starts_at || !o.ends_at || new Date(o.ends_at) > new Date(o.starts_at), {
    message: 'The offer must end after it starts.',
    path: ['ends_at'],
  });

async function offerData(salonId: number, body: z.infer<typeof offerFields>) {
  if (body.service_id !== null) {
    const service = await prisma.service.findUnique({ where: { id: body.service_id } });
    if (!service || service.salonId !== salonId) throw badRequest('That service is not at this salon.');
  }
  return {
    title: body.title,
    kind: body.kind,
    value: body.value,
    serviceId: body.service_id,
    minTotal: body.min_total,
    startsAt: body.starts_at ? new Date(body.starts_at) : null,
    endsAt: body.ends_at ? new Date(body.ends_at) : null,
    active: body.active,
  };
}

const MAX_OFFERS = 20;

/** Every offer of a salon, including paused and expired ones, for its owner. */
salonsRouter.get('/:id/offers', requireAuth, async (req, res) => {
  const salon = await loadManagedSalon(req, idParam(req.params.id));
  const offers = await prisma.offer.findMany({ where: { salonId: salon.id }, orderBy: { id: 'asc' } });
  res.json(offers.map(offerJson));
});

salonsRouter.post('/:id/offers', requireAuth, async (req, res) => {
  const salon = await loadManagedSalon(req, idParam(req.params.id));
  const body = offerFields.parse(req.body);
  if ((await prisma.offer.count({ where: { salonId: salon.id } })) >= MAX_OFFERS) {
    throw badRequest(`A salon can have up to ${MAX_OFFERS} offers. Delete an old one first.`);
  }
  const offer = await prisma.offer.create({ data: { salonId: salon.id, ...(await offerData(salon.id, body)) } });
  await broadcastSalon(salon.id);
  res.status(201).json(offerJson(offer));
});

export const offersRouter = Router();
offersRouter.use(requireAuth);

async function loadManagedOffer(req: Express.Request, id: number) {
  const offer = await prisma.offer.findUnique({ where: { id }, include: { salon: true } });
  if (!offer) throw notFound('This offer no longer exists.');
  if (!canManageSalon(currentUser(req), offer.salon)) throw forbidden();
  return offer;
}

offersRouter.patch('/:id', async (req, res) => {
  const existing = await loadManagedOffer(req, idParam(req.params.id));
  const body = offerFields.parse(req.body);
  const offer = await prisma.offer.update({
    where: { id: existing.id },
    data: await offerData(existing.salonId, body),
  });
  await broadcastSalon(existing.salonId);
  res.json(offerJson(offer));
});

offersRouter.delete('/:id', async (req, res) => {
  const existing = await loadManagedOffer(req, idParam(req.params.id));
  await prisma.offer.delete({ where: { id: existing.id } });
  await broadcastSalon(existing.salonId);
  res.status(204).end();
});

// -------------------------------- Services -----------------------------------

salonsRouter.post('/:id/services', requireAuth, async (req, res) => {
  const salon = await loadManagedSalon(req, idParam(req.params.id));
  const body = serviceFields.parse(req.body);
  const service = await prisma.service.create({ data: { ...body, salonId: salon.id } });
  await broadcastSalon(salon.id);
  res.status(201).json(serviceJson(service));
});

export const servicesRouter = Router();
servicesRouter.use(requireAuth);

async function loadManagedService(req: Express.Request, id: number) {
  const service = await prisma.service.findUnique({ where: { id }, include: { salon: true } });
  if (!service) throw notFound('This service no longer exists.');
  if (!canManageSalon(currentUser(req), service.salon)) throw forbidden();
  return service;
}

servicesRouter.patch('/:id', async (req, res) => {
  const existing = await loadManagedService(req, idParam(req.params.id));
  const body = serviceFields.parse(req.body);
  const service = await prisma.service.update({ where: { id: existing.id }, data: body });
  await broadcastSalon(existing.salonId);
  res.json(serviceJson(service));
});

servicesRouter.delete('/:id', async (req, res) => {
  const existing = await loadManagedService(req, idParam(req.params.id));
  await prisma.service.delete({ where: { id: existing.id } });
  await broadcastSalon(existing.salonId);
  res.status(204).end();
});

// --------------------------------- Chairs ------------------------------------
// Each change is pushed to every client as `salon:changed`, so customers see
// which chairs are free as soon as staff update them.

salonsRouter.post('/:id/chairs', requireAuth, async (req, res) => {
  const salon = await loadManagedSalon(req, idParam(req.params.id));
  const body = newChair.parse(req.body ?? {});
  const count = await prisma.chair.count({ where: { salonId: salon.id } });
  if (count >= MAX_CHAIRS) throw badRequest(`A salon can have at most ${MAX_CHAIRS} chairs.`);
  const chair = await prisma.chair.create({
    data: { salonId: salon.id, name: body.name ?? `Chair ${count + 1}` },
  });
  await broadcastSalon(salon.id);
  res.status(201).json(chairJson(chair));
});

export const chairsRouter = Router();
chairsRouter.use(requireAuth);

async function loadManagedChair(req: Express.Request, id: number) {
  const chair = await prisma.chair.findUnique({ where: { id }, include: { salon: true } });
  if (!chair) throw notFound('This chair no longer exists.');
  if (!canManageSalon(currentUser(req), chair.salon)) throw forbidden();
  return chair;
}

/**
 * Rename a chair or set its status (free, busy or on_break). Staff may set
 * the status of chairs at their salon; only managers rename.
 */
chairsRouter.patch('/:id', async (req, res) => {
  const body = chairUpdate.parse(req.body);
  const id = idParam(req.params.id);
  const user = currentUser(req);
  const existing = await prisma.chair.findUnique({ where: { id }, include: { salon: true } });
  if (!existing) throw notFound('This chair no longer exists.');
  const allowed =
    body.name === undefined ? await canRunSalon(user, existing.salon) : canManageSalon(user, existing.salon);
  if (!allowed) throw forbidden();
  const statusChanged = body.status !== undefined && body.status !== existing.status;
  const chair = await prisma.chair.update({
    where: { id: existing.id },
    data: {
      ...(body.name === undefined ? {} : { name: body.name }),
      ...(statusChanged ? { status: body.status, statusSince: new Date() } : {}),
    },
  });
  await broadcastSalon(existing.salonId);
  res.json(chairJson(chair));
});

chairsRouter.delete('/:id', async (req, res) => {
  const existing = await loadManagedChair(req, idParam(req.params.id));
  const upcoming = await prisma.booking.count({
    where: {
      chairId: existing.id,
      slotStart: { gte: new Date() },
      ...activeBookingWhere(),
    },
  });
  if (upcoming > 0) {
    throw conflict(
      `${existing.name} has ${upcoming} upcoming ${upcoming === 1 ? 'appointment' : 'appointments'}. ` +
        'Cancel them first, or set the chair on break instead.',
    );
  }
  await prisma.chair.delete({ where: { id: existing.id } });
  await broadcastSalon(existing.salonId);
  res.status(204).end();
});

// --------------------------------- Staff -------------------------------------
// Owners (and admins) add existing accounts or invite new staff by email.

const staffBody = z.object({ email: z.email().trim().toLowerCase() });

salonsRouter.get('/:id/staff', requireAuth, async (req, res) => {
  const salon = await loadManagedSalon(req, idParam(req.params.id));
  const staff = await prisma.salonStaff.findMany({
    where: { salonId: salon.id },
    include: { user: true },
    orderBy: { createdAt: 'asc' },
  });
  res.json(staff.map(staffMemberJson));
});

salonsRouter.get('/:id/staff/invitations', requireAuth, async (req, res) => {
  const salon = await loadManagedSalon(req, idParam(req.params.id));
  const invitations = await prisma.staffInvitation.findMany({
    where: { salonId: salon.id },
    orderBy: { createdAt: 'asc' },
  });
  res.json(invitations.map(({ id, email, createdAt }) => ({
    id,
    email,
    created_at: createdAt.toISOString(),
  })));
});

salonsRouter.post('/:id/staff', requireAuth, async (req, res) => {
  const salon = await loadManagedSalon(req, idParam(req.params.id));
  const body = staffBody.parse(req.body);
  const user = await prisma.user.findUnique({ where: { email: body.email } });
  if (user && user.role !== Role.customer && user.role !== Role.staff) {
    throw badRequest(`That account is ${user.role === Role.admin ? 'an admin' : 'a salon owner'}, so it cannot be added as staff.`);
  }
  if (user?.emailVerified) {
    const existing = await prisma.salonStaff.findUnique({
      where: { salonId_userId: { salonId: salon.id, userId: user.id } },
    });
    if (existing) throw conflict('They already work at this salon.');
    const [member] = await prisma.$transaction([
      prisma.salonStaff.create({ data: { salonId: salon.id, userId: user.id }, include: { user: true } }),
      prisma.user.update({ where: { id: user.id }, data: { role: Role.staff } }),
    ]);
    member.user.role = Role.staff;
    res.status(201).json(staffMemberJson(member));
    return;
  }

  const existingInvitation = await prisma.staffInvitation.findUnique({
    where: { salonId_email: { salonId: salon.id, email: body.email } },
  });
  if (existingInvitation) throw conflict('An invitation has already been sent to this email.');

  const { count } = await prisma.staffInvitation.createMany({
    data: [{ salonId: salon.id, email: body.email }],
    skipDuplicates: true,
  });
  if (count === 0) throw conflict('An invitation has already been sent to this email.');
  const invitation = await prisma.staffInvitation.findUniqueOrThrow({
    where: { salonId_email: { salonId: salon.id, email: body.email } },
  });
  try {
    await getMailer().sendStaffInvitation(body.email, salon.name);
  } catch (error) {
    console.error('Sending the staff invitation failed:', error);
    await prisma.staffInvitation.delete({ where: { id: invitation.id } });
    throw new ApiError(
      502,
      'We could not send the invitation email right now. Please try again in a few minutes.',
      'email_failed',
    );
  }
  res.status(202).json({ invited: true, email: body.email });
});

salonsRouter.delete('/:id/staff/invitations/:invitationId', requireAuth, async (req, res) => {
  const salon = await loadManagedSalon(req, idParam(req.params.id));
  const invitationId = z.uuid().safeParse(req.params.invitationId);
  if (!invitationId.success) throw notFound('Staff invitation not found.');
  const removed = await prisma.staffInvitation.deleteMany({
    where: { id: invitationId.data, salonId: salon.id },
  });
  if (removed.count === 0) throw notFound('Staff invitation not found.');
  res.status(204).end();
});

salonsRouter.delete('/:id/staff/:userId', requireAuth, async (req, res) => {
  const salon = await loadManagedSalon(req, idParam(req.params.id));
  const userId = z.uuid().safeParse(req.params.userId);
  if (!userId.success) throw notFound('Staff member not found.');
  const removed = await prisma.salonStaff.deleteMany({ where: { salonId: salon.id, userId: userId.data } });
  if (removed.count === 0) throw notFound('Staff member not found.');
  await demoteStaffWithoutSalons([userId.data]);
  res.status(204).end();
});
