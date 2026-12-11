import { isOwnedRoute } from './owned-routes.js';

describe('isOwnedRoute', () => {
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
    ['GET', '/api/live'],
    ['GET', '/api/wallet'],
    ['GET', '/health'],
  ])('passes %s %s to the website', (method, path) => {
    expect(isOwnedRoute(method, path)).toBe(false);
  });
});
