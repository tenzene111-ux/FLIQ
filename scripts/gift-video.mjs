// Turns a gift animation into the transparent video FLIQ plays for large and
// legendary gifts (format: src/lib/gift-video.ts). Needs ffmpeg.
//
//   node scripts/gift-video.mjs <input> <output.mp4> [options]
//
// <input>   a video, or a PNG sequence such as frames/%04d.png
//   With transparency (ProRes 4444, PNG, WebM): used as it is.
//   Without: made for a pure black background, such as an AI video. Light
//   becomes see-through glow and black disappears.
// --matte <file>  a cut-out of the same video (white = solid gift). Keeps dark
//                 parts of the gift solid, which black removal alone can't.
//                 A cut-out with its own transparency works too.
// --zoom <n>      for landscape input, which is shown whole across the screen:
//                 1.5 makes it half as big again and trims the sides
// --fps <n>       frame rate of a PNG sequence (default 30)
// --sound <file>  sound to use instead of the input's own
// --max-mb <n>    biggest file to make (default 3.8; uploads stop at 4)
import { execFileSync } from "node:child_process";
import { mkdtempSync, rmSync, statSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { parseArgs } from "node:util";

const { values: opt, positionals } = parseArgs({
  allowPositionals: true,
  options: {
    matte: { type: "string" },
    zoom: { type: "string", default: "1" },
    fps: { type: "string", default: "30" },
    sound: { type: "string" },
    "max-mb": { type: "string", default: "3.8" },
  },
});
const [input, output] = positionals;
if (!input || !output) {
  console.error("Usage: node scripts/gift-video.mjs <input> <output.mp4> [--matte file] [--sound file] [--fps 30] [--max-mb 3.8]");
  process.exit(1);
}

const probe = (file) =>
  JSON.parse(execFileSync("ffprobe", ["-v", "error", "-show_streams", "-show_format", "-of", "json", file], { encoding: "utf8" }));
const sequence = input.includes("%");
const info = probe(input);
const picture = info.streams.find((s) => s.codec_type === "video");
if (!picture) throw new Error("No picture in the input");
const alphaIn = (s) => /^(yuva|rgba|bgra|argb|abgr|gbrap|ya)/.test(s.pix_fmt ?? "") || s.tags?.alpha_mode === "1" || s.tags?.ALPHA_MODE === "1";
// ffmpeg's own VP8/VP9 decoders drop transparency; libvpx keeps it.
const decoderFor = (s) => {
  const name = alphaIn(s) && { vp8: "libvpx", vp9: "libvpx-vp9" }[s.codec_name];
  return name ? ["-c:v", name] : [];
};
const hasAlpha = alphaIn(picture);
const matte = opt.matte && probe(opt.matte).streams.find((s) => s.codec_type === "video");
const seconds = sequence ? Number(picture.nb_frames ?? picture.duration_ts) / Number(opt.fps) : Number(info.format.duration);
if (!(seconds > 0)) throw new Error("Can't tell how long the input is");

const inputs = [...(sequence ? ["-framerate", opt.fps] : []), ...decoderFor(picture), "-i", input];
let next = 1;
if (matte) inputs.push(...decoderFor(matte), "-i", opt.matte);
const matteIndex = opt.matte ? next++ : -1;
if (opt.sound) inputs.push("-i", opt.sound);
const soundFrom = opt.sound ? `${next}:a` : info.streams.some((s) => s.codec_type === "audio") ? "0:a" : null;

// Portrait input fills 720 x 1280, cropping what doesn't fit. Landscape input
// would lose its sides that way, so it keeps its width with empty space around.
const zoomed = 2 * Math.round(360 * Math.max(1, Number(opt.zoom) || 1));
const fit =
  picture.width > picture.height
    ? `fps=30,scale=${zoomed}:-2:flags=lanczos,crop='min(iw,720)':'min(ih,1280)',pad=720:1280:-1:-1:color=black@0,setsar=1`
    : "fps=30,scale=720:1280:force_original_aspect_ratio=increase:flags=lanczos,crop=720:1280,setsar=1";
// The gift is stored multiplied by its transparency, on black.
const filters = hasAlpha
  ? [
      `[0:v]format=gbrap,premultiply=inplace=1,${fit},format=gbrap,split[a][b]`,
      `[a]format=gbrp[gift]`,
      `[b]alphaextract,format=gray[alpha]`,
    ]
  : [
      `[0:v]${fit},format=gbrp,split[gift][b]`,
      // Brightness = the strongest colour; levels under 10 count as black.
      `[b]extractplanes=r+g+b[r][g][bl]`,
      `[r][g]blend=all_mode=lighten[rg]`,
      `[rg][bl]blend=all_mode=lighten,lut=y='clip((val-10)*255/245,0,255)',format=gray[glow]`,
      ...(opt.matte
        ? [`[${matteIndex}:v]${alphaIn(matte) ? "format=yuva444p,alphaextract," : ""}format=gbrp,${fit},format=gbrp,extractplanes=g[solid]`, `[glow][solid]blend=all_mode=lighten:shortest=1[alpha]`]
        : [`[glow]null[alpha]`]),
    ];
filters.push(
  `[gift]pad=1080:1280:0:0:black[left]`,
  `[alpha]scale=360:640:flags=area,format=gbrp[right]`,
  `[left][right]overlay=720:0:shortest=1:format=gbrp,scale=out_color_matrix=bt709:out_range=tv,format=yuv420p[out]`,
);

const dir = mkdtempSync(join(tmpdir(), "gift-"));
try {
  const maxBytes = Number(opt["max-mb"]) * 1024 * 1024;
  const audioRate = soundFrom ? 160_000 : 0;
  // Two passes land close under the size limit; very short gifts don't need all of it.
  const videoRate = Math.min(8_000_000, Math.floor((maxBytes * 8 * 0.95) / seconds - audioRate));
  const common = ["-y", "-v", "error", ...inputs, "-filter_complex", filters.join(";"), "-map", "[out]",
    "-c:v", "libx264", "-preset", "slow", "-profile:v", "high", "-b:v", String(videoRate), "-maxrate", String(videoRate * 2), "-bufsize", String(videoRate * 2),
    "-color_primaries", "bt709", "-color_trc", "bt709", "-colorspace", "bt709", "-passlogfile", join(dir, "pass")];
  execFileSync("ffmpeg", [...common, "-pass", "1", "-an", "-f", "null", "-"], { stdio: "inherit" });
  execFileSync("ffmpeg", [...common, "-pass", "2", ...(soundFrom ? ["-map", soundFrom, "-c:a", "aac", "-b:a", "160k", "-t", String(seconds)] : []), "-movflags", "+faststart", output], { stdio: "inherit" });
  const size = statSync(output).size;
  console.log(`${output}: ${seconds.toFixed(1)} s, ${(size / 1024 / 1024).toFixed(1)} MB, ${hasAlpha ? "own transparency" : opt.matte ? "black removed, matte kept solid" : "black removed"}${soundFrom ? ", with sound" : ", no sound"}`);
  if (size > maxBytes) throw new Error("The file came out too big; make the gift shorter or raise --max-mb");
} finally {
  rmSync(dir, { recursive: true, force: true });
}
