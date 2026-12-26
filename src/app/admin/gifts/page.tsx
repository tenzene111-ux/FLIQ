"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import { Play, Plus, Upload } from "lucide-react";
import { ErrorState } from "@/components/ui/ErrorState";
import { ListRowSkeleton } from "@/components/ui/Skeleton";
import { toast } from "@/store/toast";
import { cn, formatCount } from "@/lib/utils";
import { GIFT_TIERS } from "@/lib/gift-tiers";
import type { ConvertedGift, GiftLook } from "@/lib/gift-convert";
import { GIFT_PART_BYTES } from "@/lib/gift-video";
import { useGiftFx } from "@/components/live/GiftFx";

interface AdminGift {
  id: string;
  name: string;
  emoji: string;
  coinCost: number;
  tier: number | null;
  effectiveTier: number;
  animationUrl: string | null;
  soundUrl: string | null;
  iconUrl: string | null;
  active: boolean;
  timesSent: number;
}

type FileKind = "animation" | "sound" | "icon";
const FIELD: Record<FileKind, "animationUrl" | "soundUrl" | "iconUrl"> = { animation: "animationUrl", sound: "soundUrl", icon: "iconUrl" };
const ACCEPT: Record<FileKind, string> = { animation: ".json,.mp4,.mov,.webm,application/json,video/*", sound: ".m4a,.mp3,audio/mp4,audio/mpeg", icon: "image/png,image/webp,image/gif" };

const LOOKS: { look: GiftLook; label: string }[] = [
  { look: "gift", label: "Whole gift" },
  { look: "video", label: "Whole video (hides the LIVE)" },
  { look: "through", label: "See-through" },
];

type ReadyVideo = ConvertedGift & { id: string; url: string; sending: boolean };

/** Sends one file for a gift; big videos go in parts (see upload/parts/route.ts). */
async function sendGiftFile(kind: FileKind, file: File): Promise<Response> {
  if (kind === "animation" && file.size > GIFT_PART_BYTES) {
    const id = crypto.randomUUID();
    const parts = Math.ceil(file.size / GIFT_PART_BYTES);
    const sent = await Promise.all(
      Array.from({ length: parts }, (_, i) =>
        fetch(`/api/admin/gifts/upload/parts?id=${id}&part=${i}`, {
          method: "PUT",
          headers: { "Content-Type": "application/octet-stream" },
          body: file.slice(i * GIFT_PART_BYTES, (i + 1) * GIFT_PART_BYTES),
        }),
      ),
    );
    const refused = sent.find((r) => !r.ok);
    if (!refused) {
      return fetch("/api/admin/gifts/upload/parts", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ id, parts }),
      });
    }
    if (refused.status !== 501) return refused;
    // This server doesn't store files in R2, so it takes them whole.
  }
  const form = new FormData();
  form.append("kind", kind);
  form.append("file", file);
  return fetch("/api/admin/gifts/upload", { method: "POST", body: form });
}

export default function AdminGiftsPage() {
  const [gifts, setGifts] = useState<AdminGift[] | null>(null);
  const [error, setError] = useState(false);
  const [converting, setConverting] = useState<{ id: string; done: number } | null>(null);
  /** A converted video waiting for a yes or no. Nothing is uploaded until then. */
  const [ready, setReady] = useState<ReadyVideo | null>(null);
  const videoFailed = useCallback(
    () => toast("error", "This page couldn't read the gift's video, so the built-in effect plays. If it keeps happening, check the storage's CORS policy (docs/direct-uploads.md)."),
    [],
  );
  const fx = useGiftFx(videoFailed);
  /** Black shows a video as it was made; the sample LIVE shows what is see-through. */
  const [overLive, setOverLive] = useState(false);
  const combo = useRef(0);

  const load = useCallback(() => {
    setError(false);
    fetch("/api/admin/gifts")
      .then((r) => {
        if (!r.ok) throw new Error();
        return r.json();
      })
      .then((d) => setGifts(d.gifts))
      .catch(() => setError(true));
  }, []);

  useEffect(() => {
    load();
  }, [load]);

  async function save(g: AdminGift, patch: Partial<AdminGift>) {
    const res = await fetch(`/api/admin/gifts/${g.id}`, {
      method: "PATCH",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(patch),
    });
    const d = await res.json().catch(() => ({}));
    if (!res.ok) {
      toast("error", d.error || "Couldn't save the gift");
      return false;
    }
    setGifts((prev) => prev?.map((x) => (x.id === g.id ? { ...x, ...d.gift } : x)) ?? null);
    toast("success", "Saved");
    return true;
  }

  async function choose(g: AdminGift, kind: FileKind, original: File) {
    if (kind === "animation" && !original.name.toLowerCase().endsWith(".json")) {
      if (converting) return toast("error", "Wait for the other video to finish converting");
      if (ready) return toast("error", "Use or cancel the video you just converted first");
      setConverting({ id: g.id, done: 0 });
      const { convertGiftVideo, GiftConvertError } = await import("@/lib/gift-convert");
      try {
        const made = await convertGiftVideo(original, (done) => setConverting({ id: g.id, done }));
        const url = URL.createObjectURL(made.file);
        setReady({ id: g.id, url, sending: false, ...made });
        setOverLive(true);
        preview(g, url);
        return;
      } catch (e) {
        console.error(e);
        return toast("error", e instanceof GiftConvertError ? e.message : "Couldn't convert that video. Try Chrome on a computer.");
      } finally {
        setConverting(null);
      }
    }
    await upload(g, kind, original);
  }

  /** Makes the waiting video again with another look. */
  async function remakeReady(g: AdminGift, look: GiftLook) {
    if (!ready?.remake || ready.sending || converting) return;
    setConverting({ id: g.id, done: 0 });
    try {
      const made = await ready.remake(look, (done) => setConverting({ id: g.id, done }));
      URL.revokeObjectURL(ready.url);
      const url = URL.createObjectURL(made.file);
      setReady({ id: g.id, url, sending: false, ...made });
      setOverLive(true);
      preview(g, url);
    } catch (e) {
      console.error(e);
      toast("error", "Couldn't make that version. The one you have is still here.");
    } finally {
      setConverting(null);
    }
  }

  function dropReady() {
    if (ready) URL.revokeObjectURL(ready.url);
    setReady(null);
  }

  async function acceptReady(g: AdminGift) {
    if (!ready || ready.sending) return;
    setReady({ ...ready, sending: true });
    // Keep the converted video if sending it fails, so it needn't be made again.
    if (await upload(g, "animation", ready.file).catch(() => toast("error", "Upload failed"))) dropReady();
    else setReady({ ...ready, sending: false });
  }

  /** Sends a file to the storage and puts it on the gift. True when that worked. */
  async function upload(g: AdminGift, kind: FileKind, file: File) {
    const res = await sendGiftFile(kind, file);
    const d = await res.json().catch(() => ({}));
    if (!res.ok) {
      toast("error", d.error || "Upload failed");
      return false;
    }
    return save(g, { [FIELD[kind]]: d.url });
  }

  async function add() {
    const res = await fetch("/api/admin/gifts", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ name: "New gift", emoji: "🎁", coinCost: 99, active: false }),
    });
    const d = await res.json().catch(() => ({}));
    if (!res.ok) return toast("error", d.error || "Couldn't add a gift");
    setGifts((prev) => [...(prev ?? []), d.gift]);
    toast("success", "Gift added (switched off until you turn it on)");
  }

  /** Plays the gift; `video` is a converted one that isn't uploaded yet. */
  function preview(g: AdminGift, video?: string) {
    combo.current += 1;
    fx.push({
      id: `preview-${combo.current}`,
      userId: "preview",
      username: "you",
      avatarUrl: null,
      giftId: g.id,
      giftName: g.name,
      giftEmoji: g.emoji,
      giftTier: video ? Math.max(3, g.effectiveTier) : g.effectiveTier,
      giftAnimationUrl: video ?? g.animationUrl ?? undefined,
      giftSoundUrl: g.soundUrl ?? undefined,
      giftIconUrl: g.iconUrl ?? undefined,
      quantity: 1,
    });
  }

  return (
    <div className="p-4 md:p-8 max-w-6xl">
      <div className="flex items-start justify-between gap-4 mb-2">
        <div>
          <h1 className="text-white text-xl font-bold">Gifts</h1>
          <p className="text-muted text-sm mt-1 max-w-2xl">
            Set each gift&apos;s price, tier and animation. Small and medium gifts slide in at the side and stack into combos;
            large and legendary gifts fill the screen. Upload a Lottie .json for the animation, or a video that plays full screen (whatever the tier), a .m4a sound, and a
            PNG icon. FLIQ makes the black parts of a video see-through, keeps full-screen scenes solid, and shows you the result before it is used. Gifts without files play a built-in effect for their tier.
          </p>
        </div>
        <button onClick={add} className="shrink-0 flex items-center gap-1.5 rounded-xl bg-fliq-magenta px-3 py-2 text-sm font-semibold text-white">
          <Plus size={16} /> Add gift
        </button>
      </div>
      <p className="text-muted text-xs mb-6">
        Tiers by price: {GIFT_TIERS.map((t) => `${t.name} ${formatCount(t.minCoins)}+`).join(" · ")} coins.
      </p>

      <div className="flex flex-col lg:flex-row gap-6 items-start">
        <div className="flex-1 min-w-0 w-full">
          {error ? (
            <ErrorState onRetry={load} />
          ) : !gifts ? (
            <ListRowSkeleton />
          ) : (
            <div className="flex flex-col gap-3">
              {gifts.map((g) => (
                <GiftRow key={g.id} gift={g} converting={converting?.id === g.id ? converting.done : null} onSave={(p) => save(g, p)} onUpload={(k, f) => choose(g, k, f)} onPreview={() => preview(g)}
                  ready={ready?.id === g.id ? { ...ready, onPlay: () => preview(g, ready.url), onUse: () => acceptReady(g), onCancel: dropReady, onLook: (look) => remakeReady(g, look) } : null} />
              ))}
            </div>
          )}
        </div>
        <div className="lg:sticky lg:top-6 shrink-0 mx-auto">
          <p className="text-muted text-xs mb-2 text-center">Preview (tap Play on a gift; tap again for combos)</p>
          <div role="group" aria-label="Preview background" className="mb-2 flex justify-center gap-1 text-xs">
            {[false, true].map((live) => (
              <button key={String(live)} aria-pressed={overLive === live} onClick={() => setOverLive(live)}
                className={cn("rounded-lg px-3 py-1.5", overLive === live ? "bg-white/15 text-white" : "text-muted hover:text-white")}>
                {live ? "Over a sample LIVE" : "On black"}
              </button>
            ))}
          </div>
          <div className="relative w-[270px] h-[480px] rounded-[28px] overflow-hidden border border-border bg-black">
            {overLive && <SampleLive />}
            {fx.node}
          </div>
        </div>
      </div>
    </div>
  );
}

/** A made-up host in a room, to show which parts of a gift are see-through. */
function SampleLive() {
  return (
    <div aria-hidden className="absolute inset-0 bg-gradient-to-b from-stone-300 to-stone-500">
      <div className="absolute left-4 top-16 h-32 w-20 rounded bg-sky-200" />
      <div className="absolute right-3 top-28 h-44 w-16 rounded-t-full bg-emerald-800/70" />
      <div className="absolute left-1/2 top-[300px] h-60 w-56 -translate-x-1/2 rounded-t-[90px] bg-indigo-400" />
      <div className="absolute left-1/2 top-[262px] h-14 w-12 -translate-x-1/2 bg-amber-700" />
      <div className="absolute left-1/2 top-[158px] h-32 w-28 -translate-x-1/2 rounded-full bg-amber-600" />
      <div className="absolute left-1/2 top-[146px] h-16 w-32 -translate-x-1/2 rounded-t-full bg-stone-800" />
      <span className="absolute left-3 top-3 rounded bg-black/40 px-2 py-0.5 text-[10px] text-white">Sample LIVE</span>
    </div>
  );
}

function GiftRow({
  gift,
  converting,
  ready,
  onSave,
  onUpload,
  onPreview,
}: {
  gift: AdminGift;
  /** How far its video is with converting (0 to 1), or null. */
  converting: number | null;
  ready: (ReadyVideo & { onPlay: () => void; onUse: () => void; onCancel: () => void; onLook: (look: GiftLook) => void }) | null;
  onSave: (patch: Partial<AdminGift>) => void;
  onUpload: (kind: FileKind, file: File) => void;
  onPreview: () => void;
}) {
  const [name, setName] = useState(gift.name);
  const [emoji, setEmoji] = useState(gift.emoji);
  const [price, setPrice] = useState(String(gift.coinCost));
  const dirty = name !== gift.name || emoji !== gift.emoji || price !== String(gift.coinCost);

  return (
    <div className={cn("rounded-2xl border border-border bg-surface-2 p-4", !gift.active && !ready && "opacity-60")}>
      <div className="flex flex-wrap items-center gap-3">
        <span className="w-12 h-12 rounded-xl bg-white/5 flex items-center justify-center text-2xl">
          {gift.iconUrl ? (
            // eslint-disable-next-line @next/next/no-img-element
            <img src={gift.iconUrl} alt="" className="w-10 h-10 object-contain" />
          ) : (
            gift.emoji
          )}
        </span>
        <input aria-label="Emoji" value={emoji} onChange={(e) => setEmoji(e.target.value)} className="w-14 rounded-lg bg-white/5 px-2 py-1.5 text-center text-white" />
        <input aria-label="Name" value={name} onChange={(e) => setName(e.target.value)} className="w-40 rounded-lg bg-white/5 px-2 py-1.5 text-white" />
        <label className="flex items-center gap-1 text-muted text-sm">
          <input aria-label="Price in coins" inputMode="numeric" value={price} onChange={(e) => setPrice(e.target.value.replace(/\D/g, ""))} className="w-24 rounded-lg bg-white/5 px-2 py-1.5 text-white" />
          coins
        </label>
        {dirty && (
          <button
            onClick={() => onSave({ name: name.trim(), emoji: emoji.trim(), coinCost: Number(price) })}
            className="rounded-lg bg-fliq-magenta px-3 py-1.5 text-sm font-semibold text-white"
          >
            Save
          </button>
        )}
        <select
          aria-label="Tier"
          value={gift.tier ?? ""}
          onChange={(e) => onSave({ tier: e.target.value ? Number(e.target.value) : null })}
          className="rounded-lg bg-white/5 px-2 py-1.5 text-sm text-white"
        >
          <option value="">Tier by price ({GIFT_TIERS[gift.effectiveTier - 1].name})</option>
          {GIFT_TIERS.map((t) => (
            <option key={t.tier} value={t.tier}>
              {t.tier} {t.name}
            </option>
          ))}
        </select>
        {gift.tier !== null && gift.effectiveTier !== gift.tier && <span className="text-muted text-xs">Plays as {GIFT_TIERS[gift.effectiveTier - 1].name}, because it has a video</span>}
        <button onClick={onPreview} className="flex items-center gap-1 rounded-lg border border-border px-3 py-1.5 text-sm text-white">
          <Play size={14} /> Play
        </button>
        <label className="ml-auto flex items-center gap-2 text-sm text-white">
          <input type="checkbox" checked={gift.active} onChange={(e) => onSave({ active: e.target.checked })} />
          In gift menu
        </label>
      </div>
      <div className="mt-3 flex flex-wrap gap-2 text-xs">
        {(["animation", "sound", "icon"] as FileKind[]).map((kind) => (
          <FileSlot key={kind} kind={kind} url={gift[FIELD[kind]]} onUpload={(f) => onUpload(kind, f)} onClear={() => onSave({ [FIELD[kind]]: null })} />
        ))}
        {converting !== null && (
          <span role="status" className="self-center text-white">
            {ready ? "Making the other version" : "Making the background see-through"}… {Math.round(converting * 100)}% (keep this page open)
          </span>
        )}
        <span className="text-muted self-center ml-auto">Sent {formatCount(gift.timesSent)} times</span>
      </div>
      {ready && (
        <div role="group" aria-label="Converted video" className="mt-3 rounded-xl border border-border bg-white/5 p-3 text-sm text-white">
          <p className="font-semibold">Your video is ready. Use it for this gift?</p>
          {ready.covered >= 0.5 && (
            <p className="mt-1 text-muted">
              {ready.covered > ready.seconds - 1.5
                ? `It fills the whole screen from start to end, so viewers can't see the LIVE for ${Math.round(ready.seconds)} seconds. ${ready.look === "video" ? "To let the LIVE show, pick another look." : "To let the LIVE show, end the scene on a pure black background."}`
                : `It fills the whole screen for about ${Math.max(1, Math.round(ready.covered))} of its ${Math.round(ready.seconds)} seconds. The LIVE shows behind it for the rest.`}
            </p>
          )}
          {ready.remake && (
            <div role="group" aria-label="Look" className="mt-2 flex flex-wrap items-center gap-1 text-xs">
              <span className="mr-1 text-muted">Look:</span>
              {LOOKS.map(({ look, label }) => (
                <button key={look} aria-pressed={ready.look === look} disabled={ready.sending || converting !== null}
                  onClick={() => ready.look !== look && ready.onLook(look)}
                  className={cn("rounded-lg px-3 py-1.5 disabled:opacity-60", ready.look === look ? "bg-white/15 text-white" : "text-muted hover:text-white")}>
                  {label}
                </button>
              ))}
            </div>
          )}
          <div className="mt-2 flex flex-wrap gap-2">
            <button onClick={ready.onUse} disabled={ready.sending || converting !== null} className="rounded-lg bg-fliq-magenta px-3 py-1.5 font-semibold text-white disabled:opacity-60">
              {ready.sending ? "Uploading…" : "Use this gift"}
            </button>
            <button onClick={ready.onPlay} className="flex items-center gap-1 rounded-lg border border-border px-3 py-1.5">
              <Play size={14} /> Play again
            </button>
            <button onClick={ready.onCancel} disabled={ready.sending || converting !== null} className="rounded-lg px-3 py-1.5 text-muted hover:text-white">
              Cancel
            </button>
          </div>
        </div>
      )}
    </div>
  );
}

function FileSlot({ kind, url, onUpload, onClear }: { kind: FileKind; url: string | null; onUpload: (f: File) => void; onClear: () => void }) {
  const input = useRef<HTMLInputElement>(null);
  const label = kind === "animation" ? "Animation (.json or video)" : kind === "sound" ? "Sound (.m4a)" : "Icon (.png)";
  return (
    <span className="flex items-center gap-1.5 rounded-lg bg-white/5 px-2 py-1.5">
      <span className={url ? "text-emerald-400" : "text-muted"}>{url ? "✓" : "–"}</span>
      <span className="text-white">{label}</span>
      <button onClick={() => input.current?.click()} className="flex items-center gap-1 text-fliq-magenta font-semibold">
        <Upload size={12} /> {url ? "Replace" : "Upload"}
      </button>
      {url && (
        <button onClick={onClear} className="text-muted hover:text-white">
          Remove
        </button>
      )}
      <input
        ref={input}
        type="file"
        accept={ACCEPT[kind]}
        className="hidden"
        onChange={(e) => {
          const f = e.target.files?.[0];
          if (f) onUpload(f);
          e.target.value = "";
        }}
      />
    </span>
  );
}
