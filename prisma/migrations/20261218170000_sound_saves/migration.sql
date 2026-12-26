-- Sound Favorites: sounds someone saved in the sound picker.

-- CreateTable
CREATE TABLE "SoundSave" (
    "userId" TEXT NOT NULL,
    "soundId" TEXT NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "SoundSave_pkey" PRIMARY KEY ("userId","soundId")
);

-- CreateIndex
CREATE INDEX "SoundSave_userId_createdAt_idx" ON "SoundSave"("userId", "createdAt");

-- AddForeignKey
ALTER TABLE "SoundSave" ADD CONSTRAINT "SoundSave_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "SoundSave" ADD CONSTRAINT "SoundSave_soundId_fkey" FOREIGN KEY ("soundId") REFERENCES "Sound"("id") ON DELETE CASCADE ON UPDATE CASCADE;
