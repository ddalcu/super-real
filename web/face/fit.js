// Copyright (C) 2026 David Dalcu and contributors. Part of super-real, AGPL-3.0 with a credit clause, see NOTICE.
// From the 729 face landmarks of a camera picture to the turn and place of the head, the gaze, and weights of his named movements.
//
// The head's turn comes from the landmarks that hardly move with the face. What the others do beyond that is the expression. A person's own
// face at rest counts as no expression, and how they face the camera then as straight ahead, because few cameras are where one looks. Both are
// medians over 45 pictures in which the face looks relaxed, which takes 9 seconds or more. The first five already give a result.
// Axes: +x to the right of the picture, +y up, +z toward the camera, in mm of GNM's own head.
import { Weights } from '../weights.js';

const N = 729;
const PIVOT = [-0.036, -58.139, -90.009]; // the top of the neck
const PATIENCE = 3000, SLIDE = 400; // ms
const AHEAD = [0.17, 0.21, 0.17]; // how far from straight ahead still counts as that, in rad
const ASIDE = 0.6; // the same for how far the camera may be to a side
const clip = (x, low = 0, high = 1) => Math.max(low, Math.min(high, x));

function times(a, b) {
  const c = [];
  for (let i = 0; i < 9; i += 3) for (let j = 0; j < 3; j++) c.push(a[i] * b[j] + a[i + 1] * b[j + 3] + a[i + 2] * b[j + 6]);
  return c;
}
function rotation(x, y, z) {
  const a = Math.hypot(x, y, z), s = a ? Math.sin(a) / a : 1, t = a ? (1 - Math.cos(a)) / (a * a) : 0.5;
  return [1 - t * (y * y + z * z), t * x * y - s * z, t * x * z + s * y, t * y * x + s * z, 1 - t * (x * x + z * z), t * y * z - s * x,
    t * z * x - s * y, t * z * y + s * x, 1 - t * (x * x + y * y)];
}
const flipped = m => [0, 3, 6, 1, 4, 7, 2, 5, 8].map(i => m[i]);
const middle = (list, i) => list.map(item => item[i]).sort((a, b) => a - b)[list.length >> 1];
// To the right, down and counter-clockwise, as Affine.euler in core/camera.zig, and back.
const angles = r => [Math.atan2(-r[6], r[8]), Math.asin(clip(r[7], -1, 1)), Math.atan2(-r[1], r[4])];
const turnedBy = ([right, down, roll]) => times(rotation(0, 0, roll), times(rotation(down, 0, 0), rotation(0, right, 0)));
// The six unknowns of a small move of the head, from their normal equations.
function solve(m) {
  const x = new Float64Array(6);
  for (let i = 0; i < 6; i++) for (let k = i + 1; k < 6; k++) {
    const f = m[k * 7 + i] / (m[i * 8] + 1e-8);
    for (let j = i + 1; j < 7; j++) m[k * 7 + j] -= f * m[i * 7 + j];
  }
  for (let i = 5; i >= 0; i--) {
    let v = m[i * 7 + 6];
    for (let j = i + 1; j < 6; j++) v -= x[j] * m[i * 7 + j];
    x[i] = v / (m[i * 8] + 1e-8);
  }
  return x;
}

// Landmarks by their place in the list. Pairs are the eye on the left of the picture, then the one on the right.
const LIPS = [226, 233], CORNERS = [135, 510], NOSE = 148, LOWER_TEETH = 304, UPPER_TEETH = 299;
const EYES = [{ up: 170, low: 179, ends: [175, 186], iris: 291, brow: 9 }, { up: 541, low: 550, ends: [546, 557], iris: 647, brow: 395 }]
  .map(eye => ({ ...eye, ring: Array.from({ length: 8 }, (_, i) => eye.iris + i) }));

export class FaceFit {
  // `values`: the landmarks on GNM's head, how steady each is, and the table for the weights.
  constructor(values) {
    this.head = values.subarray(0, 3 * N);
    this.steady = values.subarray(3 * N, 4 * N);
    this.weights = new Weights(values.subarray(4 * N));
    this.indices = [...this.steady.keys()].filter(i => this.steady[i] > 0);
    this.eyes = [...EYES].sort((a, b) => this.head[3 * a.up] - this.head[3 * b.up]);
    this.center();
  }
  // Forgets the person: where they sit, how their face rests and where straight ahead is. That is where they look now, if they say so.
  center(said = false) {
    this.seen = [];
    this.tense = [];
    this.learned = -Infinity;
    this.known = {}; // what was learned: `rest`, `origin` and `ahead`
    this.used = {}; // the same as it is used, which slides there, or he would jump
    if (!said) this.known.ahead = [0, 0, 0];
    this.lose();
  }
  lose() {
    this.pose = this.last = this.held = this.since = undefined;
  }

  // Turn and place of the head that explain the landmarks `p` (x, y from the middle of the picture) seen with focal length `f`.
  place(p, sigma, f, from) {
    const { head, steady } = this;
    const size = Math.hypot(p[350] - p[1092], p[351] - p[1093]) / 90;
    if (size < 0.08) return;
    let r = from?.r ?? [1, 0, 0, 0, 1, 0, 0, 0, 1];
    let [tx, ty, tz] = from?.t ?? [p[2] / size, p[3] / size, f / size];
    const m = new Float64Array(42);
    const at = i => {
      const x = head[3 * i], y = head[3 * i + 1], z = head[3 * i + 2];
      const a = r[0] * x + r[1] * y + r[2] * z, b = r[3] * x + r[4] * y + r[5] * z, c = r[6] * x + r[7] * y + r[8] * z, depth = tz - c;
      return [a, b, c, depth, (a + tx) / depth, (b + ty) / depth];
    };
    for (let round = from ? 4 : 7; round; round--) {
      m.fill(0);
      for (const i of this.indices) {
        const [a, b, c, depth, u, h] = at(i);
        const dx = (p[2 * i] / f - u) * depth, dy = (p[2 * i + 1] / f - h) * depth;
        const w = steady[i] * clip(1.7 / sigma[i], 0.15) * Math.min(1, 6 / Math.hypot(dx, dy));
        const across = [1, 0, -u, b * u, c - a * u, -b, dx], up = [0, 1, -h, b * h - c, -a * h, a, dy];
        for (let j = 0; j < 6; j++) for (let k = 0; k < 7; k++) m[7 * j + k] += w * (across[j] * across[k] + up[j] * up[k]);
      }
      const [dx, dy, dz, rx, ry, rz] = solve(m);
      tx += dx;
      ty += dy;
      tz += dz;
      r = times(rotation(rx, ry, rz), r);
      if (Math.hypot(rx, ry, rz) < 1e-5 && Math.abs(dz) < 0.05) break;
    }
    if (!(tz > 100 && tz < 12000) || !r.every(Number.isFinite) || r[8] < 0.16) return;
    // What the landmarks do beyond that, turned back to the straight head. A single picture tells nothing about depth.
    const moved = new Float32Array(2 * N);
    for (let i = 0; i < N; i++) {
      const [a, b, , depth, u, h] = at(i);
      const dx = p[2 * i] * depth / f - a - tx, dy = p[2 * i + 1] * depth / f - b - ty;
      const A = r[0] + u * r[6], B = r[1] + u * r[7], C = r[3] + h * r[6], D = r[4] + h * r[7], det = Math.max(0.36, A * D - B * C);
      moved[2 * i] = clip((D * dx - B * dy) / det, -31, 31);
      moved[2 * i + 1] = clip((A * dy - C * dx) / det, -42, 33);
    }
    return { r, t: [tx, ty, tz], moved };
  }

  // Whether nobody speaks, grins, purses the lips or winks in it.
  relaxed(d) {
    const x = i => d[2 * i], y = i => d[2 * i + 1], [left, right] = CORNERS;
    if (y(LIPS[0]) - y(LIPS[1]) > 4 || Math.abs((y(left) + y(right)) / 2 - 0.45 * y(NOSE)) > 4.5 || Math.abs(y(left) - y(right)) > 3.5 ||
      Math.abs(x(left) - x(right)) > 10 || Math.abs(x(LOWER_TEETH) - x(UPPER_TEETH)) > 2.5 ||
      Math.abs((x(LIPS[0]) + x(LIPS[1])) / 2 - x(NOSE)) > 3) return false;
    return this.eyes.every(eye => this.open(eye) + y(eye.up) - y(eye.low) >= 3.5 &&
      (y(eye.brow) + y(eye.brow + 1) + y(eye.brow + 2) + y(eye.brow + 3)) / 4 <= 5 && this.gaze(d, eye).every(v => Math.abs(v) <= 2.6));
  }
  open(eye) {
    return this.head[3 * eye.up + 1] - this.head[3 * eye.low + 1];
  }
  // How far the iris is from the middle between the corners of the eye, in mm.
  gaze(d, { ring, ends: [a, b] }) {
    return [0, 1].map(axis => ring.reduce((sum, i) => sum + d[2 * i + axis] / 8, 0) - (d[2 * a + axis] + d[2 * b + axis]) / 2);
  }

  // `time` in ms. Undefined when no head explains the landmarks.
  update(p, sigma, f, time) {
    if (!p.every(Number.isFinite) || !sigma.every(Number.isFinite)) return this.lose();
    const pose = this.place(p, sigma, f, this.pose) ?? (this.pose && this.place(p, sigma, f));
    if (!pose) return this.lose();
    this.pose = pose;
    const { r, t, moved: d } = pose;
    const facing = angles(r), neck = [0, 1, 2].map(i => (i === 2 ? -t[2] : t[i]) + r[3 * i] * PIVOT[0] + r[3 * i + 1] * PIVOT[1] + r[3 * i + 2] * PIVOT[2]);
    this.learn(d, facing, neck, time);
    const slid = 1 - Math.exp((this.slid - time) / SLIDE), slide = key => {
      const to = this.known[key], from = this.used[key];
      if (to) this.used[key] = from ? from.map((v, i) => v + (to[i] - v) * slid) : to;
      return this.used[key];
    };
    const rest = slide('rest'), back = flipped(turnedBy(slide('ahead') ?? [0, 0, 0])); // `back` leads from the camera's view to theirs
    if (!this.known.origin) this.used.origin = neck;
    const away = slide('origin').map((v, i) => neck[i] - v);
    this.slid = time;

    // Landmarks that are hidden or uncertain count less.
    for (let i = 0; i < N; i++) {
      const w = clip(4 / (sigma[i] + 0.001), 0.12);
      for (const j of [2 * i, 2 * i + 1]) d[j] = (d[j] - (rest?.[j] ?? 0)) * w;
    }
    const now = { time, d, turn: angles(times(back, r)), travel: [0, 3, 6].map(i => back[i] * away[0] + back[i + 1] * away[1] + back[i + 2] * away[2]) };
    if (this.last && time - this.last.time < 210) this.steadyWith(this.last, now);
    this.last = now;

    const shut = this.eyes.map(eye => {
      const open = Math.max(4, this.open(eye) + (rest ? rest[2 * eye.up + 1] - rest[2 * eye.low + 1] : 0));
      return clip((d[2 * eye.low + 1] - d[2 * eye.up + 1]) / open);
    });
    // Both eyes look at the same thing. The one turned away or shut tells less.
    let look = [0, 0], sum = 0;
    this.eyes.forEach((eye, i) => {
      const w = clip(0.85 + (i ? -1 : 1) * facing[0] * 1.06, 0.12) * (1.001 - clip(1.4 * shut[i]));
      const at = this.gaze(d, eye);
      look = look.map((v, axis) => v + w * at[axis]);
      sum += w;
    });
    look = look.map(v => Math.asin(clip(v / sum / 12, -0.7, 0.7)));
    return { weights: this.weights.from(d), turn: now.turn, travel: now.travel, look, shut, rested: !!rest };
  }

  // From a picture in which they may look straight ahead: the landmarks `d`, the turn to the camera and the place of the neck.
  learn(d, facing, neck, time) {
    const { known, seen } = this;
    if (seen.length >= 45 || time - this.learned < (seen.length < 5 ? 100 : 200)) return;
    const near = to => facing.every((v, i) => Math.abs(v - to[i]) < AHEAD[i]), possible = facing.every(v => Math.abs(v) < ASIDE);
    if (!known.ahead && possible) known.ahead = facing;
    if (!known.ahead || !near(known.ahead)) {
      // Whoever keeps looking past it has it elsewhere.
      if (!this.held || !near(this.held.facing)) this.held = { facing, since: time };
      if (!possible || this.tense.length >= 45 || time - this.held.since < PATIENCE) return;
      known.ahead = facing;
      this.seen = [];
      this.tense = [];
    }
    this.held = undefined;
    // Somebody who never looks relaxed still gets a face after a while, until enough pictures do.
    this.since ??= time;
    const relaxed = this.relaxed(d), list = relaxed ? this.seen : this.tense;
    if (!relaxed && (seen.length >= 5 || list.length >= 45 || time - this.since < PATIENCE)) return;
    this.learned = time;
    if (list.push({ d: d.slice(), facing, neck }) % 5) return;
    const typical = key => list[0][key].map((_, i) => middle(list.map(item => item[key]), i));
    this.known = { rest: typical('d'), origin: typical('neck'), ahead: typical('facing') };
  }

  // Noise is smoothed away while a movement passes: the bigger the step since the last picture, the less of it is held back.
  steadyWith(last, now) {
    const dt = clip(now.time - last.time, 1, 125);
    const smooth = (to, from, large, fast) => to + (from - to) * Math.exp(-dt / (66 - (66 - fast) * clip(Math.abs(to - from) / large)));
    for (let i = 0; i < 2 * N; i++) now.d[i] = smooth(now.d[i], last.d[i], 1.2, 9);
    now.turn = now.turn.map((v, i) => smooth(v, last.turn[i], 0.05, 11));
    now.travel = now.travel.map((v, i) => smooth(v, last.travel[i], i === 2 ? 20 : 6.5, 29));
  }
}
