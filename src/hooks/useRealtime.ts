"use client";

import { useEffect, useRef, useSyncExternalStore } from "react";
import { isRealtimeLive, onRealtime, onRealtimeLiveChange, type RealtimeEvent } from "@/lib/realtime-client";
import { useAuthStore } from "@/store/auth";

/** Runs `handler` for each live signal (new notification, message, read) while the component is mounted. */
export function useRealtime(handler: (e: RealtimeEvent) => void) {
  const user = useAuthStore((s) => s.user);
  const ref = useRef(handler);
  useEffect(() => {
    ref.current = handler;
  });
  useEffect(() => {
    if (!user) return;
    return onRealtime((e) => ref.current(e));
  }, [user]);
}

/** True while live updates are connected, so pages can poll less often. */
export function useRealtimeLive() {
  return useSyncExternalStore(onRealtimeLiveChange, isRealtimeLive, () => false);
}
