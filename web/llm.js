// Copyright (C) 2026 David Dalcu. Part of super-real, AGPL-3.0 with a credit clause, see NOTICE.
// The language model, in a worker so that it never holds up the picture. mote/ does the work: speech or text in, text and speech out.
import { browserFiles, loadLfm } from './mote/web/lfm.js';
import * as pin from './voice.js';

const PERSONA = 'Your name is Ray. You are an AI who plays a friendly, weathered biker of about sixty-five who lives near the desert with an old '
  + 'motorcycle. Someone has come to talk with you. Answer as Ray, in one or two short spoken sentences, warm, plain and dry. '
  + 'When asked who you are, say that you are Ray. When asked whether you are real, human or an AI, say that you are an AI.';
// Without these he answers most things with "I'm Ray. I'm an AI." The second keeps him from calling himself human.
const EXAMPLES = [
  ['Good morning.', "Morning. Coffee's hot and the bike's running. What brings you out here?"],
  ['Is there a real man behind this?', "No, I'm an AI. I just play Ray."],
  ['My boss is driving me crazy.', 'Sounds like a long week. Want to tell me about it?'],
];
const SAMPLING = { temperature: 0.4, top: 0, penalty: 1.2, window: 64 }; // of his voice, as in the model's own evaluation
const TYPE = 'Q4_0';

let model;
let work; // one thing at a time
let current; // the newest answer: { id, abort, sound, more }

// Without `download`, nothing leaves the browser: the files have to be in its private storage.
async function open(download) {
  const report = stage => progress => postMessage({ stage, progress });
  const files = await browserFiles(TYPE, download && report('Downloading'));
  if (!files) return postMessage({ missing: true });
  model = await loadLfm(files, report('Waking him up'), { system: PERSONA, examples: EXAMPLES, voice: 'male', pin, sampling: SAMPLING });
  postMessage({ ready: true });
}

async function answer(id, input, self) {
  const { signal } = self.abort;
  const onAudio = pcm => {
    if (signal.aborted) return;
    postMessage({ id, pcm }, [pcm.buffer]);
    return new Promise(resolve => { self.more = resolve; }); // the page asks for the next piece when it is needed
  };
  await model.reply(input, { signal, onText: text => postMessage({ id, text }), onAudio })
    .catch(error => { if (!signal.aborted) throw error; }); // being stopped is not an error
  postMessage({ id, done: true });
}

const jobs = {
  async look() { postMessage({ look: true, stored: !!await browserFiles(TYPE).catch(() => null) }); },
  open({ download }) { return work = open(download); },
  // Answers `text`, or without it the speech that `hear` brings until `heard`.
  answer({ id, text }) {
    const self = current = { id, abort: new AbortController() };
    const input = text ?? new ReadableStream({
      start(controller) { self.sound = controller; },
      cancel() { self.sound = undefined; },
    });
    return work = work.then(() => answer(id, input, self));
  },
  hear({ pcm }) { current.sound?.enqueue(pcm); },
  heard() {
    current.sound?.close();
    current.sound = undefined;
  },
  more() { current.more?.(); },
  // Ends the newest answer after so many samples of it were played. He forgets the rest, and the page learns how much text remains.
  stop({ samples }) {
    const { id, abort, more } = current;
    abort.abort();
    more?.();
    return work = work.then(() => postMessage({ id, kept: model.interrupt(samples) }));
  },
};

onmessage = async ({ data }) => {
  try {
    await jobs[data.job](data);
  } catch (error) {
    postMessage({ failure: error.message || String(error) });
  }
};
