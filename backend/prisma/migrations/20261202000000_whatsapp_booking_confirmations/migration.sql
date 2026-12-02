-- WhatsApp booking confirmations and their durable delivery queue.

CREATE TYPE "NotificationStatus" AS ENUM ('pending', 'processing', 'sent', 'failed', 'skipped');

ALTER TABLE "bookings"
ADD COLUMN "whatsapp_opt_in" BOOLEAN NOT NULL DEFAULT false;

CREATE TABLE "booking_confirmation_notifications" (
    "id" UUID NOT NULL,
    "booking_id" UUID NOT NULL,
    "recipient_phone" TEXT NOT NULL,
    "status" "NotificationStatus" NOT NULL DEFAULT 'pending',
    "attempts" INTEGER NOT NULL DEFAULT 0,
    "last_error" TEXT,
    "next_attempt_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "locked_at" TIMESTAMPTZ,
    "sent_at" TIMESTAMPTZ,
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "booking_confirmation_notifications_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "booking_confirmation_notifications_booking_id_key"
ON "booking_confirmation_notifications"("booking_id");

CREATE INDEX "booking_confirmation_notifications_status_next_attempt_at_idx"
ON "booking_confirmation_notifications"("status", "next_attempt_at");

ALTER TABLE "booking_confirmation_notifications"
ADD CONSTRAINT "booking_confirmation_notifications_booking_id_fkey"
FOREIGN KEY ("booking_id") REFERENCES "bookings"("id") ON DELETE CASCADE ON UPDATE CASCADE;
