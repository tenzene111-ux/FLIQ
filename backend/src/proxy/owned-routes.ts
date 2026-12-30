/**
 * The routes this API answers itself. Every other /api request is passed
 * on, unchanged, to the website (WEBSITE_URL), so the phone app can use this
 * API for everything while features move over one phase at a time.
 *
 * To move a route over: add it here and add its controller.
 */
import { isSharedKvConfigured } from '../core/kv.js';
import { isR2Enabled } from '../core/r2.js';

type Method = 'GET' | 'POST' | 'DELETE' | 'PATCH' | 'PUT';

const SEGMENT = '[^/]+';
// Fixed website routes that sit where /api/users/:username would match.
const USERNAME = '(?!(?:me|blocked|suggested)(?:/|$))[^/]+';

// LIVE chat, viewers joining, pinned messages and gifts are shared through
// Redis (Upstash). Until the API has the same Redis as the website, those
// routes stay on the website, or the two would each see half of a room.
const sharedStore = isSharedKvConfigured;
// Time capsule files are checked and deleted in R2, so this API answers the
// capsule routes once it has the R2 keys; until then the website does.
const r2Keys = isR2Enabled;
const agoraKeys = () => Boolean(process.env.AGORA_APP_ID && process.env.AGORA_APP_CERTIFICATE);

const OWNED: [Method[], RegExp, (() => boolean)?][] = [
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
  // Phase 6: LIVE rooms, gifts and wallet balance.
  [['GET'], /^\/api\/gifts$/],
  [['GET'], /^\/api\/wallet$/],
  [['GET'], /^\/api\/live$/],
  [['GET'], new RegExp(`^/api/live/${SEGMENT}$`), sharedStore],
  [['GET', 'POST'], new RegExp(`^/api/live/${SEGMENT}/chat$`), sharedStore],
  [['POST', 'DELETE'], new RegExp(`^/api/live/${SEGMENT}/join$`), sharedStore],
  [['GET'], new RegExp(`^/api/live/${SEGMENT}/rtc$`), agoraKeys],
  [['GET'], new RegExp(`^/api/live/${SEGMENT}/stage$`), sharedStore],
  [['GET', 'POST'], new RegExp(`^/api/live/${SEGMENT}/gifts$`), sharedStore],
  [['GET'], new RegExp(`^/api/live/${SEGMENT}/ranking$`), sharedStore],
  [['PUT', 'DELETE'], new RegExp(`^/api/live/${SEGMENT}/goal$`), sharedStore],
  [['GET', 'PATCH'], new RegExp(`^/api/live/${SEGMENT}/settings$`)],
  [['GET'], /^\/api\/live-setup$/, agoraKeys],
  [['GET', 'PATCH', 'DELETE'], /^\/api\/fan-club(?:\/[^?]*)?$/],
  // Phase 6 part 2: starting, ending and running a LIVE, PK battles, wallet history.
  [['GET'], /^\/api\/wallet\/transactions$/],
  [['GET'], /^\/api\/analytics\/overview$/],
  [['POST'], /^\/api\/live$/, sharedStore],
  [['POST'], new RegExp(`^/api/live/${SEGMENT}/(?:go-live|end)$`), sharedStore],
  [['POST'], new RegExp(`^/api/live/${SEGMENT}/guests/(?:invite|respond)$`), sharedStore],
  [['POST', 'DELETE'], new RegExp(`^/api/live/${SEGMENT}/guests/request$`), sharedStore],
  [['DELETE'], new RegExp(`^/api/live/${SEGMENT}/guests/(?!request$|invite$|respond$)${SEGMENT}$`), sharedStore],
  [['POST', 'DELETE'], new RegExp(`^/api/live/${SEGMENT}/guests/${SEGMENT}/mute$`), sharedStore],
  [['POST'], /^\/api\/pk$/, sharedStore],
  [['GET'], /^\/api\/pk\/candidates$/, sharedStore],
  [['POST'], new RegExp(`^/api/pk/${SEGMENT}/(?:respond|end)$`), sharedStore],
  // Phase 7: direct messages, notifications, push phones, last LIVE room tools.
  [['GET'], /^\/api\/conversations$/],
  [['GET', 'POST'], new RegExp(`^/api/conversations/(?!group$|with$)${SEGMENT}/messages$`)],
  [['POST'], new RegExp(`^/api/conversations/(?!group$|with$)${SEGMENT}/read$`)],
  [['POST'], new RegExp(`^/api/conversations/with/${SEGMENT}$`)],
  [['GET'], /^\/api\/notifications$/],
  [['POST'], /^\/api\/notifications\/read-all$/],
  [['POST'], new RegExp(`^/api/notifications/(?!read-all$)${SEGMENT}/read$`)],
  [['GET'], /^\/api\/unread-counts$/],
  [['POST', 'DELETE'], /^\/api\/push\/devices$/],
  [['POST', 'DELETE'], new RegExp(`^/api/live/${SEGMENT}/pin$`), sharedStore],
  [['DELETE'], new RegExp(`^/api/live/${SEGMENT}/chat/${SEGMENT}$`), sharedStore],
  [['GET', 'POST'], new RegExp(`^/api/live/${SEGMENT}/moderators$`)],
  [['DELETE'], new RegExp(`^/api/live/${SEGMENT}/moderators/${SEGMENT}$`)],
  [['POST', 'DELETE'], new RegExp(`^/api/live/${SEGMENT}/remind$`)],
  [['POST'], new RegExp(`^/api/live/${SEGMENT}/reconnect$`)],
  [['GET'], new RegExp(`^/api/pk/(?!candidates$)${SEGMENT}/relay$`), agoraKeys],
  // FLIQ FUTURE (time capsules) and FLIQ CHOICE (interactive stories).
  [['GET', 'POST'], /^\/api\/capsules$/, r2Keys],
  [['GET', 'PATCH', 'DELETE'], new RegExp(`^/api/capsules/${SEGMENT}$`), r2Keys],
  [['POST'], new RegExp(`^/api/capsules/${SEGMENT}/(?:items|leave)$`), r2Keys],
  [['DELETE'], new RegExp(`^/api/capsules/${SEGMENT}/items/${SEGMENT}$`), r2Keys],
  [['GET', 'PUT', 'DELETE'], new RegExp(`^/api/videos/${SEGMENT}/choices$`)],
  [['POST'], new RegExp(`^/api/videos/${SEGMENT}/choices/(?:pick|progress)$`)],
  [['GET'], new RegExp(`^/api/videos/${SEGMENT}/choices/analytics$`)],
  // FLIQ DNA: lineage, credits, rights, remix requests, claims, video gifts.
  [['GET', 'POST', 'PUT', 'PATCH', 'DELETE'], new RegExp(`^/api/videos/${SEGMENT}/dna(?:/[^?]*)?$`)],
  [['GET', 'POST'], /^\/api\/dna\/[^?]+$/],
  [['GET', 'POST'], /^\/api\/admin\/dna\/[^?]+$/],
  // FLIQ CO-CREATE shared projects.
  [['GET', 'POST', 'PUT', 'PATCH', 'DELETE'], /^\/api\/cocreate(?:\/[^?]*)?$/],
  [['GET', 'POST', 'PATCH', 'DELETE'], /^\/api\/proof(?:\/[^?]*)?$/],
  [['GET', 'POST', 'PATCH', 'DELETE'], /^\/api\/memory(?:\/[^?]*)?$/],
  [['GET', 'POST', 'PATCH', 'DELETE'], /^\/api\/agent(?:\/[^?]*)?$/],
  // FLIQ VOICE BRIDGE: translated calls and messages.
  [['GET', 'POST', 'PATCH'], /^\/api\/voice(?:\/[^?]*)?$/],
  // FLIQ PORTALS: doorways between experiences and creators' journeys.
  [['GET', 'POST', 'PATCH', 'DELETE'], /^\/api\/portals(?:\/[^?]*)?$/],
  // FLIQ EVENTVERSE: events, rooms, registration, tickets, polls and questions.
  [['GET', 'POST', 'PATCH', 'DELETE'], /^\/api\/eventverse(?:\/[^?]*)?$/],
  [['GET', 'POST', 'PATCH', 'DELETE'], /^\/api\/opportunity(?:\/[^?]*)?$/],
  [['GET', 'POST', 'PATCH', 'DELETE'], /^\/api\/dream(?:\/[^?]*)?$/],
  [['GET', 'POST', 'PATCH', 'DELETE'], /^\/api\/spot(?:\/[^?]*)?$/],
  [['GET', 'POST', 'PUT'], /^\/api\/mirror(?:\/[^?]*)?$/],
  [['GET', 'POST', 'PUT', 'DELETE'], /^\/api\/realm(?:\/[^?]*)?$/],
  // Creators' playlists and scheduled posts.
  [['GET', 'POST', 'PATCH', 'DELETE'], /^\/api\/playlists(?:\/[^?]*)?$/],
  [['GET', 'POST', 'PATCH'], /^\/api\/scheduled-posts(?:\/[^?]*)?$/],
  // The sound library and Favorites (uploading a sound stays on the website).
  [['GET'], /^\/api\/sounds$/],
  [['GET'], new RegExp(`^/api/sounds/${SEGMENT}$`)],
  [['POST', 'DELETE'], new RegExp(`^/api/sounds/${SEGMENT}/save$`)],
];

/** True if this API handles the request itself. `path` excludes the query string. */
export function isOwnedRoute(method: string, path: string) {
  const p = path.length > 1 ? path.replace(/\/+$/, '') : path;
  return OWNED.some(
    ([methods, re, when]) => (methods as string[]).includes(method.toUpperCase()) && re.test(p) && (!when || when()),
  );
}
