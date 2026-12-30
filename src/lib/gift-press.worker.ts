// Compresses one piece of a gift video with x264 for gift-convert.ts, which
// runs a few of these side by side. Browsers' own encoders are made for speed
// and smear fine detail at the same file size. FFmpeg's WebAssembly build
// (GPL, with x264) is 35 MB, so it comes from a CDN and only when needed.
// Sends "ready" once loaded. In: { id, piece, maxRate } with an MP4 and bits
// per second. Out: { id, pressed } with the new MP4, or { id, error }; an
// error without an id means it couldn't load.

const CORE = "https://cdn.jsdelivr.net/npm/@ffmpeg/core@0.13.0/dist/esm/ffmpeg-core";

type Core = {
  FS: { writeFile: (name: string, data: Uint8Array) => void; readFile: (name: string) => Uint8Array; unlink: (name: string) => void };
  setLogger: (log: (line: { message: string }) => void) => void;
  exec: (...args: string[]) => number;
  reset: () => void;
};

let last = "";
const loading = (async () => {
  const { default: create } = (await import(/* turbopackIgnore: true */ /* webpackIgnore: true */ `${CORE}.js`)) as {
    default: (options: { mainScriptUrlOrBlob: string }) => Promise<Core>;
  };
  // FFmpeg's core reads where its .wasm is from the part after the #.
  const core = await create({ mainScriptUrlOrBlob: `${CORE}.js#${btoa(JSON.stringify({ wasmURL: `${CORE}.wasm`, workerURL: "" }))}` });
  core.setLogger(({ message }) => (last = message));
  return core;
})();
loading.then(
  () => self.postMessage("ready"),
  (error) => self.postMessage({ error: String(error) }),
);

self.onmessage = async (e: MessageEvent<{ id: number; piece: ArrayBuffer; maxRate: number }>) => {
  const { id, piece, maxRate } = e.data;
  try {
    const core = await loading;
    core.FS.writeFile("in.mp4", new Uint8Array(piece));
    const failed = core.exec(
      "-i", "in.mp4", "-an",
      // Even quality throughout, dark parts included, within what a phone
      // connection can stream.
      "-c:v", "libx264", "-preset", "veryfast", "-crf", "19", "-aq-mode", "3", "-maxrate", String(maxRate), "-bufsize", String(Math.round(maxRate / 2)),
      "-profile:v", "high", "-level", "4.1", "-vf", "scale=out_range=tv,format=yuv420p", "-color_range", "tv", "-fps_mode", "passthrough", "out.mp4",
    );
    core.reset();
    if (failed) throw new Error(`FFmpeg stopped: ${last}`);
    const pressed = core.FS.readFile("out.mp4");
    core.FS.unlink("in.mp4");
    core.FS.unlink("out.mp4");
    self.postMessage({ id, pressed: pressed.buffer }, { transfer: [pressed.buffer] });
  } catch (error) {
    self.postMessage({ id, error: String(error) });
  }
};
