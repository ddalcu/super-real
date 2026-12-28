#!/bin/sh
# Copies what https://ddalcu.github.io/mote/ publishes, unchanged. This copy: mote 8c166e965f0218644c8af1007fac568cc15e632e, published
# 2026-12-27 03:50 UTC. It is pinned because workers and audio worklets have to come from the page's own site, and so that a new
# version there cannot break him. Run again to update, note the new commit here, and test.
# web/lfm.js and kernels/webgpu/lfm3.wgsl are newer than that: they can read answers aloud in a given voice (`voice` and `pin` of
# loadLfm), start after example answers (`examples`), and multiply Q4_0 matrices 2 to 5 times as fast (q4Rows and q4Row). Run this
# only after mote has published them, or he loses his voice, answers late and repeats himself.
cd "$(dirname "$0")" && curl -fsS --create-dirs --remove-on-error \
  $(for f in web/lfm.js web/engine.js web/runtime.js web/mic.js web/mote.wasm kernels/webgpu/lfm3.wgsl kernels/webgpu/lfm3-subgroups.wgsl \
    kernels/webgpu/lfm3-workgroup.wgsl LICENSE LICENSE-APACHE-2.0 NOTICE; do echo "-o $f https://ddalcu.github.io/mote/$f"; done)
