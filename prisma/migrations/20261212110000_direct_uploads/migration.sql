-- Phase 4: posts uploaded straight to Cloudflare Stream wait in status "processing" until encoded.
ALTER TABLE "Video" ADD COLUMN "publishOnReady" TEXT;
