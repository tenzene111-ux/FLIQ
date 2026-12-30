import { Readable } from 'node:stream';
import type { NextFunction, Request, Response } from 'express';
import { isOwnedRoute } from './owned-routes.js';

// Headers that belong to one connection and must not be passed along.
const HOP_BY_HOP = new Set([
  'connection',
  'keep-alive',
  'proxy-authenticate',
  'proxy-authorization',
  'te',
  'trailer',
  'transfer-encoding',
  'upgrade',
  'expect',
  'host',
  'content-length',
]);

/**
 * Passes every /api request this API doesn't handle yet to the website, and
 * the website's answer back, byte for byte: same status, headers, cookies
 * and body. Requests outside /api get a 404.
 */
export function websiteProxy(websiteUrl: string) {
  const base = websiteUrl.replace(/\/+$/, '');
  return async (req: Request, res: Response, next: NextFunction) => {
    const path = req.path;
    if (isOwnedRoute(req.method, path)) return next();
    if (!path.startsWith('/api/')) return res.status(404).json({ error: 'Not found' });

    const headers = new Headers();
    for (const [name, value] of Object.entries(req.headers)) {
      if (value === undefined || HOP_BY_HOP.has(name)) continue;
      if (Array.isArray(value)) value.forEach((v) => headers.append(name, v));
      else headers.set(name, value);
    }
    // The website rate-limits by the visitor's address.
    const client = req.ip ?? req.socket.remoteAddress;
    if (client) headers.set('x-forwarded-for', [req.headers['x-forwarded-for'], client].filter(Boolean).join(', '));
    // Ask for an uncompressed answer, so it can be passed on exactly.
    headers.set('accept-encoding', 'identity');

    const hasBody = !['GET', 'HEAD'].includes(req.method);
    let upstream: globalThis.Response;
    try {
      upstream = await fetch(base + req.originalUrl, {
        method: req.method,
        headers,
        body: hasBody ? (Readable.toWeb(req) as ReadableStream) : undefined,
        redirect: 'manual',
        // Needed to stream a request body.
        ...(hasBody ? { duplex: 'half' } : {}),
        signal: AbortSignal.timeout(60_000),
      } as RequestInit);
    } catch (err) {
      console.error('[proxy] website unreachable', req.method, path, err);
      return res.status(502).json({ error: "Can't reach FLIQ right now. Please try again." });
    }

    res.status(upstream.status);
    upstream.headers.forEach((value, name) => {
      if (HOP_BY_HOP.has(name) || name === 'content-encoding' || name === 'set-cookie') return;
      res.setHeader(name, value);
    });
    const cookies = upstream.headers.getSetCookie();
    if (cookies.length) res.setHeader('set-cookie', cookies);

    if (!upstream.body) return res.end();
    Readable.fromWeb(upstream.body as import('node:stream/web').ReadableStream).pipe(res);
  };
}
