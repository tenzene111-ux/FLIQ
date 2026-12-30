import type { Request } from 'express';
import { rateLimit } from '../core/rate-limit.js';

/** Same as the website's checkRateLimit (src/lib/api.ts). */
export async function checkRateLimit(req: Request, bucket: string, limit: number, windowMs: number) {
  const ip = (req.headers['x-forwarded-for'] as string | undefined) || 'local';
  const { ok } = await rateLimit(`${bucket}:${ip}`, limit, windowMs);
  return ok;
}

/** Same as the website's extractMentions (src/lib/utils.ts). */
export function extractMentions(text: string): string[] {
  const matches = text.match(/@[a-zA-Z0-9_.]+/g) || [];
  return Array.from(new Set(matches.map((m) => m.slice(1).toLowerCase())));
}

export function queryParam(req: Request, name: string): string | null {
  const v = req.query[name];
  if (typeof v === 'string') return v;
  if (Array.isArray(v) && typeof v[0] === 'string') return v[0];
  return null;
}
