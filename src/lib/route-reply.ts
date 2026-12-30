// A framework-free reply, so the website (Next.js) and the AWS API (NestJS)
// can run the same request handlers and answer exactly alike.

export type Reply = { status: number; body: Record<string, unknown> };

export const ok = (body: Record<string, unknown>, status = 200): Reply => ({ status, body });
export const fail = (error: string, status: number): Reply => ({ status, body: { error } });
