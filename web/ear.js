// Copyright (C) 2026 David Dalcu. Part of super-real, AGPL-3.0 with a credit clause, see NOTICE.
// Hears when the user speaks, from 16 kHz microphone chunks. Rules and numbers are those of mote's web/voice.js, which is a whole page
// and cannot be imported.
const RATE = 16000, PAUSE = 0.72 * RATE, TAIL = 0.16 * RATE;

// Calls begin() when speech starts, sound(chunk) for everything worth hearing, starting a third of a second earlier, and end(seconds).
export function createEar({ isEcho, begin, sound, end }) {
  let lead = [], voiced = 0, floor, turn;
  return data => {
    let energy = 0;
    for (let i = 0; i < data.length; i++) energy += data[i] * data[i];
    const db = 10 * Math.log10(Math.max(1e-10, energy / data.length));
    if (!turn) {
      lead.push(data);
      if (lead.length > 10) lead.shift();
      floor ??= Math.min(-46, Math.max(-70, db));
      const active = db > Math.max(-48, floor + 10);
      if (!active) floor += (Math.max(-70, db) - floor) * (db < floor ? 0.2 : 0.03);
      voiced = active && !isEcho(data) ? voiced + data.length : 0;
      if (voiced < 0.096 * RATE) return;
      turn = { chunks: lead, sent: 0, peak: db, lastVoice: lead.length };
      lead = [];
      voiced = 0;
      begin();
    } else {
      turn.chunks.push(data);
      if (db > Math.max(-54, floor + 6, Math.min(-36, turn.peak - 20))) {
        turn.peak = Math.max(db, turn.peak - 0.15);
        turn.lastVoice = turn.chunks.length;
      }
    }
    // Holds back only the quiet tail. If speech resumes, what lies between follows in order.
    const through = Math.min(turn.chunks.length, turn.lastVoice + Math.ceil(TAIL / data.length));
    while (turn.sent < through) sound(turn.chunks[turn.sent++]);
    if ((turn.chunks.length - turn.lastVoice) * data.length < PAUSE) return;
    const seconds = turn.sent * data.length / RATE;
    turn = undefined;
    end(seconds);
  };
}

// Echo cancellation in the browser does the main work. This also catches a delayed, weaker copy of his own voice, before he interrupts
// himself: it compares 128 points of the chunk with what he said in the last half second. `said` takes that, at 16 kHz.
export function createEchoTest() {
  const own = new Float32Array(RATE / 2); // the newest last
  let gain; // of the speakers into the microphone, squared
  return {
    said(chunk) {
      own.copyWithin(0, chunk.length);
      own.set(chunk, own.length - chunk.length);
    },
    isEcho(data) {
      let power = 0;
      for (let i = 0; i < data.length; i += 4) power += data[i] * data[i];
      let match = false;
      for (let at = own.length - data.length; at >= 0; at -= 2) {
        let dot = 0, loudness = 0;
        for (let i = 0; i < data.length; i += 4) {
          const x = own[at + i];
          dot += x * data[i];
          loudness += x * x;
        }
        // Similar vowels of the user can correlate too, but are often much louder than what the near-identical ones have shown.
        if (dot * dot > 0.9 * loudness * power) {
          gain = power / loudness;
          return true;
        }
        if (dot * dot > 0.3 * loudness * power && (!gain || power <= 4 * gain * loudness)) match = true;
      }
      return match;
    },
  };
}
