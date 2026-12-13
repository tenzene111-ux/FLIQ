import { isOwnedRoute } from './owned-routes.js';

describe('isOwnedRoute', () => {
  beforeEach(() => {
    process.env.UPSTASH_REDIS_REST_URL = 'http://redis';
    process.env.UPSTASH_REDIS_REST_TOKEN = 't';
    process.env.AGORA_APP_ID = 'a';
    process.env.AGORA_APP_CERTIFICATE = 'c';
  });
  afterEach(() => {
    for (const k of ['UPSTASH_REDIS_REST_URL', 'UPSTASH_REDIS_REST_TOKEN', 'AGORA_APP_ID', 'AGORA_APP_CERTIFICATE']) delete process.env[k];
  });

  it('keeps shared LIVE routes on the website until the API has Redis and Agora keys', () => {
    for (const k of ['UPSTASH_REDIS_REST_URL', 'UPSTASH_REDIS_REST_TOKEN', 'AGORA_APP_ID', 'AGORA_APP_CERTIFICATE']) delete process.env[k];
    expect(isOwnedRoute('POST', '/api/live/live1/chat')).toBe(false);
    expect(isOwnedRoute('POST', '/api/live/live1/gifts')).toBe(false);
    expect(isOwnedRoute('GET', '/api/live/live1/rtc')).toBe(false);
    expect(isOwnedRoute('POST', '/api/live')).toBe(false);
    expect(isOwnedRoute('POST', '/api/pk/pk1/respond')).toBe(false);
    expect(isOwnedRoute('GET', '/api/live')).toBe(true);
    expect(isOwnedRoute('GET', '/api/wallet')).toBe(true);
  });

  it.each([
    ['GET', '/api/health'],
    ['GET', '/api/auth/me'],
    ['GET', '/api/videos/feed'],
    ['POST', '/api/videos/abc123/like'],
    ['DELETE', '/api/videos/abc123/like'],
    ['POST', '/api/videos/abc123/view'],
    ['POST', '/api/videos/abc123/share'],
    ['GET', '/api/videos/abc123/comments'],
    ['POST', '/api/videos/abc123/comments'],
    ['GET', '/api/users/maya'],
    ['GET', '/api/users/maya/'],
    ['GET', '/api/users/maya/videos'],
    ['POST', '/api/users/maya/follow'],
    ['DELETE', '/api/users/maya/follow'],
    ['GET', '/api/gifts'],
    ['GET', '/api/wallet'],
    ['GET', '/api/live'],
    ['GET', '/api/live/live1'],
    ['GET', '/api/live/live1/chat'],
    ['POST', '/api/live/live1/chat'],
    ['POST', '/api/live/live1/join'],
    ['DELETE', '/api/live/live1/join'],
    ['GET', '/api/live/live1/rtc'],
    ['GET', '/api/live/live1/stage'],
    ['POST', '/api/live/live1/gifts'],
    ['GET', '/api/wallet/transactions'],
    ['GET', '/api/analytics/overview'],
    ['POST', '/api/live'],
    ['POST', '/api/live/live1/go-live'],
    ['POST', '/api/live/live1/end'],
    ['POST', '/api/live/live1/guests/invite'],
    ['POST', '/api/live/live1/guests/respond'],
    ['POST', '/api/live/live1/guests/request'],
    ['DELETE', '/api/live/live1/guests/request'],
    ['DELETE', '/api/live/live1/guests/maya'],
    ['POST', '/api/live/live1/guests/maya/mute'],
    ['DELETE', '/api/live/live1/guests/maya/mute'],
    ['POST', '/api/pk'],
    ['GET', '/api/pk/candidates'],
    ['POST', '/api/pk/pk1/respond'],
    ['POST', '/api/pk/pk1/end'],
  ])('answers %s %s itself', (method, path) => {
    expect(isOwnedRoute(method, path)).toBe(true);
  });

  it.each([
    ['POST', '/api/auth/login'],
    ['GET', '/api/users/me'],
    ['GET', '/api/users/me/following'],
    ['GET', '/api/users/blocked'],
    ['GET', '/api/users/suggested'],
    ['GET', '/api/users/maya/followers'],
    ['PATCH', '/api/users/maya'],
    ['GET', '/api/videos/abc123'],
    ['POST', '/api/videos/abc123/save'],
    ['PUT', '/api/videos/abc123/like'],
    ['POST', '/api/wallet/purchase'],
    ['GET', '/api/wallet/packages'],
    ['GET', '/api/creator/monetization'],
    ['POST', '/api/promotions'],
    ['POST', '/api/live/live1/broadcast'],
    ['POST', '/api/live/live1/pin'],
    ['DELETE', '/api/live/live1/guests/invite'],
    ['POST', '/api/pk/pk1/relay'],
    ['GET', '/health'],
  ])('passes %s %s to the website', (method, path) => {
    expect(isOwnedRoute(method, path)).toBe(false);
  });
});
