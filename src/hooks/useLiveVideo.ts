"use client";

import { useEffect, useRef, useState } from "react";
import { playWhep, publishWhip, replaceTracks, type RtcSession } from "@/lib/webrtc-whip";

export type BroadcastStatus = "idle" | "connecting" | "live" | "reconnecting" | "unavailable";

const RETRY_MS = [1000, 2000, 4000, 8000, 15000];

/**
 * Host side: sends the camera to viewers while the LIVE is on air.
 * Reconnects on its own if the network drops, and swaps tracks in place
 * when the camera is flipped or re-acquired.
 */
export function useLiveBroadcast(liveId: string, media: MediaStream | null, enabled: boolean) {
  const [status, setStatus] = useState<BroadcastStatus>("idle");
  const sessionRef = useRef<RtcSession | null>(null);
  const mediaRef = useRef(media);

  useEffect(() => {
    mediaRef.current = media;
    if (media && sessionRef.current) replaceTracks(sessionRef.current.pc, media);
  }, [media]);

  const hasMedia = Boolean(media);
  useEffect(() => {
    if (!enabled || !hasMedia) return;
    let stopped = false;
    let attempt = 0;
    let timer: ReturnType<typeof setTimeout> | undefined;

    const retry = () => {
      if (stopped) return;
      sessionRef.current?.close();
      sessionRef.current = null;
      setStatus("reconnecting");
      timer = setTimeout(connect, RETRY_MS[Math.min(attempt++, RETRY_MS.length - 1)]);
    };

    async function connect() {
      if (stopped || !mediaRef.current) return;
      setStatus((s) => (s === "reconnecting" ? s : "connecting"));
      try {
        const res = await fetch(`/api/live/${liveId}/broadcast`, { method: "POST" });
        if (!res.ok) throw new Error(`broadcast ${res.status}`);
        const data = (await res.json()) as { enabled: boolean; whipUrl?: string };
        if (stopped) return;
        if (!data.enabled || !data.whipUrl) return setStatus("unavailable");
        const s = await publishWhip(data.whipUrl, mediaRef.current);
        if (stopped) return s.close();
        sessionRef.current = s;
        // Tracks may have changed while we were connecting.
        replaceTracks(s.pc, mediaRef.current);
        let dropTimer: ReturnType<typeof setTimeout> | undefined;
        s.pc.onconnectionstatechange = () => {
          const st = s.pc.connectionState;
          clearTimeout(dropTimer);
          if (st === "connected") {
            attempt = 0;
            setStatus("live");
          } else if (st === "failed") retry();
          else if (st === "disconnected") dropTimer = setTimeout(retry, 4000); // often recovers by itself
        };
      } catch (err) {
        console.warn("[live] broadcast failed", err);
        retry();
      }
    }

    connect();
    return () => {
      stopped = true;
      clearTimeout(timer);
      sessionRef.current?.close();
      sessionRef.current = null;
    };
  }, [liveId, enabled, hasMedia]);

  return status;
}

export type PlaybackStatus = "connecting" | "playing" | "waiting";

/**
 * Viewer side: plays the host's camera with sub-second delay. Keeps retrying
 * quietly while the host hasn't started sending video yet or the connection
 * drops.
 */
export function useLivePlayback(whepUrl: string | null | undefined) {
  const videoRef = useRef<HTMLVideoElement>(null);
  const [status, setStatus] = useState<PlaybackStatus>("connecting");

  useEffect(() => {
    if (!whepUrl) return;
    let stopped = false;
    let session: RtcSession | null = null;
    let timer: ReturnType<typeof setTimeout> | undefined;

    const retry = () => {
      if (stopped) return;
      session?.close();
      session = null;
      setStatus("waiting");
      timer = setTimeout(connect, 3000);
    };

    async function connect() {
      if (stopped) return;
      try {
        const s = await playWhep(whepUrl!, (stream) => {
          const el = videoRef.current;
          if (el && el.srcObject !== stream) {
            el.srcObject = stream;
            el.play().catch(() => {});
          }
        });
        if (stopped) return s.close();
        session = s;
        let dropTimer: ReturnType<typeof setTimeout> | undefined;
        s.pc.onconnectionstatechange = () => {
          const st = s.pc.connectionState;
          clearTimeout(dropTimer);
          if (st === "connected") setStatus("playing");
          else if (st === "failed") retry();
          else if (st === "disconnected") dropTimer = setTimeout(retry, 4000);
        };
      } catch {
        retry(); // host not broadcasting yet, or a network blip
      }
    }

    connect();
    return () => {
      stopped = true;
      clearTimeout(timer);
      session?.close();
    };
  }, [whepUrl]);

  return { videoRef, status };
}
