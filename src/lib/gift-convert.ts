import { GIFT_VIDEO, GIFT_VIDEO_MAX_BYTES, isGiftVideoSize } from "@/lib/gift-video";

// Turns an ordinary video on a black background, such as one straight from an
// AI video tool, into a transparent gift video (format: gift-video.ts). Runs
// in the admin's browser, so there is no upload limit on the original and no
// server work.
//
//  1. Look at every frame: a small model (public/models/u2netp.onnx) finds the
//     main object, and brightness and colour find small ones flying around it.
//     Those stay solid; glow, smoke and sparkles become see-through light.
//     A scene that fills the whole frame for a while stays solid from edge to
//     edge, and melts away when the video goes to black.
//  2. Wide videos get a slow zoom that is as close as it can be without
//     anything solid leaving the part of the screen every phone shows.
//  3. Draw and encode the picture and its transparency side by side, and copy
//     the sound across.

const WIDTH = 864; // the gift's picture; its transparency is drawn at half size
const HEIGHT = 1536;
const SAFE_WIDTH = 696; // what a very tall phone still shows of the 864
const MAX_SECONDS = 15;
const MAX_BITRATE = 8_000_000; // Chrome uses about 80% of it; more would stall on slower phones
const MODEL_SIZE = 320; // as in gift-finder.worker.ts

export class GiftConvertError extends Error {}

const clamp01 = (v: number) => (v < 0 ? 0 : v > 1 ? 1 : v);
/** 0 below `from`, 1 above `to`, smooth in between. */
const ramp = (v: number, from: number, to: number) => {
  const t = clamp01((v - from) / (to - from));
  return t * t * (3 - 2 * t);
};

function canvas2d(width: number, height: number) {
  const canvas = document.createElement("canvas");
  canvas.width = width;
  canvas.height = height;
  const ctx = canvas.getContext("2d", { willReadFrequently: true });
  if (!ctx) throw new GiftConvertError("This browser can't convert videos");
  ctx.imageSmoothingQuality = "high";
  return { canvas, ctx };
}

/** Finds the main object in pictures, several at a time. */
function openFinder() {
  const count = Math.min(4, Math.max(1, (navigator.hardwareConcurrency || 2) - 1));
  const jobs = new Map<number, { done: (found: Uint8ClampedArray) => void; fail: (e: Error) => void }>();
  const failAll = (e: Error) => jobs.forEach((j) => j.fail(e));
  const workers = Array.from({ length: count }, () => {
    const worker = new Worker(new URL("./gift-finder.worker.ts", import.meta.url), { type: "module" });
    worker.onmessage = (e: MessageEvent<{ id: number; found?: Uint8ClampedArray; error?: string }>) => {
      const job = jobs.get(e.data.id);
      jobs.delete(e.data.id);
      if (e.data.found) job?.done(e.data.found);
      else job?.fail(new Error(e.data.error));
    };
    worker.onerror = (e) => failAll(new Error(e.message || "The converter couldn't start"));
    return worker;
  });
  let next = 0;
  return {
    count,
    find: (px: Uint8ClampedArray) =>
      new Promise<Uint8ClampedArray>((done, fail) => {
        const id = next++;
        jobs.set(id, { done, fail });
        workers[id % count].postMessage({ id, px });
      }),
    close: () => workers.forEach((w) => w.terminate()),
  };
}

/** The mean over a (2r+1) square around each pixel. */
function boxBlur(src: Float32Array, w: number, h: number, r: number) {
  const pass = (from: Float32Array, to: Float32Array, count: number, length: number, step: number, stride: number) => {
    for (let line = 0; line < count; line++) {
      const at = line * stride;
      let sum = 0;
      for (let k = -r; k <= r; k++) sum += from[at + Math.min(length - 1, Math.max(0, k)) * step];
      for (let k = 0; k < length; k++) {
        to[at + k * step] = sum / (2 * r + 1);
        sum += from[at + Math.min(length - 1, k + r + 1) * step] - from[at + Math.max(0, k - r) * step];
      }
    }
  };
  const mid = new Float32Array(src.length);
  const out = new Float32Array(src.length);
  pass(src, mid, h, w, 1, w);
  pass(mid, out, w, h, w, 1);
  return out;
}

/** Brightness of the darker parts of the frame's border: how lit up the background is. */
function borderLight(px: Uint8ClampedArray, w: number, h: number) {
  const seen: number[] = [];
  const look = (x: number, y: number) => {
    const i = (y * w + x) * 4;
    seen.push(Math.max(px[i], px[i + 1], px[i + 2]));
  };
  for (let x = 0; x < w; x += 3) {
    look(x, 2);
    look(x, h - 3);
  }
  for (let y = 0; y < h; y += 3) {
    look(2, y);
    look(w - 3, y);
  }
  // The darkest quarter, because the gift itself may touch the border.
  return seen.sort((a, b) => a - b)[seen.length >> 2];
}

/**
 * How much of a full-screen scene each frame is, 0 to 1, from the light along
 * its border. Short flashes (lightning, a burst) don't count: they shine
 * through. A scene fades over half a second into what comes after it.
 */
export function sceneParts(border: number[], fps: number): number[] {
  const parts = border.map(() => 0);
  const fade = Math.max(1, Math.round(fps * 0.5));
  for (let from = 0; from < border.length; from++) {
    if (border[from] <= 20) continue;
    let to = from;
    while (to + 1 < border.length && border[to + 1] > 20) to++;
    // Lit for a while, and clearly lit for much of it: a scene may have dark moments.
    const lit = border.slice(from, to + 1).filter((b) => b > 40).length;
    if (to - from + 1 >= fps * 0.7 && lit >= fps * 0.5) {
      for (let i = Math.max(0, from - fade); i <= Math.min(border.length - 1, to + fade); i++) {
        const away = Math.max(from - i, i - to, 0) / fade;
        parts[i] = Math.max(parts[i], 1 - ramp(away, 0, 1));
      }
    }
    from = to;
  }
  return parts;
}

/** How solid each pixel of a frame is, 0 to 255. `found` is the model's answer, also 0 to 255. */
export function solidParts(px: Uint8ClampedArray, w: number, h: number, found: ArrayLike<number>): Uint8ClampedArray {
  // When the whole frame lights up (a burst), nothing should be solid.
  const calm = 1 - ramp(borderLight(px, w, h), 24, 45);
  const n = w * h;
  const object = new Float32Array(n);
  for (let y = 0; y < h; y++) {
    const fy = Math.min(MODEL_SIZE - 1.001, Math.max(0, ((y + 0.5) * MODEL_SIZE) / h - 0.5));
    const y0 = fy | 0;
    for (let x = 0; x < w; x++) {
      const fx = Math.min(MODEL_SIZE - 1.001, Math.max(0, ((x + 0.5) * MODEL_SIZE) / w - 0.5));
      const x0 = fx | 0;
      const a = y0 * MODEL_SIZE + x0;
      const tx = fx - x0;
      const ty = fy - y0;
      object[y * w + x] =
        ((found[a] * (1 - tx) + found[a + 1] * tx) * (1 - ty) + (found[a + MODEL_SIZE] * (1 - tx) + found[a + MODEL_SIZE + 1] * tx) * ty) / 255;
    }
  }
  const inside = boxBlur(object, w, h, Math.round(Math.min(w, h) * 0.02));
  const solid = new Float32Array(n);
  for (let i = 0; i < n; i++) {
    const r = px[i * 4];
    const g = px[i * 4 + 1];
    const b = px[i * 4 + 2];
    const max = Math.max(r, g, b);
    const colour = max - Math.min(r, g, b);
    // The main object: what clearly isn't glow in it, and darker parts well inside it.
    const main = ramp(object[i], 0.45, 0.75) * Math.max(ramp(max, 30, 48), ramp(inside[i], 0.95, 0.995) * ramp(max, 20, 30));
    // Smaller things: strongly coloured, or bright. Not gold, the colour of
    // sparkles and fire, which should shine rather than be solid.
    const gold = r >= g && g > b ? ramp((g - b) / Math.max(1, r - b), 0.22, 0.38) * (1 - ramp((g - b) / Math.max(1, r - b), 0.9, 1)) : 0;
    const pale = 1 - ramp(colour / Math.max(1, max), 0.45, 0.65);
    const other = Math.max(ramp(colour, 45, 75) * ramp(max, 60, 85) * (1 - gold), ramp(max, 85, 125) * Math.max(pale, 1 - gold));
    solid[i] = Math.max(main, other) * calm;
  }
  // Shaded spots surrounded by solid ones belong to the same thing.
  const around = boxBlur(solid, w, h, Math.round(Math.min(w, h) * 0.025));
  for (let i = 0; i < n; i++) {
    const max = Math.max(px[i * 4], px[i * 4 + 1], px[i * 4 + 2]);
    solid[i] = Math.max(solid[i], ramp(around[i], 0.4, 0.6) * ramp(max, 34, 52) * calm);
  }
  // Pull the edge in a little, so no dark rim shows, and soften it.
  const soft = boxBlur(solid, w, h, 1);
  const out = new Uint8ClampedArray(n);
  for (let i = 0; i < n; i++) out[i] = Math.min(solid[i], ramp(soft[i], 0.35, 0.95)) * 255;
  return out;
}

/** How far solid things reach from the middle of the frame, as a share of half its width and height. */
export function reach(solid: Uint8ClampedArray, w: number, h: number): { x: number; y: number } | null {
  const cols = new Uint32Array(w);
  const rows = new Uint32Array(h);
  for (let i = 0; i < solid.length; i++) {
    if (solid[i] <= 128) continue;
    cols[i % w]++;
    rows[(i / w) | 0]++;
  }
  const far = (counts: Uint32Array, least: number) => {
    const mid = (counts.length - 1) / 2;
    let best = 0;
    // Stray sparkles don't count.
    counts.forEach((c, i) => {
      if (c >= least) best = Math.max(best, Math.abs(i - mid) / mid);
    });
    return best;
  };
  const least = Math.max(3, Math.round(Math.min(w, h) * 0.012));
  const x = far(cols, least);
  const y = far(rows, least);
  return x && y ? { x, y } : null;
}

/** The zoom for each frame of a wide video: close, slow, and never cutting off anything solid. */
export function planZoom(reaches: ({ x: number; y: number } | null)[], w: number, h: number, fps: number): number[] {
  const whole = SAFE_WIDTH / w; // the full width fits on every phone
  const wanted = reaches.map((r) => (r ? Math.max(whole, Math.min(whole * 2.2, SAFE_WIDTH / (r.x * w), (HEIGHT * 0.86) / (r.y * h))) : NaN));
  // Empty frames keep the zoom of the nearest frame that has something.
  for (let i = 1; i < wanted.length; i++) if (Number.isNaN(wanted[i])) wanted[i] = wanted[i - 1];
  for (let i = wanted.length - 2; i >= 0; i--) if (Number.isNaN(wanted[i])) wanted[i] = wanted[i + 1];
  if (Number.isNaN(wanted[0])) return wanted.map(() => whole);
  const r = Math.max(1, Math.round(fps * 0.45));
  const at = (list: number[], i: number) => list[Math.min(list.length - 1, Math.max(0, i))];
  const around = Array.from({ length: 2 * r + 1 }, (_, k) => k - r);
  // The lowest nearby value first, so that averaging can't zoom in too far.
  const low = wanted.map((_, i) => Math.min(...around.map((k) => at(wanted, i + k))));
  return low.map((_, i) => {
    let sum = 0;
    let weight = 0;
    for (const k of around) {
      const q = 1 + Math.cos((Math.PI * k) / (r + 1));
      sum += at(low, i + k) * q;
      weight += q;
    }
    return sum / weight;
  });
}

/** Fades `ctx` to black over the last `size` pixels inside a box. */
function fadeEdges(ctx: CanvasRenderingContext2D, x: number, y: number, w: number, h: number, size: number) {
  const side = (x0: number, y0: number, x1: number, y1: number, box: [number, number, number, number]) => {
    const g = ctx.createLinearGradient(x0, y0, x1, y1);
    g.addColorStop(0, "rgba(0,0,0,1)");
    g.addColorStop(1, "rgba(0,0,0,0)");
    ctx.fillStyle = g;
    ctx.fillRect(...box);
  };
  side(x, 0, x + size, 0, [x - 1, y, size + 1, h]);
  side(x + w, 0, x + w - size, 0, [x + w - size, y, size + 1, h]);
  side(0, y, 0, y + size, [x, y - 1, w, size + 1]);
  side(0, y + h, 0, y + h - size, [x, y + h - size, w, size + 1]);
}

/** A finished gift file, and for how many seconds of it the LIVE is hidden behind a full-screen scene. */
export type ConvertedGift = { file: File; seconds: number; covered: number };

/**
 * Converts `file` unless it already is a gift video. `onProgress` gets 0 to 1.
 * Throws a GiftConvertError with a message for the admin when it can't.
 */
export async function convertGiftVideo(file: File, onProgress: (done: number) => void): Promise<ConvertedGift> {
  const mb = await import("mediabunny");
  const input = new mb.Input({ source: new mb.BlobSource(file), formats: mb.ALL_FORMATS });
  const track = await input.getPrimaryVideoTrack().catch(() => null);
  if (!track) throw new GiftConvertError("That file isn't a video this browser can read");
  const w = await track.getDisplayWidth();
  const h = await track.getDisplayHeight();
  const start = await track.getFirstTimestamp();
  const seconds = (await track.computeDuration()) - start;
  if (isGiftVideoSize({ width: w, height: h })) return { file, seconds, covered: 0 };
  if (!(await track.canDecode()) || !(await mb.canEncodeVideo("avc", { width: GIFT_VIDEO.width, height: GIFT_VIDEO.height }))) {
    throw new GiftConvertError("This browser can't convert videos. Use Chrome on a computer.");
  }
  if (seconds > MAX_SECONDS) throw new GiftConvertError(`Gift videos can be ${MAX_SECONDS} seconds at most. This one is ${Math.round(seconds)}.`);

  // 1a. Find the main object in every second frame.
  const total = Math.max(1, Math.round(seconds * (await track.computePacketStats()).averagePacketRate));
  const found: Uint8ClampedArray[] = [];
  const finder = openFinder();
  try {
    const small = canvas2d(MODEL_SIZE, MODEL_SIZE);
    const waiting = new Set<Promise<void>>();
    let i = 0;
    let looked = 0;
    for await (const { canvas } of new mb.CanvasSink(track, { width: MODEL_SIZE, height: MODEL_SIZE, fit: "fill", poolSize: 2 }).canvases()) {
      if (i++ % 2) continue;
      small.ctx.drawImage(canvas, 0, 0);
      const at = found.length;
      found.push(new Uint8ClampedArray(0));
      const job: Promise<void> = finder.find(small.ctx.getImageData(0, 0, MODEL_SIZE, MODEL_SIZE).data).then((f) => {
        found[at] = f;
        waiting.delete(job);
        onProgress(Math.min(0.6, (++looked / total) * 2 * 0.6));
      });
      waiting.add(job);
      if (waiting.size > finder.count * 2) await Promise.race(waiting);
    }
    await Promise.all(waiting);
  } finally {
    finder.close();
  }

  // 1b. Decide what is solid in every frame, at a modest size.
  const scale = Math.min(1, 540 / Math.min(w, h));
  const aw = Math.round((w * scale) / 2) * 2;
  const ah = Math.round((h * scale) / 2) * 2;
  const look = canvas2d(aw, ah);
  const solids: Uint8ClampedArray[] = [];
  const border: number[] = [];
  for await (const { canvas } of new mb.CanvasSink(track, { width: aw, height: ah, fit: "fill", poolSize: 2 }).canvases()) {
    look.ctx.drawImage(canvas, 0, 0);
    const px = look.ctx.getImageData(0, 0, aw, ah).data;
    border.push(borderLight(px, aw, ah));
    // Averaging the answers around a frame keeps outlines from flickering.
    const i = solids.length;
    const a = found[Math.min(found.length - 1, i >> 1)];
    const b = found[Math.min(found.length - 1, (i + 1) >> 1)];
    const solid = solidParts(px, aw, ah, a === b ? a : a.map((v, k) => (v + b[k]) / 2));
    solids.push(solid);
    onProgress(0.6 + Math.min(1, solids.length / total) * 0.15);
    if (solids.length % 4 === 0) await new Promise((r) => setTimeout(r)); // let the page draw
  }
  if (!solids.length) throw new GiftConvertError("That video has no pictures in it");
  const fps = solids.length / seconds;
  const scenes = sceneParts(border, fps);
  solids.forEach((solid, i) => {
    const floor = scenes[i] * 255;
    if (floor) for (let k = 0; k < solid.length; k++) if (solid[k] < floor) solid[k] = floor;
  });
  const covered = scenes.filter((s) => s > 0.5).length / fps;

  // 2. Where the video goes on the tall screen.
  const wide = w / h > 0.7;
  const zooms = wide ? planZoom(solids.map((s) => reach(s, aw, ah)), w, h, fps) : solids.map(() => Math.max(WIDTH / w, HEIGHT / h));

  // 3. Draw and encode; again with fewer bits if the file comes out too big.
  const audio = await input.getPrimaryAudioTrack();
  const copyAudio = audio && (await audio.getCodec()) === "aac" ? audio : null;
  let bits = Math.min(MAX_BITRATE, (GIFT_VIDEO_MAX_BYTES * 8 * 0.88) / seconds - (copyAudio ? 200_000 : 0));
  for (let attempt = 0; attempt < 4; attempt++, bits *= 0.75) {
    const out = canvas2d(GIFT_VIDEO.width, GIFT_VIDEO.height);
    const alpha = canvas2d(WIDTH / 2, HEIGHT / 2);
    const light = canvas2d(WIDTH / 2, HEIGHT / 2);
    const matte = canvas2d(aw, ah);
    const matteData = matte.ctx.createImageData(aw, ah);
    const target = new mb.BufferTarget();
    const output = new mb.Output({ format: new mb.Mp4OutputFormat({ fastStart: "in-memory" }), target });
    const picture = new mb.CanvasSource(out.canvas, { codec: "avc", bitrate: Math.round(bits), keyFrameInterval: 5, bitrateMode: "constant" });
    output.addVideoTrack(picture);
    const sound = copyAudio ? new mb.EncodedAudioPacketSource("aac") : null;
    if (sound) output.addAudioTrack(sound);
    await output.start();

    if (sound && copyAudio) {
      const decoderConfig = (await copyAudio.getDecoderConfig()) ?? undefined;
      for await (const packet of new mb.EncodedPacketSink(copyAudio).packets()) {
        const timestamp = packet.timestamp - start;
        if (timestamp >= 0 && timestamp < seconds) await sound.add(packet.clone({ timestamp }), { decoderConfig });
      }
      sound.close();
    }

    let i = 0;
    for await (const { canvas, timestamp, duration } of new mb.CanvasSink(track, { poolSize: 2 }).canvases()) {
      const solid = solids[Math.min(i, solids.length - 1)];
      for (let k = 0; k < solid.length; k++) {
        matteData.data[k * 4] = matteData.data[k * 4 + 1] = matteData.data[k * 4 + 2] = solid[k];
        matteData.data[k * 4 + 3] = 255;
      }
      matte.ctx.putImageData(matteData, 0, 0);

      const zoom = zooms[Math.min(i, zooms.length - 1)];
      const box = [(WIDTH - w * zoom) / 2, (HEIGHT - h * zoom) / 2, w * zoom, h * zoom] as const;
      const t = timestamp - start;
      // Come and go softly, even if the video starts or ends mid-scene.
      const hide = 1 - Math.min(1, (t + duration) / 0.25, (seconds - t) / 0.25);
      const place = (ctx: CanvasRenderingContext2D, source: CanvasImageSource, k: number) => {
        ctx.fillStyle = "#000";
        ctx.fillRect(0, 0, WIDTH * k, HEIGHT * k);
        ctx.drawImage(source, box[0] * k, box[1] * k, box[2] * k, box[3] * k);
        if (wide) fadeEdges(ctx, box[0] * k, box[1] * k, box[2] * k, box[3] * k, 72 * k);
        if (hide > 0) {
          ctx.fillStyle = `rgba(0,0,0,${hide})`;
          ctx.fillRect(0, 0, WIDTH * k, HEIGHT * k);
        }
      };
      out.ctx.save();
      out.ctx.beginPath();
      out.ctx.rect(0, 0, WIDTH, HEIGHT);
      out.ctx.clip();
      place(out.ctx, canvas, 1);
      out.ctx.restore();
      place(light.ctx, canvas, 0.5);
      place(alpha.ctx, matte.canvas, 0.5);
      // Transparency = how solid it is, or how much light it gives.
      const glow = light.ctx.getImageData(0, 0, WIDTH / 2, HEIGHT / 2);
      const a = alpha.ctx.getImageData(0, 0, WIDTH / 2, HEIGHT / 2);
      for (let k = 0; k < a.data.length; k += 4) {
        const max = Math.max(glow.data[k], glow.data[k + 1], glow.data[k + 2]);
        a.data[k] = a.data[k + 1] = a.data[k + 2] = Math.max(a.data[k], ((max - 10) * 255) / 245);
      }
      out.ctx.fillStyle = "#000";
      out.ctx.fillRect(WIDTH, 0, WIDTH / 2, HEIGHT);
      out.ctx.putImageData(a, WIDTH, 0);
      await picture.add(t, duration);
      i++;
      onProgress(0.75 + Math.min(1, i / solids.length) * 0.24);
    }
    picture.close();
    await output.finalize();
    const buffer = target.buffer;
    if (buffer && buffer.byteLength <= GIFT_VIDEO_MAX_BYTES) {
      onProgress(1);
      return { file: new File([buffer], file.name.replace(/\.[^.]*$/, "") + "-gift.mp4", { type: "video/mp4" }), seconds, covered };
    }
  }
  throw new GiftConvertError("The gift came out too big. Try a shorter video.");
}
