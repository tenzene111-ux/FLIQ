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

/**
 * Watches a LIVE that a host started from the phone app (Agora). The Agora
 * web SDK is only downloaded when such a LIVE is opened. Plays the host's
 * camera and microphone into the same <video> element as useLivePlayback.
 */
export function useAgoraPlayback(streamId: string | null | undefined) {
  const videoRef = useRef<HTMLVideoElement>(null);
  const [status, setStatus] = useState<PlaybackStatus>("connecting");

  useEffect(() => {
    if (!streamId) return;
    let stopped = false;
    let leave: (() => Promise<void>) | null = null;

    (async () => {
      try {
        const res = await fetch(`/api/live/${streamId}/rtc`, { cache: "no-store" });
        if (!res.ok) throw new Error("no pass");
        const pass: { appId: string; channel: string; uid: number; token: string; hostUid: number } = await res.json();
        const { default: AgoraRTC } = await import("agora-rtc-sdk-ng");
        AgoraRTC.setLogLevel(3);
        const client = AgoraRTC.createClient({ mode: "live", codec: "vp8" });
        await client.setClientRole("audience", { level: 1 });
        leave = () => client.leave();

        // The host's camera, plus the voices of everyone on stage (co-hosts,
        // audio-room seats).
        let video: MediaStreamTrack | undefined;
        const voices = new Map<string | number, MediaStreamTrack>();
        const attach = () => {
          const el = videoRef.current;
          if (!el) return;
          el.srcObject = new MediaStream([...(video ? [video] : []), ...voices.values()]);
          el.play().catch(() => {});
          setStatus(video || voices.size > 0 ? "playing" : "waiting");
        };

        client.on("user-published", async (user, mediaType) => {
          if (mediaType === "video" && user.uid !== pass.hostUid) return; // co-host video tiles: phone app only for now
          await client.subscribe(user, mediaType);
          if (mediaType === "video" && user.videoTrack) video = user.videoTrack.getMediaStreamTrack();
          if (mediaType === "audio" && user.audioTrack) voices.set(user.uid, user.audioTrack.getMediaStreamTrack());
          attach();
        });
        client.on("user-unpublished", (user, mediaType) => {
          if (mediaType === "video" && user.uid === pass.hostUid) video = undefined;
          if (mediaType === "audio") voices.delete(user.uid);
          attach();
        });
        client.on("token-privilege-will-expire", async () => {
          const r = await fetch(`/api/live/${streamId}/rtc`, { cache: "no-store" });
          if (r.ok) await client.renewToken((await r.json()).token);
        });

        await client.join(pass.appId, pass.channel, pass.token, pass.uid);
        if (stopped) return client.leave();
        setStatus("waiting");
      } catch {
        if (!stopped) setStatus("waiting");
      }
    })();

    return () => {
      stopped = true;
      leave?.().catch(() => {});
    };
  }, [streamId]);

  return { videoRef, status };
}
