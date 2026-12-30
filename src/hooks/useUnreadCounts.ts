"use client";

import { useEffect, useSyncExternalStore } from "react";
import { useAuthStore } from "@/store/auth";
import { isRealtimeLive, onRealtime } from "@/lib/realtime-client";

// One shared poller for the whole app. The sidebar, bottom nav and feed header
// all show unread badges; before, each started its own 20s poll, so every
// page load fired three identical requests (and kept firing them).
// With live updates (Phase 5) the badges refresh the moment something arrives,
// and the poll only runs once a minute as a safety net.
type Counts = { notifications: number; messages: number };

const POLL_MS = 20000;
const LIVE_POLL_MS = 60000;
let counts: Counts = { notifications: 0, messages: 0 };
const listeners = new Set<() => void>();
let subscribers = 0;
let timer: ReturnType<typeof setInterval> | null = null;
let stopLive: (() => void) | null = null;
let lastPoll = 0;

function tick() {
  if (isRealtimeLive() && Date.now() - lastPoll < LIVE_POLL_MS) return;
  poll();
}

async function poll() {
  lastPoll = Date.now();
  try {
    const res = await fetch("/api/unread-counts", { cache: "no-store" });
    if (!res.ok) return;
    const data = await res.json();
    counts = { notifications: data.notifications ?? 0, messages: data.messages ?? 0 };
    listeners.forEach((l) => l());
  } catch {
    // silent — badge counts are non-critical, next poll will retry
  }
}

function startPolling() {
  subscribers += 1;
  if (subscribers === 1) {
    poll();
    timer = setInterval(tick, POLL_MS);
    stopLive = onRealtime(() => poll());
  }
  return () => {
    subscribers -= 1;
    if (subscribers === 0) {
      if (timer) clearInterval(timer);
      timer = null;
      stopLive?.();
      stopLive = null;
    }
  };
}

function subscribe(listener: () => void) {
  listeners.add(listener);
  return () => listeners.delete(listener);
}

const getSnapshot = () => counts;
const EMPTY: Counts = { notifications: 0, messages: 0 };
const getServerSnapshot = () => EMPTY;

export function useUnreadCounts(): Counts {
  const user = useAuthStore((s) => s.user);
  const current = useSyncExternalStore(subscribe, getSnapshot, getServerSnapshot);

  useEffect(() => {
    if (!user) return;
    return startPolling();
  }, [user]);

  return user ? current : EMPTY;
}
