// Copyright (C) 2026 David Dalcu and contributors. Part of super-real, AGPL-3.0 with a credit clause, see NOTICE.
// Finds the face in each camera picture with the landmark model of GNM Head 4 by Google. Runs in the browser: no picture leaves it.
// A classic worker, because LiteRT loads its program with importScripts. Model and program come from their public homes, only when this starts.
const LITERT = 'https://cdn.jsdelivr.net/npm/@litertjs/core@2.6.0/';
const MODEL = 'https://huggingface.co/google/glr-v4/resolve/e7139c988ea7c1c6f0fc481fc0a5d7198f0f217a/v4_0/tflite/glr_head_small/model.tflite';
const LENGTH = 33359088; // bytes of the model
const N = 729, SIZE = 448; // landmarks, and pixels along the side of the model's picture
const PROBE = 93; // every so many numbers of its answers to a gray picture, places and variances:
const GRAY = [[302.1, 122.7, 249.9, 266.8, 289.4, 247.5, 231.7, 194.5, 276.4, 72.6, 319.7, 256.9, 313.4, 258.4, 308.3, 257.7], [23093.5, 14557.0, 18624.0, 10555.1, 16398.3, 28033.1, 24544.0, 22335.6]];
const pixels = new Uint8Array(3 * SIZE * SIZE);
const at = new Float32Array(2 * N), sigma = new Float32Array(N);
let lite, model, fit, picture;

async function load(url) {
  const response = await fetch(url), parts = [];
  if (!response.ok) throw Error(`${url.split('/').pop()}: HTTP ${response.status}`);
  const reader = response.body.getReader();
  for (;;) {
    const { value, done } = await reader.read();
    if (done) return new Blob(parts).arrayBuffer();
    parts.push(value);
    postMessage({ loaded: value.length });
  }
}
// The browser itself would forget the model, because its address there changes each time.
async function loadModel() {
  const kept = await self.caches?.open('face').catch(() => {});
  const old = await kept?.match(MODEL).then(response => response?.arrayBuffer()).catch(() => {});
  if (old?.byteLength === LENGTH) {
    postMessage({ loaded: LENGTH });
    return old;
  }
  const model = await load(MODEL);
  if (model.byteLength !== LENGTH) throw Error('the download is incomplete');
  kept?.put(MODEL, new Response(model)).catch(() => {});
  return model;
}
// LiteRT computes two products of matrices wrongly on WebGPU. The patch writes them as convolutions that do the same. It is u32: how many
// pieces, and for each how many new bytes, then where in the original and how many bytes from there. The new bytes follow.
function patched(original, patch) {
  const [count] = new Uint32Array(patch, 0, 1), pieces = new Uint32Array(patch, 4, 3 * count), parts = [];
  let at = 4 + pieces.byteLength;
  for (let i = 0; i < pieces.length; i += 3) {
    const [fresh, from, length] = pieces.subarray(i, i + 3);
    parts.push(new Uint8Array(patch, at, fresh), new Uint8Array(original, from, length));
    at += fresh;
  }
  return new Blob(parts).arrayBuffer();
}
async function device() {
  const adapter = await navigator.gpu?.requestAdapter({ powerPreference: 'high-performance' });
  if (!adapter || adapter.info?.isFallbackAdapter || /google|swiftshader|llvmpipe/i.test(`${adapter.info?.vendor} ${adapter.info?.description}`)) return null;
  return adapter.requestDevice();
}

async function start() {
  const [library, { FaceFit }, table, patch, original, gpu] = await Promise.all([import(`${LITERT}+esm`), import('./fit.js'), load('face.bin'),
    load('patch.bin'), loadModel(), device().catch(() => null)]);
  lite = library;
  // LiteRT asks for a GPU of its own even when it computes without one. It gets the one from here, or none.
  const create = lite.Environment.create;
  lite.Environment.create = () => create.call(lite.Environment, { webGpuDevice: gpu });
  self.Module = { locateFile: name => `${LITERT}wasm/${name}`, printErr: text => { if (!/^(INFO|WARNING):/.test(text)) console.warn(text); } };
  await lite.loadLiteRt(`${LITERT}wasm/`); // it picks the program this browser can run
  fit = new FaceFit(new Float32Array(table));
  picture = new OffscreenCanvas(SIZE, SIZE).getContext('2d', { alpha: false, willReadFrequently: true });
  let onGpu = false, pace = Infinity;
  if (gpu) try {
    model = await lite.loadAndCompile(new Uint8Array(await patched(original, patch)), { accelerator: 'webgpu', gpuOptions: { precision: 'fp32' } });
    onGpu = model.isFullyAccelerated && await right();
    pace = await time();
  } catch (error) { console.warn(error); }
  // A small graphics card has enough to do with drawing him, so the processor can be faster.
  if (!onGpu || pace > 50) {
    const other = model; // missing when the GPU could not load it
    model = await lite.loadAndCompile(new Uint8Array(original), { accelerator: 'wasm' });
    await landmarks(); // the first run takes longer
    if (onGpu && await time() > pace) {
      model.delete();
      model = other;
    } else {
      onGpu = false;
      other?.delete();
    }
  }
  gpu?.lost.then(() => { if (onGpu) postMessage({ error: 'the graphics card was lost' }); });
  postMessage({ ready: true, onGpu });
}
// Milliseconds for a picture, the better of three.
async function time() {
  const times = [];
  for (let i = 0; i < 3; i++) {
    const began = performance.now();
    await landmarks();
    times.push(performance.now() - began);
  }
  return Math.min(...times);
}
// Whether the GPU finds in a gray picture what it should. That also compiles its shaders.
async function right() {
  pixels.fill(128);
  const results = await landmarks();
  return GRAY.every((expected, i) => {
    let error = 0;
    expected.forEach((v, j) => { error += Math.abs(results[i][PROBE * j] - v) / (i ? Math.max(100, Math.abs(v)) : 1); });
    return error / expected.length < (i ? 0.1 : 2);
  });
}

// Places in the picture, and how uncertain they are.
async function landmarks() {
  const input = new lite.Tensor(pixels, [1, SIZE, SIZE, 3]);
  let outputs = [];
  try {
    outputs = Object.values(await model.run(input));
    return await Promise.all(outputs.map(async output => {
      if (output.accelerator === 'wasm') return output.toTypedArray().slice();
      const copy = await output.copyTo('wasm');
      try { return copy.toTypedArray().slice(); } finally { copy.delete(); }
    }));
  } finally {
    input.delete();
    for (const output of outputs) output.delete();
  }
}

// The model wants the face to fill its picture. So it gets the surroundings of the last face, and while there is none, one part of the camera
// picture after the other: middle x, middle y, size.
const SEARCH = [[0, 0, 1], [0, 0, 0.53], [-0.23, 0, 0.53], [0.23, 0, 0.53], [0, -0.23, 0.53], [0, 0.23, 0.53], [0, 0, 0.34],
  [-0.27, -0.2, 0.46], [0.27, -0.2, 0.46], [-0.27, 0.2, 0.46], [0.27, 0.2, 0.46]];
let box, tries = 0;
async function track(frame) {
  const w = frame.displayWidth ?? frame.width, h = frame.displayHeight ?? frame.height, side = Math.max(w, h);
  const [sx, sy, part] = SEARCH[box ? 0 : tries++ % SEARCH.length];
  const { x, y, size } = box ?? { x: w * (0.5 + sx), y: h * (0.5 + sy), size: side * part };
  const scale = SIZE / size;
  // Mirrored, so that he does what the user sees in a mirror.
  picture.setTransform(1, 0, 0, 1, 0, 0);
  picture.fillRect(0, 0, SIZE, SIZE);
  picture.setTransform(-scale, 0, 0, scale, (w - x + size / 2) * scale, -(y - size / 2) * scale);
  picture.drawImage(frame, 0, 0, w, h);
  const { data } = picture.getImageData(0, 0, SIZE, SIZE);
  for (let i = 0, k = 0; i < data.length; i += 4) {
    pixels[k++] = data[i];
    pixels[k++] = data[i + 1];
    pixels[k++] = data[i + 2];
  }
  const [places, variance] = await landmarks();
  let left = Infinity, top = Infinity, right_ = -Infinity, bottom = -Infinity, good = 0;
  for (let i = 0; i < N; i++) {
    const px = x - size / 2 + places[2 * i] / scale, py = y - size / 2 + places[2 * i + 1] / scale;
    at[2 * i] = px - w / 2;
    at[2 * i + 1] = h / 2 - py;
    sigma[i] = Math.sqrt(Math.max(0, variance[i]));
    if (sigma[i] < 5.5) good++;
    left = Math.min(left, px);
    right_ = Math.max(right_, px);
    top = Math.min(top, py);
    bottom = Math.max(bottom, py);
  }
  const next = { x: (left + right_) / 2, y: (top + bottom) / 2, size: 1.2 * Math.max(right_ - left, bottom - top) };
  if (good < N / 2 || !(next.size > side * 0.09 && next.size < side * 1.65 && next.x > 0 && next.x < w && next.y > 0 && next.y < h)) {
    box = undefined;
    return fit.lose();
  }
  if (box) for (const key in next) next[key] = box[key] + (next[key] - box[key]) * 0.55;
  tries = 0;
  const face = fit.update(at, sigma, side, performance.now()); // about 53 degrees across, which is usual for a webcam
  box = face && next;
  return face;
}

onmessage = async ({ data }) => {
  try {
    if (data.start) await start();
    if (data.center) fit?.center(true);
    if (data.frame) {
      const began = performance.now();
      let face;
      try { face = await track(data.frame); } finally { data.frame.close(); }
      postMessage({ face: face ?? null, took: performance.now() - began });
    }
  } catch (error) {
    postMessage({ error: error.message ?? String(error) });
  }
};
