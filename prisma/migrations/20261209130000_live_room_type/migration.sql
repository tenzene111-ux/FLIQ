-- Audio rooms: voice-only LIVEs with seats on stage.
ALTER TABLE "LiveStream" ADD COLUMN     "roomType" TEXT NOT NULL DEFAULT 'video';
