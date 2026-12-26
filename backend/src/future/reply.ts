import type { Response } from 'express';
import type { Reply } from '../core/route-reply.js';

/** Sends a shared handler's reply (same status and body as the website). */
export function send(res: Response, r: Reply) {
  res.status(r.status);
  return r.body;
}
