// What customers browse and filter by beyond the basics: the fixed list of
// amenities, and offers (discounts) with the rules for applying them.
//
// Prices and discounts are always worked out here from the database. The app
// never sends a price, so it cannot give itself a discount.

import type { Offer, Service } from '../generated/prisma/client.js';
import { OfferKind } from '../generated/prisma/enums.js';

/** Facilities an owner can tick. Stored as these keys in `salons.amenities`. */
export const AMENITIES = ['ac', 'parking', 'home_service', 'walk_in', 'wifi', 'card_upi'] as const;
export type Amenity = (typeof AMENITIES)[number];

/** Is [offer] running at [now]? (Ignores whether the bill qualifies.) */
export function offerIsLive(offer: Offer, now = new Date()) {
  return (
    offer.active &&
    (offer.startsAt === null || offer.startsAt <= now) &&
    (offer.endsAt === null || offer.endsAt > now)
  );
}

/** Rupees [offer] takes off a bill of [services]; 0 when it does not apply. */
export function offerDiscount(offer: Offer, services: Pick<Service, 'id' | 'price'>[]) {
  const subtotal = services.reduce((sum, s) => sum + s.price, 0);
  if (subtotal < offer.minTotal) return 0;
  const base =
    offer.serviceId === null
      ? subtotal
      : services.filter((s) => s.id === offer.serviceId).reduce((sum, s) => sum + s.price, 0);
  if (base <= 0) return 0;
  const off = offer.kind === OfferKind.percent ? Math.floor((base * offer.value) / 100) : offer.value;
  return Math.max(0, Math.min(off, base));
}

export interface Quote {
  subtotal: number;
  discount: number;
  total: number;
  offer: Offer | null;
}

/**
 * The price of [services] with the single best live offer applied. Something
 * is always left to pay (at least ₹1) on a non-free bill, so an online payment
 * can still be taken.
 */
export function quote(services: Pick<Service, 'id' | 'price'>[], offers: Offer[], now = new Date()): Quote {
  const subtotal = services.reduce((sum, s) => sum + s.price, 0);
  let best: Offer | null = null;
  let discount = 0;
  for (const offer of offers) {
    if (!offerIsLive(offer, now)) continue;
    const off = offerDiscount(offer, services);
    if (off > discount) {
      best = offer;
      discount = off;
    }
  }
  if (subtotal > 0) discount = Math.min(discount, subtotal - 1);
  if (discount <= 0) return { subtotal, discount: 0, total: subtotal, offer: null };
  return { subtotal, discount, total: subtotal - discount, offer: best };
}
