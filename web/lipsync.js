// Copyright (C) 2026 David Dalcu and contributors. Part of super-real, AGPL-3.0 with a credit clause, see NOTICE.
// Optional: his mouth, brows and nods from a speech model instead of core/voice.zig. callable-lipsync (Apache-2.0,
// https://github.com/callabledev/callable-lipsync) hears the sound a moment before the user does. It comes from a CDN, and only when
// createLipsync is called.
import { beforeFrame, drawing, guide, listen, stopMicrophone } from './avatar.js';
import { Weights } from './weights.js';

const LIBRARY = 'https://cdn.jsdelivr.net/npm/callable-lipsync@0.9.0/js/web.js';
const SPEECH = 1, TURN = 2, TRAVEL = 5, CHEST = 8, WEIGHTS = 15; // indices into the guide

// The model's face: 100 numbers for the expression, then rotation vectors of the chest (at 100), the jaw (103) and the neck (106), about
// x, y and z, and at 115 how far the chest moves, in meters. The table wants the expression and the matrix of the jaw without its ones.
const input = new Float32Array(109);
function describe(face) {
  input.set(face.subarray(0, 100));
  const [x, y, z] = face.subarray(103, 106), a = Math.hypot(x, y, z), s = a ? Math.sin(a) / a : 1, t = a ? (1 - Math.cos(a)) / (a * a) : 0.5;
  input.set([-t * (y * y + z * z), t * x * y - s * z, t * x * z + s * y, t * x * y + s * z, -t * (x * x + z * z), t * y * z - s * x,
    t * x * z - s * y, t * y * z + s * x, -t * (x * x + y * y)], 100);
  return input;
}

// The sound goes into `input` and comes out of `output` `delay` seconds later, when his face is ready for it. show() is called before
// each frame with whether he is heard then, and whether he soon will be. While he is not, the lips follow core/voice.zig again, and the
// model rests. hush() is for speech that is cut off. `options` go to LipSyncNode: onprogress and onerror.
export async function createLipsync(audio, options) {
  const [{ LipSyncNode }, table] = await Promise.all([import(LIBRARY), fetch(new URL('lipsync.bin', import.meta.url)).then(response => {
    if (!response.ok) throw Error(`lipsync.bin: HTTP ${response.status}`);
    return response.arrayBuffer();
  })]);
  const lead = () => Math.min(0.3, 0.02 + drawing / 1000); // seconds from choosing a face until the screen shows it
  const weights = new Weights(new Float32Array(table)), node = await LipSyncNode.create(audio, { lead: lead(), ...options, start: false });
  let awake = false, leads = false;
  let body = 0, last = 0; // how much his head and chest take part: they come and go more gently than the mouth
  const show = (speaking, soon) => {
    const now = audio.currentTime;
    body += ((speaking ? 1 : 0) - body) * (1 - Math.exp((last - now) / 0.15));
    last = now;
    const active = speaking || body > 0.03;
    if (!awake && !active && !soon) node.lead = lead(); // it changes `delay`, so only in silence
    if (awake !== (active || soon)) {
      awake = !awake;
      if (awake) node.start().catch(options.onerror); else node.stop();
    }
    const face = active && node.running && node.frame();
    if (leads || face) guide[SPEECH] = face ? 1 : 0; // else somebody else may lead him
    leads = !!face;
    if (!face) return; // the core lets go of the last face gently
    // Small enough to stand for yaw, pitch and roll.
    for (const [to, from] of [[TURN, 106], [CHEST, 100]]) [guide[to + 1], guide[to], guide[to + 2]] = face.subarray(from, from + 3).map(v => body * v);
    for (let i = 0; i < 3; i++) guide[TRAVEL + i] = 1000 * body * face[115 + i];
    guide.set(weights.from(describe(face)), WEIGHTS);
  };
  return {
    show, input: node.input, output: node.output,
    get delay() { return node.delay; },
    hush() { body = 0; },
    stop() {
      node.dispose();
      if (leads) guide[SPEECH] = 0;
    },
  };
}

// The user's own voice from the microphone. Nothing holds that back, so his face comes `delay` seconds after it.
const LABEL = 'The same with finer lips';
document.querySelector('#mic').insertAdjacentHTML('afterend', `
<div class="line"><button aria-pressed="false" title="callable-lipsync, a speech model for the face, moves his brows and head too. He follows a third of a second behind you.">${LABEL} (18 MB)</button></div>
<small role="status" hidden></small>`);
const button = document.querySelector('#mic + .line button'), note = button.parentElement.nextElementSibling;
function complain(error) {
  note.textContent = error ? `This did not work: ${error.message.split('\n')[0]}.` : '';
  note.hidden = !error;
}
button.onclick = async () => {
  complain();
  complain(await listen(button, async (audio, sound) => {
    const loud = new AnalyserNode(audio), samples = new Float32Array(loud.fftSize);
    let heard = -Infinity, lips;
    lips = await createLipsync(audio, {
      playback: false,
      onprogress({ bytes, total }) { button.textContent = `Loading ${Math.floor(bytes / total * 100)}%`; },
      onerror(error) {
        if (!lips) return; // createLipsync fails with it
        stopMicrophone();
        complain(error);
      },
    });
    // In silence his mouth is his own again, for the moods.
    const follow = () => {
      loud.getFloatTimeDomainData(samples);
      if (samples.some(x => Math.abs(x) > 0.01)) heard = audio.currentTime;
      lips.show(audio.currentTime < heard + lips.delay + 0.3, true);
    };
    sound.connect(loud);
    sound.connect(lips.input);
    beforeFrame.add(follow);
    return () => {
      beforeFrame.delete(follow);
      lips.stop();
    };
  }));
  button.textContent = LABEL;
};
