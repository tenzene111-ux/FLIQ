"use client";

import { useEffect, type RefObject } from "react";
import type Hls from "hls.js";

const HLS_MIME = "application/vnd.apple.mpegurl";

/**
 * Plays a video from its adaptive stream (HLS) when it has one, falling
 * back to the original file otherwise. Safari/iOS play HLS natively; other
 * browsers load hls.js on demand (so it costs nothing for videos without a
 * stream). Picks a quality that fits the screen and the connection, and
 * drops back to the original file if the stream fails.
 *
 * `enabled` gates network use: off-screen cards don't fetch anything until
 * they're active or about to be.
 */
export function useAdaptiveSource(
  ref: RefObject<HTMLVideoElement | null>,
  { hlsUrl, fallbackUrl, enabled, active }: { hlsUrl?: string | null; fallbackUrl?: string | null; enabled: boolean; active: boolean }
) {
  useEffect(() => {
    const el = ref.current;
    if (!el || !enabled) return;

    const playOriginal = () => {
      if (!fallbackUrl || el.getAttribute("src") === fallbackUrl) return;
      // Tells the card's error handler this error was the stream failing
      // over, not the video being unplayable.
      if (hlsUrl) el.dataset.failingOver = "1";
      el.src = fallbackUrl;
      if (hlsUrl && active) el.play().catch(() => {});
    };

    if (!hlsUrl) {
      playOriginal();
      return;
    }

    if (el.canPlayType(HLS_MIME)) {
      if (el.getAttribute("src") !== hlsUrl) el.src = hlsUrl;
      const onError = () => playOriginal();
      el.addEventListener("error", onError, { once: true });
      return () => el.removeEventListener("error", onError);
    }

    let hls: Hls | null = null;
    let cancelled = false;
    import("hls.js").then(({ default: HlsCtor }) => {
      if (cancelled) return;
      if (!HlsCtor.isSupported()) return playOriginal();
      hls = new HlsCtor({
        capLevelToPlayerSize: true, // no 1080p into a phone-sized box
        maxBufferLength: 10, // short-form: don't pre-download the whole clip
        startLevel: -1, // pick the first quality from measured bandwidth
      });
      hls.on(HlsCtor.Events.ERROR, (_e, data) => {
        if (!data.fatal) return;
        hls?.destroy();
        hls = null;
        playOriginal();
      });
      hls.loadSource(hlsUrl);
      hls.attachMedia(el);
    }, playOriginal);

    return () => {
      cancelled = true;
      hls?.destroy();
    };
      // `active` is read only at failover time; re-running on scroll would
    // reload the stream each time the card leaves and re-enters the screen.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [ref, hlsUrl, fallbackUrl, enabled]);
}
