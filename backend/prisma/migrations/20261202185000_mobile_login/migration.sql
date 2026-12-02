-- Add an optional unique mobile number for phone/password sign-in.

ALTER TABLE "users" ADD COLUMN "phone" TEXT;

CREATE UNIQUE INDEX "users_phone_key" ON "users"("phone");
