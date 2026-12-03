CREATE TYPE "SubscriptionStatus" AS ENUM ('trial', 'active', 'expired', 'suspended');
CREATE TYPE "ComplaintStatus" AS ENUM ('open', 'in_review', 'resolved', 'dismissed');

CREATE TABLE "salon_reviews" (
    "id" UUID NOT NULL,
    "salon_id" INTEGER NOT NULL,
    "customer_id" UUID NOT NULL,
    "booking_id" UUID NOT NULL,
    "rating" INTEGER NOT NULL,
    "comment" TEXT NOT NULL DEFAULT '',
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "salon_reviews_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "salon_reviews_rating_check" CHECK ("rating" BETWEEN 1 AND 5)
);

CREATE UNIQUE INDEX "salon_reviews_booking_id_key" ON "salon_reviews"("booking_id");
CREATE INDEX "salon_reviews_salon_id_created_at_idx" ON "salon_reviews"("salon_id", "created_at");

CREATE TABLE "customer_reports" (
    "id" UUID NOT NULL,
    "customer_id" UUID NOT NULL,
    "salon_id" INTEGER,
    "booking_id" UUID,
    "subject" TEXT NOT NULL,
    "message" TEXT NOT NULL,
    "status" "ComplaintStatus" NOT NULL DEFAULT 'open',
    "admin_notes" TEXT NOT NULL DEFAULT '',
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "customer_reports_pkey" PRIMARY KEY ("id")
);

CREATE INDEX "customer_reports_status_created_at_idx" ON "customer_reports"("status", "created_at");
CREATE INDEX "customer_reports_customer_id_created_at_idx" ON "customer_reports"("customer_id", "created_at");

CREATE TABLE "salon_subscriptions" (
    "salon_id" INTEGER NOT NULL,
    "status" "SubscriptionStatus" NOT NULL DEFAULT 'trial',
    "plan_name" TEXT NOT NULL DEFAULT 'Salon Finder',
    "monthly_price" INTEGER NOT NULL DEFAULT 499,
    "trial_ends_at" TIMESTAMPTZ NOT NULL,
    "current_period_end" TIMESTAMPTZ,
    "admin_note" TEXT NOT NULL DEFAULT '',
    "updated_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "salon_subscriptions_pkey" PRIMARY KEY ("salon_id"),
    CONSTRAINT "salon_subscriptions_monthly_price_check" CHECK ("monthly_price" >= 0)
);

CREATE INDEX "salon_subscriptions_status_trial_ends_at_idx" ON "salon_subscriptions"("status", "trial_ends_at");

INSERT INTO "salon_subscriptions" ("salon_id", "trial_ends_at")
SELECT "id", CURRENT_TIMESTAMP + INTERVAL '14 days' FROM "salons";

ALTER TABLE "salon_reviews" ADD CONSTRAINT "salon_reviews_salon_id_fkey"
    FOREIGN KEY ("salon_id") REFERENCES "salons"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "salon_reviews" ADD CONSTRAINT "salon_reviews_customer_id_fkey"
    FOREIGN KEY ("customer_id") REFERENCES "users"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "salon_reviews" ADD CONSTRAINT "salon_reviews_booking_id_fkey"
    FOREIGN KEY ("booking_id") REFERENCES "bookings"("id") ON DELETE CASCADE ON UPDATE CASCADE;

ALTER TABLE "customer_reports" ADD CONSTRAINT "customer_reports_customer_id_fkey"
    FOREIGN KEY ("customer_id") REFERENCES "users"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "customer_reports" ADD CONSTRAINT "customer_reports_salon_id_fkey"
    FOREIGN KEY ("salon_id") REFERENCES "salons"("id") ON DELETE SET NULL ON UPDATE CASCADE;
ALTER TABLE "customer_reports" ADD CONSTRAINT "customer_reports_booking_id_fkey"
    FOREIGN KEY ("booking_id") REFERENCES "bookings"("id") ON DELETE SET NULL ON UPDATE CASCADE;

ALTER TABLE "salon_subscriptions" ADD CONSTRAINT "salon_subscriptions_salon_id_fkey"
    FOREIGN KEY ("salon_id") REFERENCES "salons"("id") ON DELETE CASCADE ON UPDATE CASCADE;
