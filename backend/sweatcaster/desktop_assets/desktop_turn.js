"use strict";

window.FadedCallTurn = (() => {
  function wav(frames) {
    const bytes = frames.reduce((total, frame) => total + frame.byteLength, 0);
    const header = new DataView(new ArrayBuffer(44));
    const tag = (offset, value) => [...value].forEach((ch, index) => header.setUint8(offset + index, ch.charCodeAt(0)));
    tag(0, "RIFF"); header.setUint32(4, bytes + 36, true); tag(8, "WAVE"); tag(12, "fmt ");
    header.setUint32(16, 16, true); header.setUint16(20, 1, true); header.setUint16(22, 1, true);
    header.setUint32(24, 16000, true); header.setUint32(28, 32000, true);
    header.setUint16(32, 2, true); header.setUint16(34, 16, true);
    tag(36, "data"); header.setUint32(40, bytes, true);
    return new Blob([header.buffer, ...frames], {type: "audio/wav"});
  }

  function detector(hooks) {
    const frames = [];
    let active = true;
    let heard = false;
    let onset = 0;
    let idle = 0;
    let quiet = 0;
    let revision = 0;
    let classified = false;
    let completed = false;
    let modelUnavailable = false;
    let noise = 0.003;
    let wasSpeaking = false;
    return {
      stop() { active = false; },
      recording() { return heard; },
      audio() { return frames.length ? wav(frames) : null; },
      feed(frame) {
        if (!active) return;
        const speaking = hooks.speaking();
        if (!speaking && wasSpeaking && !heard) {
          frames.length = 0;
          onset = 0;
          idle = 0;
        }
        wasSpeaking = speaking;
        if (speaking && !hooks.canInterrupt()) {
          frames.length = 0;
          return;
        }
        let energy = 0;
        for (const sample of frame) energy += sample * sample;
        const rms = Math.sqrt(energy / frame.length) / 32768;
        const loud = rms > Math.max(speaking ? 0.032 : 0.012, noise * (speaking ? 3.5 : 2.5));
        if (!heard && !loud && !speaking) noise = 0.96 * noise + 0.04 * Math.min(rms, 0.025);
        if (!heard && frames.length >= 10) frames.shift();
        frames.push(frame);
        if (loud) {
          onset++;
          quiet = 0;
          classified = false;
          completed = false;
          revision++;
          if (!heard && onset >= (speaking ? 7 : 2)) {
            heard = true;
            if (speaking) hooks.interrupt();
            hooks.listening();
          }
        } else {
          onset = 0;
          quiet++;
        }
        if (!heard) {
          idle++;
          if (!speaking && !onset && idle >= 20 && hooks.update()) return;
          if (!speaking && idle >= 750) hooks.finished(false);
          return;
        }
        // Even a confident acoustic guess should allow a natural breath or a restart.
        if (frames.length >= 750 || (completed && quiet >= 25) || quiet >= (modelUnavailable ? 39 : 65)) {
          hooks.finished(true);
          return;
        }
        if (!classified && !modelUnavailable && quiet >= 12) {
          classified = true;
          const current = revision;
          // 200 * 40 ms = eight seconds of signed 16-bit mono audio.
          const tail = new Blob(frames.slice(-200), {type: "application/octet-stream"});
          hooks.classify(tail).then(result => {
            if (!active) return;
            if (!result?.available) modelUnavailable = true;
            if (revision === current && result?.complete) {
              completed = true;
              if (quiet >= 25) hooks.finished(true);
            }
          }).catch(() => { modelUnavailable = true; });
        }
      }
    };
  }

  async function connect(context, stream, turn) {
    if (context.sampleRate !== 16000) throw new Error("16 kHz utilgængelig");
    await context.audioWorklet.addModule("/assets/desktop_turn_worklet.js");
    const input = context.createMediaStreamSource(stream);
    const node = new AudioWorkletNode(context, "faded-call-pcm");
    node.port.onmessage = event => turn.feed(event.data);
    input.connect(node);
    node.connect(context.destination); // The worklet leaves its output silent.
    await context.resume();
  }
  return {detector, connect};
})();
