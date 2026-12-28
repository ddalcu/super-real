// Copyright (C) 2026 David Dalcu and contributors. Part of super-real, AGPL-3.0 with a credit clause, see NOTICE.
// From any description of a face to his own named movements: the ones that together come nearest to it. The gap between the lips counts
// most, because that is what one reads. The table is f32: counts of movements n and of inputs m, then the arrays of the constructor in order.
const PLACES = 9; // across the mouth where the gap is measured

export class Weights {
  constructor(table) {
    const [count, inputs] = table;
    let at = 2;
    const rows = (n, width) => Array.from({ length: n }, () => table.subarray(at, at += width));
    [this.channels, this.most] = rows(2, count);
    this.overlap = rows(count, count); // how far the movements stand in for each other
    this.pull = rows(count, inputs); // of each input on each movement
    this.part = rows(count, PLACES); // of the gap on each movement, per mm
    this.gap = rows(PLACES, inputs); // mm per input
    [this.rest] = rows(1, PLACES);
    if (at !== table.length) throw Error('the table does not fit');
    this.x = new Float64Array(count);
    this.out = new Float32Array(68); // in the order of types.Channel
  }
  // The same array each time.
  from(input) {
    const { x, out, most } = this, dot = (a, b) => a.reduce((sum, v, i) => sum + v * b[i], 0);
    const gap = this.gap.map((row, k) => Math.max(0, this.rest[k] + dot(row, input))); // lips that press do not go through each other
    const aim = this.pull.map((row, i) => dot(row, input) + dot(this.part[i], gap));
    // One movement after the other, from where it was: a few rounds settle it, and none leaves its range.
    for (let round = 0; round < 40; round++) {
      for (let i = 0; i < x.length; i++) {
        const row = this.overlap[i];
        x[i] = Math.min(most[i], Math.max(0, x[i] + (aim[i] - dot(row, x)) / row[i]));
      }
    }
    this.channels.forEach((channel, i) => { out[channel] = x[i]; });
    return out;
  }
}
