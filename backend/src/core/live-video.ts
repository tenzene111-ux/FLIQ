/**
 * Real live video for LIVE rooms via Cloudflare Stream WebRTC (WHIP/WHEP).
 *
 * The host's browser publishes its camera straight to Cloudflare over
 * WebRTC (WHIP) and every viewer plays it from Cloudflare's network
 * (WHEP), with well under a second of delay. Our server only creates and
 * deletes the "live input" — no video ever passes through Vercel.
 *
 * Uses the same CLOUDFLARE_ACCOUNT_ID / CLOUDFLARE_STREAM_TOKEN as
 * video-stream.ts. Without them, LIVE keeps working with chat, gifts and
 * reactions, and viewers see the host's profile instead of video.
 */

const API = "https://api.cloudflare.com/client/v4";

export function isLiveVideoEnabled() {
  return Boolean(process.env.CLOUDFLARE_ACCOUNT_ID && process.env.CLOUDFLARE_STREAM_TOKEN);
}

type LiveInput = {
  uid: string;
  webRTC?: { url?: string };
  webRTCPlayback?: { url?: string };
};

async function cf<T>(path: string, init?: RequestInit): Promise<T> {
  const res = await fetch(`${API}/accounts/${process.env.CLOUDFLARE_ACCOUNT_ID}/stream/live_inputs${path}`, {
    ...init,
    headers: { Authorization: `Bearer ${process.env.CLOUDFLARE_STREAM_TOKEN}`, "Content-Type": "application/json", ...init?.headers },
  });
  if (res.status === 204) return undefined as T;
  const body = (await res.json().catch(() => null)) as { success?: boolean; result?: T; errors?: unknown } | null;
  if (!res.ok || !body?.success) throw new Error(`Cloudflare live input request failed (${res.status}): ${JSON.stringify(body?.errors ?? body)}`);
  return body.result as T;
}

/** Creates a WebRTC live input for one LIVE. Not recorded (WebRTC inputs can't be). */
export async function createLiveInput(liveStreamId: string) {
  const input = await cf<LiveInput>("", {
    method: "POST",
    body: JSON.stringify({ meta: { name: `fliq-live-${liveStreamId}` }, recording: { mode: "off" } }),
  });
  if (!input.webRTC?.url || !input.webRTCPlayback?.url) throw new Error("Cloudflare live input has no WebRTC URLs");
  return { uid: input.uid, whipUrl: input.webRTC.url, whepUrl: input.webRTCPlayback.url };
}

/** The publish (WHIP) URL is a credential: fetched on demand for the host, never stored or sent to viewers. */
export async function getWhipUrl(uid: string) {
  const input = await cf<LiveInput>(`/${uid}`);
  if (!input.webRTC?.url) throw new Error("Cloudflare live input has no WebRTC publish URL");
  return input.webRTC.url;
}

export async function deleteLiveInput(uid: string) {
  try {
    await cf(`/${uid}`, { method: "DELETE" });
  } catch (err) {
    console.error(`[live] could not delete live input ${uid}`, err);
  }
}
