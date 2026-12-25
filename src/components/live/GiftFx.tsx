"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import { Coins } from "lucide-react";
import { GIFT_TIERS, type GiftTier } from "@/lib/gift-tiers";
import { GIFT_VIDEO_LIMIT_MS, isGiftVideo } from "@/lib/gift-video";
import { GiftVideo } from "./GiftVideo";

// TikTok-style gift effects for a LIVE room.
//  - Small and medium gifts slide in from the left with the sender's photo,
//    and stack into a combo (x2, x3 ...) when the same person repeats them.
//  - Medium gifts also play their animation over the video.
//  - Large and legendary gifts take the whole screen, one at a time, with
//    sound and a card saying who sent them.
// The banner and the card both show the coins the gift is worth.
// A gift with a Lottie file plays it, and a large or legendary gift can have a
// transparent video instead (GiftVideo.tsx). Without a file, a built-in effect
// for its tier plays, so every gift looks alive before real artwork is uploaded.

export interface GiftFxEvent {
  id: string;
  userId: string;
  username: string;
  avatarUrl: string | null;
  giftId?: string;
  giftName?: string;
  giftEmoji?: string;
  giftTier?: number;
  giftAnimationUrl?: string;
  giftSoundUrl?: string;
  giftIconUrl?: string;
  quantity?: number;
  giftCoins?: number;
}

interface Lane {
  key: string;
  event: GiftFxEvent;
  count: number;
  coins: number;
  bump: number;
  expiresAt: number;
}

const LANES = 2;
const LANE_MS = 3000;

function tierOf(e: GiftFxEvent): GiftTier {
  const t = e.giftTier ?? 1;
  return (t >= 1 && t <= 4 ? t : 1) as GiftTier;
}

function durationOf(tier: GiftTier) {
  return GIFT_TIERS.find((t) => t.tier === tier)!.durationMs;
}

function reducedMotion() {
  return typeof window !== "undefined" && window.matchMedia?.("(prefers-reduced-motion: reduce)").matches;
}

/** `onVideoFail` hears when a gift's video can't play and the built-in effect takes over. */
export function useGiftFx(onVideoFail?: () => void) {
  const [lanes, setLanes] = useState<Lane[]>([]);
  const [overlay, setOverlay] = useState<GiftFxEvent | null>(null);
  const [medium, setMedium] = useState<GiftFxEvent | null>(null);
  const queue = useRef<GiftFxEvent[]>([]);
  const busy = useRef(false);

  // Full-screen gifts play one after another.
  const advance = useCallback(() => {
    const next = queue.current.shift() ?? null;
    busy.current = Boolean(next);
    setOverlay(next);
  }, []);

  useEffect(() => {
    if (!overlay) return;
    // A gift video ends the effect itself; the limit is only a safety net.
    const t = setTimeout(advance, isGiftVideo(overlay.giftAnimationUrl) ? GIFT_VIDEO_LIMIT_MS : durationOf(tierOf(overlay)) + 250);
    return () => clearTimeout(t);
  }, [overlay, advance]);

  const push = useCallback(
    (e: GiftFxEvent) => {
      const tier = tierOf(e);
      const qty = Math.max(1, e.quantity ?? 1);
      const key = `${e.userId}:${e.giftId ?? e.giftName}`;
      const now = Date.now();

      // Every gift gets a side banner; repeats from one person stack up.
      setLanes((prev) => {
        const live = prev.filter((l) => l.expiresAt > now);
        const same = live.find((l) => l.key === key);
        if (same) return live.map((l) => (l === same ? { ...l, count: l.count + qty, coins: l.coins + (e.giftCoins ?? 0), bump: l.bump + 1, expiresAt: now + LANE_MS } : l));
        const lane: Lane = { key, event: e, count: qty, coins: e.giftCoins ?? 0, bump: 0, expiresAt: now + LANE_MS };
        return [...live, lane].slice(-LANES);
      });

      if (reducedMotion()) return;
      if (tier === 2) setMedium(e);
      if (tier >= 3) {
        if (busy.current) queue.current.push(e);
        else {
          busy.current = true;
          setOverlay(e);
        }
      }
    },
    [],
  );

  // Drop expired banners.
  useEffect(() => {
    if (!lanes.length) return;
    const soonest = Math.min(...lanes.map((l) => l.expiresAt)) - Date.now();
    const t = setTimeout(() => setLanes((prev) => prev.filter((l) => l.expiresAt > Date.now())), Math.max(50, soonest));
    return () => clearTimeout(t);
  }, [lanes]);

  useEffect(() => {
    if (!medium) return;
    const t = setTimeout(() => setMedium((m) => (m === medium ? null : m)), durationOf(2));
    return () => clearTimeout(t);
  }, [medium]);

  const node = (
    <>
      <div className="absolute left-2 top-[38%] z-40 flex flex-col gap-2 pointer-events-none" aria-live="polite">
        {lanes.map((l) => (
          <GiftLane key={l.key} lane={l} />
        ))}
      </div>
      {medium && <MediumEffect key={medium.id} event={medium} />}
      {overlay && <FullScreenEffect key={overlay.id} event={overlay} onDone={advance} onVideoFail={onVideoFail} />}
    </>
  );

  return { push, node };
}

/** A gold coin and an exact number of coins. */
export function CoinAmount({ coins, className = "" }: { coins: number; className?: string }) {
  return (
    <span className={`inline-flex items-center gap-1 font-bold text-amber-300 ${className}`}>
      <Coins size="1em" aria-label="coins" /> {coins.toLocaleString("en-US")}
    </span>
  );
}

function GiftIcon({ event, size }: { event: GiftFxEvent; size: number }) {
  if (event.giftIconUrl) {
    // eslint-disable-next-line @next/next/no-img-element
    return <img src={event.giftIconUrl} alt="" width={size} height={size} className="object-contain" />;
  }
  return <span style={{ fontSize: size * 0.8, lineHeight: 1 }}>{event.giftEmoji ?? "🎁"}</span>;
}

function GiftLane({ lane }: { lane: Lane }) {
  const e = lane.event;
  const tier = tierOf(e);
  return (
    <div
      data-testid="gift-lane"
      className="flex items-center gap-2 rounded-full pl-1 pr-3 py-1 animate-[gift-slide-in_0.35s_ease-out]"
      style={{ background: tier >= 2 ? "linear-gradient(90deg, rgba(236,72,153,0.85), rgba(124,58,237,0.6))" : "rgba(0,0,0,0.55)" }}
    >
      {e.avatarUrl ? (
        // eslint-disable-next-line @next/next/no-img-element
        <img src={e.avatarUrl} alt="" className="w-8 h-8 rounded-full object-cover" />
      ) : (
        <span className="w-8 h-8 rounded-full bg-white/20 flex items-center justify-center text-xs font-bold text-white">{e.username.slice(0, 1).toUpperCase()}</span>
      )}
      <span className="flex flex-col leading-tight min-w-0 max-w-[120px]">
        <span className="text-white text-xs font-semibold truncate">{e.username}</span>
        <span className="text-white/80 text-[11px] truncate">sent {e.giftName ?? "a gift"}</span>
        {lane.coins > 0 && <CoinAmount coins={lane.coins} className="text-xs" />}
      </span>
      <span className="ml-1">
        <GiftIcon event={e} size={34} />
      </span>
      <span
        key={lane.bump}
        data-testid="gift-combo"
        className="ml-1 text-xl font-black italic text-amber-300 drop-shadow animate-[gift-combo-bump_0.3s_ease-out]"
      >
        x{lane.count}
      </span>
    </div>
  );
}

/** Plays a Lottie file once; calls onFail if it can't load, so the built-in effect shows instead. */
function LottiePlayer({ url, onFail, className }: { url: string; onFail: () => void; className?: string }) {
  const box = useRef<HTMLDivElement>(null);
  useEffect(() => {
    let anim: { destroy: () => void } | null = null;
    let cancelled = false;
    (async () => {
      try {
        const [{ default: lottie }, data] = await Promise.all([
          import("lottie-web/build/player/lottie_light"),
          fetch(url).then((r) => {
            if (!r.ok) throw new Error(String(r.status));
            return r.json();
          }),
        ]);
        if (cancelled || !box.current) return;
        anim = lottie.loadAnimation({ container: box.current, renderer: "svg", loop: false, autoplay: true, animationData: data });
      } catch {
        if (!cancelled) onFail();
      }
    })();
    return () => {
      cancelled = true;
      anim?.destroy();
    };
  }, [url, onFail]);
  return <div ref={box} className={className} />;
}

function useSound(url: string | undefined) {
  useEffect(() => {
    if (!url) return;
    const audio = new Audio(url);
    audio.volume = 0.8;
    audio.play().catch(() => {}); // browsers may block sound until the viewer taps the page
    return () => audio.pause();
  }, [url]);
}

function Particles({ emoji, count, spread }: { emoji: string; count: number; spread: number }) {
  const [parts] = useState(() =>
    Array.from({ length: count }, (_, i) => {
      const angle = (i / count) * Math.PI * 2 + Math.random() * 0.5;
      const dist = spread * (0.5 + Math.random() * 0.5);
      return { dx: Math.cos(angle) * dist, dy: Math.sin(angle) * dist, delay: Math.random() * 0.6, size: 18 + Math.random() * 22 };
    }),
  );
  return (
    <>
      {parts.map((p, i) => (
        <span
          key={i}
          className="absolute left-1/2 top-1/2"
          style={{
            fontSize: p.size,
            ["--dx" as string]: `${p.dx}px`,
            ["--dy" as string]: `${p.dy}px`,
            animation: `gift-particle 1.4s ease-out ${p.delay + 0.5}s both`,
          }}
        >
          {emoji}
        </span>
      ))}
    </>
  );
}

function MediumEffect({ event }: { event: GiftFxEvent }) {
  const [failed, setFailed] = useState(false);
  const fail = useCallback(() => setFailed(true), []);
  return (
    <div data-testid="gift-medium" className="absolute inset-x-0 top-[22%] h-[40%] z-20 flex items-center justify-center pointer-events-none">
      {event.giftAnimationUrl && !failed ? (
        <LottiePlayer url={event.giftAnimationUrl} onFail={fail} className="w-[60%] max-w-[320px] aspect-square" />
      ) : (
        <div className="relative" style={{ animation: `gift-pop ${durationOf(2)}ms ease-out both` }}>
          <GiftIcon event={event} size={120} />
          <Particles emoji="✨" count={8} spread={110} />
        </div>
      )}
    </div>
  );
}

function FullScreenEffect({ event, onDone, onVideoFail }: { event: GiftFxEvent; onDone: () => void; onVideoFail?: () => void }) {
  const tier = tierOf(event);
  const ms = durationOf(tier);
  const [failed, setFailed] = useState(false);
  const fail = useCallback(() => setFailed(true), []);
  const [started, setStarted] = useState(false);
  const start = useCallback(() => setStarted(true), []);
  const isVideo = isGiftVideo(event.giftAnimationUrl);
  const video = isVideo && !failed;
  useSound(video && !started ? undefined : event.giftSoundUrl);
  const legendary = tier === 4;

  // A video that can't play gives way to the built-in effect for its usual time.
  useEffect(() => {
    if (!isVideo || !failed) return;
    onVideoFail?.();
    const t = setTimeout(onDone, ms + 250);
    return () => clearTimeout(t);
  }, [isVideo, failed, ms, onDone, onVideoFail]);

  return (
    <div data-testid="gift-fullscreen" data-tier={tier} className="absolute inset-0 z-30 pointer-events-none overflow-hidden">
      {/* A video brings its own light. */}
      {!video && <div
        className="absolute inset-0"
        style={{
          background: legendary
            ? "radial-gradient(circle at 50% 45%, rgba(251,191,36,0.55), rgba(236,72,153,0.25) 45%, transparent 70%)"
            : "radial-gradient(circle at 50% 45%, rgba(236,72,153,0.4), transparent 65%)",
          animation: `gift-glow ${ms}ms ease-in-out both`,
        }}
      />}
      {video ? (
        <GiftVideo url={event.giftAnimationUrl!} onStart={start} onDone={onDone} onFail={fail} />
      ) : event.giftAnimationUrl && !failed ? (
        <LottiePlayer url={event.giftAnimationUrl} onFail={fail} className="absolute inset-0" />
      ) : (
        <div className="absolute inset-0 flex items-center justify-center">
          <div className="relative" style={{ animation: `gift-fly-in ${ms}ms cubic-bezier(0.2, 0.8, 0.2, 1) both` }}>
            <GiftIcon event={event} size={legendary ? 260 : 200} />
          </div>
          <Particles emoji={legendary ? "🌟" : "✨"} count={legendary ? 22 : 12} spread={legendary ? 260 : 180} />
          {legendary && <Particles emoji={event.giftEmoji ?? "🎁"} count={8} spread={220} />}
        </div>
      )}
      {(!video || started) && (
        <div className="absolute top-[20%] inset-x-0 flex justify-center" style={{ animation: `gift-card-in ${ms}ms ease-out both` }}>
          <div className="flex items-center gap-3 rounded-2xl px-4 py-2 bg-gradient-to-r from-amber-400/90 via-pink-500/90 to-violet-600/90 shadow-lg">
            {event.avatarUrl ? (
              // eslint-disable-next-line @next/next/no-img-element
              <img src={event.avatarUrl} alt="" className="w-10 h-10 rounded-full object-cover border-2 border-white" />
            ) : (
              <span className="w-10 h-10 rounded-full bg-white/30 flex items-center justify-center font-bold text-white">{event.username.slice(0, 1).toUpperCase()}</span>
            )}
            <span className="flex flex-col items-start gap-1 text-white text-sm font-bold drop-shadow">
              <span>
                {event.username} sent {event.giftName ?? "a gift"}
                {(event.quantity ?? 1) > 1 ? ` x${event.quantity}` : ""}
              </span>
              {(event.giftCoins ?? 0) > 0 && <CoinAmount coins={event.giftCoins!} className="rounded-full bg-black/50 px-2 py-0.5" />}
            </span>
          </div>
        </div>
      )}
    </div>
  );
}
