import * as ort from "onnxruntime-web/wasm";

// Finds the main object in video frames for gift-convert.ts, which runs a few
// of these side by side. In: { id, px } with a SIZE x SIZE RGBA picture.
// Out: { id, found } with how likely each pixel is part of the object, 0 to
// 255, or { id, error }.

const SIZE = 320;
const ORT_VERSION = "1.31.1"; // keep in step with package.json
const MEAN = [0.485, 0.456, 0.406];
const SPREAD = [0.229, 0.224, 0.225];
const PIXELS = SIZE * SIZE;

ort.env.wasm.wasmPaths = `https://cdn.jsdelivr.net/npm/onnxruntime-web@${ORT_VERSION}/dist/`;
ort.env.wasm.numThreads = 1; // more would need special page headers
const session = ort.InferenceSession.create(new URL("/models/u2netp.onnx", self.location.origin).href, { executionProviders: ["wasm"] });
session.catch(() => {}); // reported with the first frame

self.onmessage = async (e: MessageEvent<{ id: number; px: Uint8ClampedArray }>) => {
  const { id, px } = e.data;
  try {
    const s = await session;
    const input = new Float32Array(PIXELS * 3);
    for (let i = 0; i < PIXELS; i++) for (let c = 0; c < 3; c++) input[c * PIXELS + i] = (px[i * 4 + c] / 255 - MEAN[c]) / SPREAD[c];
    const out = await s.run({ [s.inputNames[0]]: new ort.Tensor("float32", input, [1, 3, SIZE, SIZE]) }, [s.outputNames[0]]);
    const found = Uint8ClampedArray.from(out[s.outputNames[0]].data as Float32Array, (v) => v * 255);
    self.postMessage({ id, found });
  } catch (error) {
    self.postMessage({ id, error: String(error) });
  }
};
