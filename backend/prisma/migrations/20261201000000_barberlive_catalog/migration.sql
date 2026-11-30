-- BarberLive: salon category, amenities and photos; favourites; offers; and
-- the discount a booking got.

-- CreateEnum
CREATE TYPE "SalonCategory" AS ENUM ('male', 'female', 'unisex');

-- CreateEnum
CREATE TYPE "OfferKind" AS ENUM ('percent', 'flat');

-- AlterTable
ALTER TABLE "salons" ADD COLUMN "category" "SalonCategory" NOT NULL DEFAULT 'unisex',
ADD COLUMN "amenities" TEXT[] DEFAULT ARRAY[]::TEXT[],
ADD COLUMN "images" TEXT[] DEFAULT ARRAY[]::TEXT[];

-- AlterTable
ALTER TABLE "bookings" ADD COLUMN "subtotal" INTEGER NOT NULL DEFAULT 0,
ADD COLUMN "discount" INTEGER NOT NULL DEFAULT 0,
ADD COLUMN "offer_title" TEXT NOT NULL DEFAULT '';

-- Bookings made before discounts existed paid the full price.
UPDATE "bookings" SET "subtotal" = "total";

-- Best guess for existing salons from their type and free-text highlights;
-- owners can change it in the app.
UPDATE "salons" SET "category" = 'female'
  WHERE "type" ILIKE '%ladies%' OR 'Women only' = ANY ("highlights");
UPDATE "salons" SET "category" = 'male'
  WHERE "category" = 'unisex'
    AND ("type" ILIKE '%barber%' OR "type" ILIKE '%men''s%' OR 'Men only' = ANY ("highlights"));
UPDATE "salons" SET "amenities" = ARRAY(
  SELECT a FROM (VALUES
    ('ac', 'AC' = ANY ("highlights")),
    ('parking', 'Parking' = ANY ("highlights")),
    ('home_service', 'Home service available' = ANY ("highlights")),
    ('walk_in', 'Walk-ins welcome' = ANY ("highlights")),
    ('wifi', 'Wi-Fi' = ANY ("highlights")),
    ('card_upi', 'Card / UPI accepted' = ANY ("highlights") OR 'UPI accepted' = ANY ("highlights"))
  ) AS t(a, present) WHERE present
);

-- CreateTable
CREATE TABLE "favorites" (
    "user_id" UUID NOT NULL,
    "salon_id" INTEGER NOT NULL,
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "favorites_pkey" PRIMARY KEY ("user_id","salon_id")
);

-- CreateTable
CREATE TABLE "offers" (
    "id" SERIAL NOT NULL,
    "salon_id" INTEGER NOT NULL,
    "title" TEXT NOT NULL,
    "kind" "OfferKind" NOT NULL,
    "value" INTEGER NOT NULL,
    "service_id" INTEGER,
    "min_total" INTEGER NOT NULL DEFAULT 0,
    "starts_at" TIMESTAMPTZ,
    "ends_at" TIMESTAMPTZ,
    "active" BOOLEAN NOT NULL DEFAULT true,
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "offers_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "offers_value_check" CHECK (
      "value" > 0 AND ("kind" <> 'percent' OR "value" <= 90)
    ),
    CONSTRAINT "offers_min_total_check" CHECK ("min_total" >= 0)
);

-- CreateIndex
CREATE INDEX "favorites_salon_id_idx" ON "favorites"("salon_id");

-- CreateIndex
CREATE INDEX "offers_salon_id_idx" ON "offers"("salon_id");

-- CreateIndex
CREATE INDEX "salons_category_idx" ON "salons"("category");

-- AddForeignKey
ALTER TABLE "favorites" ADD CONSTRAINT "favorites_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "users"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "favorites" ADD CONSTRAINT "favorites_salon_id_fkey" FOREIGN KEY ("salon_id") REFERENCES "salons"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "offers" ADD CONSTRAINT "offers_salon_id_fkey" FOREIGN KEY ("salon_id") REFERENCES "salons"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "offers" ADD CONSTRAINT "offers_service_id_fkey" FOREIGN KEY ("service_id") REFERENCES "services"("id") ON DELETE CASCADE ON UPDATE CASCADE;
