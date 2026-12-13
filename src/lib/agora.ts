import agoraTokenPackage from "agora-token";

// agora-token is a CommonJS package: take its parts from the default export so
// this file also loads in the API's plain-Node ES modules (backend/src/core).
const { RtcTokenBuilder, RtcRole } = agoraTokenPackage;

/**
 * Agora carries live video for rooms started from the phone apps: the host,
 * co-hosts on stage, and (later) PK battles and audio rooms. FLIQ never runs
 * a video server: Agora does, and this file only hands out short-lived room
 * passes ("tokens") so Agora knows who may join a room and who may speak.
 *
 * Env:
 *   AGORA_APP_ID           — Agora Console → Projects → App ID
 *   AGORA_APP_CERTIFICATE  — the same project's Primary Certificate (secret)
 *
 * Channel name = the LiveStream id. Agora user ids are numbers, so each FLIQ
 * user id maps to a stable 32-bit number (agoraUid).
 */
export const AGORA_TOKEN_TTL_SECONDS = 60 * 60; // apps ask for a fresh pass before this runs out

export function isAgoraConfigured() {
  return Boolean(process.env.AGORA_APP_ID && process.env.AGORA_APP_CERTIFICATE);
}

/** Stable, non-zero 32-bit number for a user id (FNV-1a). */
export function agoraUid(userId: string) {
  let h = 0x811c9dc5;
  for (let i = 0; i < userId.length; i++) {
    h ^= userId.charCodeAt(i);
    h = Math.imul(h, 0x01000193) >>> 0;
  }
  return h === 0 ? 1 : h;
}

export type AgoraRole = "publisher" | "subscriber";

/**
 * A room pass for one user in one live room. Publishers (host, accepted
 * co-hosts) may send camera and microphone; subscribers may only watch.
 * Agora only enforces the difference once "co-host authentication" is
 * switched on for the project (see the Admin → Services steps).
 */
export function buildRoomPass(channel: string, userId: string, role: AgoraRole) {
  const uid = agoraUid(userId);
  return { appId: process.env.AGORA_APP_ID!, channel, uid, token: agoraToken(channel, uid, role), role, expiresIn: AGORA_TOKEN_TTL_SECONDS };
}

/** A token for a numeric Agora id (0 = "whoever is sending", used by PK relays). */
export function agoraToken(channel: string, uid: number, role: AgoraRole) {
  return RtcTokenBuilder.buildTokenWithUid(
    process.env.AGORA_APP_ID!,
    process.env.AGORA_APP_CERTIFICATE!,
    channel,
    uid,
    role === "publisher" ? RtcRole.PUBLISHER : RtcRole.SUBSCRIBER,
    AGORA_TOKEN_TTL_SECONDS,
    AGORA_TOKEN_TTL_SECONDS
  );
}
