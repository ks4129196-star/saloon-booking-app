CREATE TABLE "staff_invitations" (
    "id" UUID NOT NULL,
    "salon_id" INTEGER NOT NULL,
    "email" TEXT NOT NULL,
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "staff_invitations_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "staff_invitations_salon_id_email_key" ON "staff_invitations"("salon_id", "email");
CREATE INDEX "staff_invitations_email_idx" ON "staff_invitations"("email");

ALTER TABLE "staff_invitations" ADD CONSTRAINT "staff_invitations_salon_id_fkey"
FOREIGN KEY ("salon_id") REFERENCES "salons"("id") ON DELETE CASCADE ON UPDATE CASCADE;
