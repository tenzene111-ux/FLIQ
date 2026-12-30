"use client";

import { RealtimeClient, type RealtimeChannel } from "@supabase/realtime-js";

/**
 * Live updates in the browser (Phase 5).
 *
 * The database posts a small signal on the signed-in person's private Supabase
 * Realtime channel whenever they get a notification or a message, or someone
 * reads their conversation (see the realtime migration). Pages subscribe with
 * `onRealtime` and reload the affected data straight away, instead of waiting
 * for their next poll. If Realtime isn't set up or the connection drops, pages
 * keep polling as before; `isRealtimeLive()` lets them poll less while it works.
 */

export type RealtimeEvent =
  | { event: "notification"; payload: { id: string; type: string } }
  | { event: "message"; payload: { conversationId: string; messageId: string; senderId: string } }
  | { event: "read"; payload: { conversationId: string; userId: string } };

type Listener = (e: RealtimeEvent) => void;
type SessionInfo = { enabled: boolean; url?: string; key?: string; topic?: string; accessToken?: string; expiresAt?: number };

const listeners = new Set<Listener>();
const liveListeners = new Set<() => void>();
let client: RealtimeClient | null = null;
let channel: RealtimeChannel | null = null;
let session: SessionInfo | null = null;
let live = false;
let starting = false;
let stopTimer: ReturnType<typeof setTimeout> | null = null;

function setLive(value: boolean) {
  if (live === value) return;
  live = value;
  liveListeners.forEach((l) => l());
}

async function fetchSession(): Promise<SessionInfo | null> {
  try {
    const res = await fetch("/api/realtime/session", { cache: "no-store" });
    if (!res.ok) return null;
    return (await res.json()) as SessionInfo;
  } catch {
    return null;
  }
}

async function accessToken(): Promise<string | null> {
  const now = Date.now() / 1000;
  if (!session?.accessToken || (session.expiresAt ?? 0) - now < 60) {
    const fresh = await fetchSession();
    if (fresh?.enabled && fresh.accessToken) session = fresh;
  }
  return session?.accessToken ?? null;
}

async function start() {
  if (starting || client) return;
  starting = true;
  try {
    const info = await fetchSession();
    if (!info?.enabled || !info.url || !info.key || !info.topic || !info.accessToken) return;
    if (listeners.size === 0) return; // everyone left while we were connecting
    session = info;
    client = new RealtimeClient(`${info.url}/realtime/v1`, {
      params: { apikey: info.key },
      accessToken,
    });
    await client.setAuth(info.accessToken);
    channel = client.channel(info.topic, { config: { private: true } });
    channel
      .on("broadcast", { event: "*" }, (msg: { event: string; payload?: unknown }) => {
        const e = { event: msg.event, payload: msg.payload } as RealtimeEvent;
        listeners.forEach((l) => l(e));
      })
      .subscribe((status) => setLive(status === "SUBSCRIBED"));
  } catch (err) {
    console.warn("[realtime] live updates unavailable:", err);
    stop();
  } finally {
    starting = false;
  }
}

function stop() {
  setLive(false);
  if (channel && client) client.removeChannel(channel).catch(() => {});
  client?.disconnect();
  channel = null;
  client = null;
  session = null;
}

/** Calls `listener` for every live signal while subscribed. Returns an unsubscribe function. */
export function onRealtime(listener: Listener): () => void {
  listeners.add(listener);
  if (stopTimer) {
    clearTimeout(stopTimer);
    stopTimer = null;
  }
  void start();
  return () => {
    listeners.delete(listener);
    if (listeners.size === 0) {
      // Pages unmount and remount when navigating; don't reconnect each time.
      stopTimer = setTimeout(() => {
        stopTimer = null;
        if (listeners.size === 0) stop();
      }, 10_000);
    }
  };
}

/** True while the live channel is connected. */
export function isRealtimeLive() {
  return live;
}

/** Subscribe to changes of `isRealtimeLive()` (for useSyncExternalStore). */
export function onRealtimeLiveChange(listener: () => void): () => void {
  liveListeners.add(listener);
  return () => liveListeners.delete(listener);
}
