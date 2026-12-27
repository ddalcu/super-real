// Copyright (C) 2026 David Dalcu. Part of super-real, AGPL-3.0 with a credit clause, see NOTICE.
// Audio thread: mixes the microphone to mono and resamples it to 16 kHz by averaging the input that each output sample covers.
const STEP = sampleRate / 16000; // input samples per output sample
const CHUNK = 128;

registerProcessor('mic', class extends AudioWorkletProcessor {
  chunk = new Float32Array(CHUNK);
  filled = 0;
  sum = 0;
  room = STEP; // input still missing from the current output sample

  process([channels]) {
    const length = channels.length && channels[0].length;
    for (let i = 0; i < length; i++) {
      let x = 0;
      for (let c = 0; c < channels.length; c++) x += channels[c][i];
      x /= channels.length * STEP;
      let left = 1;
      while (left >= this.room) {
        this.chunk[this.filled++] = this.sum + x * this.room;
        left -= this.room;
        this.room = STEP;
        this.sum = 0;
        if (this.filled === CHUNK) {
          this.port.postMessage(this.chunk);
          this.filled = 0;
        }
      }
      this.sum += x * left;
      this.room -= left;
    }
    return true;
  }
});
