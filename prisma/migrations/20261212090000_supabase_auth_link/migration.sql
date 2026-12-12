-- Phase 3: link each FLIQ account to its Supabase Auth user.
ALTER TABLE "User" ADD COLUMN "authUserId" UUID;
CREATE UNIQUE INDEX "User_authUserId_key" ON "User"("authUserId");
