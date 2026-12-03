// Group 16 kHz microphone samples into 40 ms frames, keeping the audio thread light.
class FadedCallPCM extends AudioWorkletProcessor {
  constructor() {
    super();
    this.frame = new Int16Array(640);
    this.used = 0;
  }
  process(inputs) {
    const channel = inputs[0]?.[0];
    if (!channel) return true;
    for (const sample of channel) {
      this.frame[this.used++] = Math.round(Math.max(-1, Math.min(1, sample)) * 32767);
      if (this.used === this.frame.length) {
        this.port.postMessage(this.frame, [this.frame.buffer]);
        this.frame = new Int16Array(640);
        this.used = 0;
      }
    }
    return true;
  }
}
registerProcessor("faded-call-pcm", FadedCallPCM);
