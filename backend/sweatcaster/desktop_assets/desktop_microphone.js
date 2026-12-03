"use strict";

window.FadedMicrophoneCheck = (() => {
  let releasePrevious = () => {};
  function mount(bubble, onCall = () => false) {
    const box = document.createElement("section");
    const start = document.createElement("button");
    const status = document.createElement("p");
    const devices = document.createElement("select");
    const player = document.createElement("audio");
    const cancel = document.createElement("button");
    start.type = cancel.type = "button";
    start.className = "secondary";
    cancel.className = "subtle";
    start.textContent = "Optag en lydprøve · 4 sek.";
    cancel.textContent = "Fjern lydprøve";
    devices.setAttribute("aria-label", "Mikrofon til lydprøven");
    status.setAttribute("role", "status");
    devices.hidden = player.hidden = cancel.hidden = true;
    player.controls = true;
    box.append(devices, start, cancel, status, player);
    bubble.append(box);
    let active = null;
    let recordingURL = "";

    function clear() {
      const session = active;
      active = null;
      if (session) {
        clearTimeout(session.timer);
        clearInterval(session.meter);
        if (session.recorder?.state === "recording") session.recorder.stop();
        session.stream?.getTracks().forEach(track => track.stop());
        session.context?.close().catch(() => {});
        session.observer?.disconnect();
      }
      if (recordingURL) {
        player.pause();
        player.removeAttribute("src");
        player.load();
        URL.revokeObjectURL(recordingURL);
        recordingURL = "";
      }
      window.removeEventListener("pagehide", clear);
      document.removeEventListener("visibilitychange", visibility);
      cancel.hidden = player.hidden = true;
      start.disabled = devices.disabled = false;
      status.textContent = "";
    }

    function visibility() {
      if (document.hidden) clear();
    }
    cancel.onclick = clear;
    start.onclick = async () => {
      releasePrevious();
      clear();
      if (onCall()) {
        status.textContent = "Afslut først opkaldet med Arian, så lydprøven bliver optaget separat.";
        return;
      }
      releasePrevious = clear;
      const session = {};
      active = session;
      window.addEventListener("pagehide", clear, {once: true});
      document.addEventListener("visibilitychange", visibility);
      session.observer = new MutationObserver(() => {
        if (!box.isConnected || !box.getClientRects().length) clear();
      });
      session.observer.observe(document.body, {subtree: true, childList: true, attributes: true, attributeFilter: ["hidden", "class"]});
      start.disabled = devices.disabled = true;
      cancel.hidden = false;
      status.textContent = "Venter på adgang til den valgte mikrofon…";
      try {
        const selection = devices.value;
        const stream = await navigator.mediaDevices.getUserMedia({video: false, audio: selection ? {deviceId: {exact: selection}} : true});
        if (active !== session) {
          stream.getTracks().forEach(track => track.stop());
          return;
        }
        session.stream = stream;
        const available = await navigator.mediaDevices.enumerateDevices();
        if (active !== session) return;
        devices.replaceChildren(new Option("Windows’ standardindgang", ""));
        available.filter(device => device.kind === "audioinput").forEach((device, index) => {
          devices.add(new Option(device.label || "Mikrofon " + (index + 1), device.deviceId));
        });
        devices.value = selection;
        devices.hidden = false;
        const context = new AudioContext();
        session.context = context;
        await context.resume();
        if (active !== session) return;
        const meter = context.createAnalyser();
        context.createMediaStreamSource(stream).connect(meter);
        const samples = new Float32Array(meter.fftSize);
        let peak = 0;
        session.meter = setInterval(() => {
          if (onCall()) {
            clear();
            return;
          }
          meter.getFloatTimeDomainData(samples);
          let squares = 0;
          for (const sample of samples) squares += sample * sample;
          peak = Math.max(peak, Math.sqrt(squares / samples.length));
        }, 60);
        const recorder = new MediaRecorder(stream);
        const chunks = [];
        session.recorder = recorder;
        recorder.ondataavailable = event => { if (event.data.size) chunks.push(event.data); };
        recorder.onerror = () => {
          if (active !== session) return;
          clear();
          status.textContent = "Windows afbrød optagelsen. Prøv den valgte mikrofon igen.";
        };
        recorder.onstop = () => {
          if (active !== session) return;
          clear();
          if (!chunks.length) {
            status.textContent = "Optagelsen var tom. Prøv en anden mikrofon.";
            return;
          }
          const blob = new Blob(chunks, {type: recorder.mimeType});
          recordingURL = URL.createObjectURL(blob);
          player.src = recordingURL;
          player.hidden = cancel.hidden = false;
          status.textContent = peak > 0.006 ? "Der kom lyd ind. Afspil prøven for at høre den." :
            "Lydniveauet var meget lavt. Afspil prøven eller vælg en anden mikrofon.";
          window.addEventListener("pagehide", clear, {once: true});
          document.addEventListener("visibilitychange", visibility);
        };
        recorder.start();
        status.textContent = "Optager lokalt. Sig noget i de næste fire sekunder.";
        session.timer = setTimeout(() => { if (recorder.state === "recording") recorder.stop(); }, 4000);
      } catch (error) {
        if (active !== session) return;
        clear();
        status.textContent = error?.name === "NotAllowedError" ? "Mikrofonadgangen blev afvist. Tillad den i browseren og i Windows." :
          "Mikrofonen kunne ikke optage. Tjek den valgte lydindgang og prøv igen.";
      }
    };
    if (!navigator.mediaDevices?.getUserMedia || typeof MediaRecorder !== "function" || typeof AudioContext !== "function") {
      start.disabled = true;
      status.textContent = "Lydprøven kræver mikrofonadgang i en understøttet browser. Du kan også teste i Windows’ lydindstillinger.";
    }
  }
  return {mount};
})();
