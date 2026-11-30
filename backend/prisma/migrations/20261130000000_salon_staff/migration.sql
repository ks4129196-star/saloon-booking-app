-- Staff accounts: a "staff" role, and which salons each staff member works at.
-- AlterEnum
ALTER TYPE "Role" ADD VALUE 'staff';

-- CreateTable
CREATE TABLE "salon_staff" (
    "salon_id" INTEGER NOT NULL,
    "user_id" UUID NOT NULL,
    "created_at" TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "salon_staff_pkey" PRIMARY KEY ("salon_id","user_id")
);

-- CreateIndex
CREATE INDEX "salon_staff_user_id_idx" ON "salon_staff"("user_id");

-- AddForeignKey
ALTER TABLE "salon_staff" ADD CONSTRAINT "salon_staff_salon_id_fkey" FOREIGN KEY ("salon_id") REFERENCES "salons"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "salon_staff" ADD CONSTRAINT "salon_staff_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "users"("id") ON DELETE CASCADE ON UPDATE CASCADE;
