// Copyright (C) 2026 David Dalcu and contributors. Part of super-real, AGPL-3.0 with a credit clause, see NOTICE.
// He follows the user's face in the camera, like a mirror. face/worker.js reads the pictures; here the camera is opened after a click, and
// what it finds goes to the core as its guide (see ENGINE.md).
import { beforeFrame, conversation, guide, stopMicrophone } from './avatar.js';

const LOAD = 33359088; // bytes of the face model, most of what is loaded
const EASE = 28; // ms in which he covers most of the way to the newest face, at least: when pictures come less often it takes longer
const HOLD = 200; // ms after the face was lost until he moves by himself again
const STALL = 1500; // the same after the last picture, when the camera sends no more
const WHOLE = 0, TURN = 2, TRAVEL = 5, LOOK = 11, SHUT = 13, WEIGHTS = 15; // indices into the guide

const section = document.querySelector('#follow');
section.innerHTML = `
<button class="wide" aria-pressed="false">Follow my face</button>
<video class="wide" muted playsinline hidden aria-label="Your camera"></video>
<button class="wide" hidden>Look straight ahead, then press</button>
<small><span role="status"></span> The pictures never leave this device. Face model: <a href="https://github.com/google/GNM" target="_blank" rel="noreferrer">GNM</a> by Google.</small>`;
const moods = document.querySelector('#moods'), lips = document.querySelector('#mic').parentElement; // all his face is the user's while he follows
const [toggle, video, recenter, terms] = section.children, status = terms.firstChild;
const say = text => { if (status.textContent !== text) status.textContent = text; };
const IDLE = 'Loads 36 MB once.';
say(IDLE);

let session; // { stream, worker }, while the camera is open or opening
let face, lost = 0; // the newest one, and when pictures without one began, while they last
let gap = 100, last = 0; // ms between pictures, smoothed, and when the last one was done

// A long way bends off softly toward `most`.
const soft = (x, most) => most * Math.tanh(x / most);
let eased = 0; // when he was last moved
function pose(now) {
  const dt = Math.min(100, now - eased), near = ms => 1 - Math.exp(-dt / ms);
  eased = now;
  guide[WHOLE] = face && (!lost || now - lost < HOLD) && now - last < STALL ? 1 : 0; // the core blends it in and out
  if (!face) return;
  const { turn, travel, look, shut, weights, rested } = face, k = near(Math.max(EASE, gap / 2));
  const to = (i, v, part = k) => { guide[i] += (v - guide[i]) * part; };
  turn.forEach((v, i) => to(TURN + i, soft(v, [1.1, 0.7, 0.6][i])));
  travel.forEach((v, i) => to(TRAVEL + i, soft(v, [70, 35, 90][i])));
  look.forEach((v, i) => to(LOOK + i, v));
  // Until the face at rest is known, it is the shape of the face and not what it does.
  shut.forEach((v, i) => to(SHUT + i, rested ? v : 0, near(12)));
  weights.forEach((v, i) => to(WEIGHTS + i, rested ? v : 0));
}

function stop(text = IDLE) {
  session?.stream?.getTracks().forEach(track => track.stop());
  session?.worker?.terminate();
  session = face = undefined;
  lost = 0;
  beforeFrame.delete(pose);
  guide[WHOLE] = 0;
  moods.inert = lips.inert = false;
  video.srcObject = null;
  video.hidden = recenter.hidden = true;
  toggle.setAttribute('aria-pressed', false);
  toggle.textContent = 'Follow my face';
  say(text);
}

async function start() {
  const mine = session = {};
  last = 0;
  const current = () => session === mine;
  let step = 'The camera could not be used';
  toggle.setAttribute('aria-pressed', true);
  toggle.textContent = 'Stop';
  say('Waiting for the camera.');
  try {
    mine.stream = await navigator.mediaDevices.getUserMedia({ video: { facingMode: 'user', width: { ideal: 640 }, height: { ideal: 480 }, frameRate: { ideal: 60 } } });
    if (!current()) return mine.stream.getTracks().forEach(track => track.stop());
    mine.stream.getVideoTracks()[0].onended = () => { if (current()) stop('The camera was closed.'); };
    video.srcObject = mine.stream;
    video.hidden = false;
    await video.play();
    say('Loading.');
    step = 'The face model could not start';
    const worker = mine.worker = new Worker(new URL('face/worker.js', import.meta.url));
    const ready = new Promise((resolve, reject) => {
      let loaded = 0;
      worker.onerror = event => reject(Error(event.message || 'the face model could not start'));
      worker.onmessage = ({ data }) => {
        if (data.loaded) say(`Loading, ${Math.min(100, Math.floor(100 * (loaded += data.loaded) / LOAD))}%.`);
        if (data.ready) resolve(data.onGpu);
        if (data.error) reject(Error(data.error));
      };
    });
    worker.postMessage({ start: true });
    const onGpu = await ready;
    if (!current()) return;
    recenter.hidden = false;
    guide.fill(0); // nothing of whoever led him before
    beforeFrame.add(pose);
    stopMicrophone?.();
    moods.inert = lips.inert = true;
    say('Looking for your face.');

    // One picture at a time, always the newest. Straight from the camera where the browser can: a picture taken from the video element may
    // have to come back from the graphics card, which takes longer than finding the face in it.
    const track = mine.stream.getVideoTracks()[0];
    const camera = globalThis.MediaStreamTrackProcessor && new MediaStreamTrackProcessor({ track, maxBufferSize: 1 }).readable.getReader();
    const shown = () => new Promise(resolve => { video.requestVideoFrameCallback ? video.requestVideoFrameCallback(resolve) : requestAnimationFrame(resolve); });
    const next = async () => {
      const frame = camera ? (await camera.read()).value : await shown().then(() => createImageBitmap(video));
      if (current() && frame) worker.postMessage({ frame }, [frame]); else frame?.close();
    };
    const failed = error => { if (current()) stop(`Stopped: ${error.message}.`); };
    worker.onerror = event => stop(`Stopped: ${event.message}.`);
    worker.onmessage = ({ data }) => {
      if (data.error) return stop(`Stopped: ${data.error}.`);
      if (!('took' in data)) return;
      const now = performance.now();
      if (last) gap += (Math.min(1000, now - last) - gap) * 0.1;
      last = now;
      if (data.face) {
        face = data.face;
        lost = 0;
      } else lost ||= now;
      if (!face || lost) say('Looking for your face.');
      else if (!face.rested) say('Look straight ahead with a relaxed face.');
      else say(`Following${onGpu ? '' : ' without the graphics card'}.`);
      next().catch(failed);
    };
    next().catch(failed);
  } catch (error) {
    if (current()) stop(!mine.stream && error.name === 'NotAllowedError' ? 'The camera was not allowed.' : `${step}: ${error.message}.`);
  }
}

toggle.onclick = () => session ? stop() : start();
recenter.onclick = () => session.worker.postMessage({ center: true });
document.addEventListener('visibilitychange', () => { if (document.hidden && session) stop(); });
// In a conversation his face is his own, and the language model needs the graphics card.
setInterval(() => {
  const { active } = conversation, gone = lips.hidden; // when the graphics card is
  if ((active || gone) === toggle.disabled) return;
  if (session) stop();
  toggle.disabled = active || gone;
  say(active ? 'Not during a conversation. Reload the page to end it.' : IDLE);
}, 500);
