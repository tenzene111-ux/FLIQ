/**
 * The routes this API answers itself. Every other /api request is passed
 * on, unchanged, to the website (WEBSITE_URL), so the phone app can use this
 * API for everything while features move over one phase at a time.
 *
 * To move a route over: add it here and add its controller.
 */
type Method = 'GET' | 'POST' | 'DELETE' | 'PATCH' | 'PUT';

const SEGMENT = '[^/]+';
// Fixed website routes that sit where /api/users/:username would match.
const USERNAME = '(?!(?:me|blocked|suggested)(?:/|$))[^/]+';

const OWNED: [Method[], RegExp][] = [
  [['GET'], /^\/api\/health$/],
  [['GET'], /^\/api\/auth\/me$/],
  [['GET'], /^\/api\/videos\/feed$/],
  [['POST', 'DELETE'], new RegExp(`^/api/videos/(?!feed$)${SEGMENT}/like$`)],
  [['POST'], new RegExp(`^/api/videos/${SEGMENT}/view$`)],
  [['POST'], new RegExp(`^/api/videos/${SEGMENT}/share$`)],
  [['GET', 'POST'], new RegExp(`^/api/videos/${SEGMENT}/comments$`)],
  [['GET'], new RegExp(`^/api/users/${USERNAME}$`)],
  [['GET'], new RegExp(`^/api/users/${USERNAME}/videos$`)],
  [['POST', 'DELETE'], new RegExp(`^/api/users/${USERNAME}/follow$`)],
];

/** True if this API handles the request itself. `path` excludes the query string. */
export function isOwnedRoute(method: string, path: string) {
  const p = path.length > 1 ? path.replace(/\/+$/, '') : path;
  return OWNED.some(([methods, re]) => (methods as string[]).includes(method.toUpperCase()) && re.test(p));
}
