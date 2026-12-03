"use strict";

window.StudioFlow = (() => {
  const definitions = {
    arian: {label: "Tilføj foto eller lyd", accept: ".jpg,.jpeg,.png,.webp,.wav,.mp3,.m4a,.flac,.ogg"},
    image: {label: "Tilføj referencebilleder", accept: ".jpg,.jpeg,.png,.webp"},
    video: {label: "Tilføj start- og slutbillede", accept: ".jpg,.jpeg,.png,.webp"},
    song: {label: "Tilføj musikreference", accept: ".wav,.mp3,.m4a,.flac,.ogg"},
  };
  const fields = new Map(Object.keys(definitions).map(kind => [kind, {references: [], busy: false}]));
  const containers = new Map();
  const inputPath = "/api/desktop/studio/input";
  const controls = {};
  let current = null;
  let choices = {};
  let api;

  function node(tag, className = "", copy = "") {
    const item = document.createElement(tag);
    if (className) item.className = className;
    if (copy) item.textContent = copy;
    return item;
  }

  function button(label, type = "subtle") {
    const item = node("button", "button " + type, label);
    item.type = "button";
    return item;
  }

  function loadReference(ref) {
    return api.request(inputPath + "/" + encodeURIComponent(ref.id), {binary: true});
  }

  function releaseOnRemoval(root, release) {
    const observer = new MutationObserver(() => {
      if (root.isConnected) return;
      observer.disconnect();
      release();
    });
    observer.observe(document.body, {childList: true, subtree: true});
  }

  function attachPreview(target, data, mime, label, replace = false) {
    if (!target.isConnected) return;
    const url = URL.createObjectURL(data);
    const item = media(mime, url, label);
    if (replace) target.replaceWith(item);
    else target.replaceChildren(item);
    releaseOnRemoval(item, () => {
      if (item instanceof HTMLMediaElement) item.pause();
      URL.revokeObjectURL(url);
    });
  }

  function wireChooser(container, key) {
    if (!container) return;
    const group = node("div", "studio-reference-drop");
    const dropTop = node("div", "studio-reference-heading");
    const label = node("span", "studio-reference-label");
    const chooser = button("Vælg filer", "secondary");
    const input = node("input");
    input.type = "file";
    input.multiple = true;
    input.hidden = true;
    const help = node("span", "muted studio-reference-help");
    const status = node("p", "muted studio-reference-status");
    status.setAttribute("role", "status");
    status.hidden = true;
    const previews = node("div", "studio-reference-grid");
    dropTop.append(label, chooser);
    group.append(dropTop, help, status, previews, input);
    container.append(group);
    containers.set(key, {group, label, chooser, input, help, status, previews});
    const active = () => key === "arian" ? "arian" : current;
    chooser.addEventListener("click", () => input.click());
    input.addEventListener("change", async () => {
      const files = Array.from(input.files || []);
      input.value = "";
      await addFiles(active(), files);
    });
    for (const eventName of ["dragenter", "dragover", "dragleave", "drop"]) {
      group.addEventListener(eventName, event => {
        event.preventDefault();
        event.stopPropagation();
        if (eventName === "dragenter" || eventName === "dragover") {
          group.dataset.dragging = "true";
          if (event.dataTransfer) event.dataTransfer.dropEffect = "copy";
        } else if (eventName === "drop" || !group.contains(event.relatedTarget)) {
          group.dataset.dragging = "false";
        }
        if (eventName === "drop") void addFiles(active(), Array.from(event.dataTransfer?.files || []));
      });
    }
  }

  function fileKind(file) {
    if (/\.(jpe?g|png|webp)$/i.test(file.name)) return "image";
    if (/\.(wav|mp3|m4a|flac|ogg)$/i.test(file.name)) return "audio";
    return null;
  }

  function containerFor(kind) {
    return containers.get(kind === "arian" ? kind : "studio");
  }

  function notify(kind, text) {
    const area = containerFor(kind);
    if (!area || kind !== "arian" && kind !== current) return;
    area.status.textContent = text;
    area.status.hidden = !text;
  }

  async function addFiles(kind, files) {
    const draft = fields.get(kind);
    if (!draft || draft.busy || !files.length) return;
    if (files.length + draft.references.length > 2) {
      notify(kind, "Vælg højst to referencefiler ad gangen.");
      return;
    }
    const expected = kind === "song" ? "audio" : kind === "arian"
      ? draft.references[0]?.kind || fileKind(files[0])
      : "image";
    if (!expected || files.some(file => fileKind(file) !== expected)) {
      notify(kind, "Vælg billeder eller lydklip, der passer til opgaven.");
      return;
    }
    if (files.some(file => !file.size || file.size > 28_000_000)) {
      notify(kind, "Hver reference må højst fylde 28 MB.");
      return;
    }
    draft.busy = true;
    paint(kind);
    notify(kind, "Gør referencefilerne klar på PC’en…");
    try {
      for (const file of files) {
        const query = new URLSearchParams({kind: expected, name: file.name});
        const entry = await api.request(inputPath + "?" + query, {body: file});
        if (!entry?.id) throw new Error("PC’en bekræftede ikke den valgte fil.");
        draft.references.push(entry);
      }
      if (kind === "song" && (draft.songMode === "new" || !draft.songMode)) draft.songMode = "inspiration";
      if (kind === "song" && draft.references.length === 2) draft.songMode = "remix";
      notify(kind, "");
    } catch (error) {
      notify(kind, error.message);
    } finally {
      draft.busy = false;
      paint(kind);
      api.onReferencesChanged?.(kind);
    }
  }

  function choice(label, options) {
    const field = node("label", "studio-option");
    const title = node("span", "", label);
    const select = node("select");
    for (const [value, text] of options) select.add(new Option(text, value));
    field.append(title, select);
    return {field, select};
  }

  function check(label) {
    const field = node("label", "studio-check");
    const input = node("input");
    input.type = "checkbox";
    field.append(input, node("span", "", label));
    return {field, input};
  }

  function initOptions(studio) {
    if (!studio) return;
    const options = node("div", "studio-options");
    const song = node("div", "studio-song-options");
    const mode = choice("Tilgang", [["new", "Ny sang"], ["inspiration", "Inspiration"], ["remix", "Remix"]]);
    const language = choice("Sangsprog", [["da", "Dansk"], ["en", "Engelsk"]]);
    const duration = node("label", "studio-option");
    const seconds = node("input");
    seconds.type = "number";
    seconds.min = "10";
    seconds.max = "180";
    seconds.value = "30";
    duration.append(node("span", "", "Sekunder"), seconds);
    const vocal = check("Behold originalens indspillede vokal");
    const instrumental = check("Kun instrumental");
    const preview = check("Lav en hurtig videoprøve");
    const lyricsField = node("details", "studio-lyrics");
    const lyrics = node("textarea");
    lyrics.maxLength = 6000;
    lyrics.rows = 3;
    lyrics.setAttribute("aria-label", "Sangtekst");
    lyricsField.append(node("summary", "", "Sangtekst"), lyrics);
    song.append(mode.field, duration, language.field, vocal.field, instrumental.field, lyricsField);
    options.append(song, preview.field);
    studio.append(options);
    Object.assign(controls, {song, mode: mode.select, language: language.select, seconds, vocal: vocal.input,
      vocalField: vocal.field, instrumental: instrumental.input, lyrics, preview: preview.input, previewField: preview.field});
    for (const [field, key] of [[controls.mode, "songMode"], [controls.language, "language"], [seconds, "seconds"],
      [controls.vocal, "preserveRecordedVocal"], [controls.instrumental, "instrumental"], [lyrics, "lyrics"],
      [controls.preview, "preview"]]) {
      field.addEventListener("input", () => {
        const draft = fields.get(current);
        if (!draft) return;
        draft[key] = field.type === "checkbox" ? field.checked : field.value;
        if (key === "songMode" || key === "instrumental" || key === "preserveRecordedVocal") paintOptions();
      });
    }
  }

  function paintOptions() {
    if (!controls.song) return;
    const draft = fields.get(current);
    controls.song.hidden = current !== "song";
    if (current === "song") {
      controls.mode.value = draft.songMode || "new";
      controls.language.value = draft.language || "da";
      controls.seconds.value = draft.seconds ?? "";
      controls.seconds.placeholder = draft.references[0] && draft.songMode === "remix"
        ? String(Math.min(30, Math.floor(draft.references[0].seconds || 30))) : "30";
      controls.vocalField.hidden = draft.songMode !== "remix" || !choices.songRecordedVocalRemix;
      controls.vocal.checked = Boolean(!controls.vocalField.hidden && draft.preserveRecordedVocal);
      controls.instrumental.disabled = controls.vocal.checked;
      controls.instrumental.checked = Boolean(!controls.vocal.checked && draft.instrumental);
      controls.lyrics.value = draft.lyrics || "";
    }
    const videoMode = document.getElementById("studio-mode")?.value;
    const previewReady = current === "video" && (choices.videoModes || []).some(mode =>
      mode.ready && mode.quickPreview && mode.photos === videoReferenceCount() && (!videoMode || mode.id === videoMode));
    controls.previewField.hidden = !previewReady;
    controls.preview.checked = Boolean(previewReady && draft?.preview);
  }

  function media(mime, src, label) {
    const type = mime.startsWith("image/") ? "img" : mime.startsWith("audio/") ? "audio" : "video";
    const value = node(type, "studio-preview-media");
    if (type === "img") value.alt = label;
    else {
      value.controls = true;
      value.preload = "metadata";
      value.setAttribute("aria-label", label);
    }
    value.src = src;
    return value;
  }

  function paint(kind) {
    const area = containerFor(kind);
    if (!area || kind !== "arian" && kind !== current) return;
    const draft = fields.get(kind);
    if (!draft) return;
    area.label.textContent = definitions[kind].label;
    area.help.textContent = kind === "arian" ? "Træk op til to billeder eller lydklip hertil." :
      kind === "song" ? "Træk en original eller stilreference hertil." :
      kind === "video" ? "Træk op til to fotos hertil. Videovalget følger antallet." : "Træk op til to billeder hertil.";
    area.input.accept = definitions[kind].accept;
    area.chooser.disabled = draft.busy || draft.references.length >= 2;
    area.group.setAttribute("aria-busy", String(draft.busy));
    const entries = draft.references.map((ref, index) => {
      const card = node("div", "studio-reference-card");
      const title = node("div", "studio-reference-name", ref.name);
      const heading = node("div", "studio-preview-header");
      const remove = button("Fjern");
      remove.setAttribute("aria-label", "Fjern " + ref.name + " fra opgaven");
      remove.disabled = draft.busy;
      remove.addEventListener("click", () => {
        draft.references = draft.references.filter(entry => entry.id !== ref.id);
        if (kind === "song" && !draft.references.length && draft.songMode !== "new") draft.songMode = "new";
        notify(kind, "");
        paint(kind);
        api.onReferencesChanged?.(kind);
      });
      heading.append(title, remove);
      card.append(heading);
      if (ref.kind === "image") {
        const preview = node("div", "studio-reference-picture");
        card.prepend(preview);
        void loadReference(ref).then(data => attachPreview(preview, data, ref.mime, "Reference " + (index + 1))).catch(error => {
          if (preview.isConnected) preview.textContent = error.message;
        });
      } else {
        const duration = node("small", "muted", Math.round(ref.seconds) + " sek.");
        const listen = button("Lyt til reference");
        listen.addEventListener("click", async () => {
          listen.disabled = true;
          try {
            attachPreview(listen, await loadReference(ref), ref.mime, "Reference " + (index + 1), true);
          } catch (error) {
            notify(kind, error.message);
            listen.disabled = false;
          }
        });
        card.append(duration, listen);
      }
      return card;
    });
    area.previews.replaceChildren(...entries);
    if (kind === current) paintOptions();
  }

  function init(transport) {
    if (api || !transport?.request) return;
    api = transport;
    const studio = document.getElementById("studio-media");
    wireChooser(studio, "studio");
    wireChooser(document.getElementById("arian-files"), "arian");
    initOptions(studio);
    document.getElementById("studio-mode")?.addEventListener("change", paintOptions);
    paint("arian");
    configure(null);
  }

  function configure(kind, capability = {}) {
    if (!api) return;
    const previous = current;
    choices = capability;
    current = ["image", "video", "song"].includes(kind) ? kind : null;
    const studio = document.getElementById("studio-media");
    if (studio) studio.hidden = !current;
    if (current !== previous) {
      notify(current, "");
      if (current) paint(current);
    }
    paintOptions();
  }

  function getFields(kind) {
    const draft = fields.get(kind);
    if (!draft) return {};
    if (draft.busy) throw new Error("Vent på, at referencefilerne er klar.");
    const references = draft.references.map(entry => entry.id);
    const values = references.length ? {references, referenceKind: draft.references[0].kind} : {};
    if (kind === "video" && controls.preview?.checked) return {...values, preview: true,
      mode: document.getElementById("studio-mode")?.value || choices.videoModes?.find(mode =>
        mode.photos === references.length && mode.ready && mode.quickPreview)?.id};
    if (kind !== "song") return values;
    const seconds = draft.seconds === undefined || draft.seconds === "" ? undefined : Number(draft.seconds);
    if (seconds !== undefined && (!Number.isInteger(seconds) || seconds < 10 || seconds > 180)) {
      throw new Error("Vælg en sanglængde mellem 10 og 180 hele sekunder.");
    }
    const songMode = draft.songMode || "new";
    if (songMode === "new" && references.length) {
      throw new Error("Vælg Inspiration eller Remix, når du bruger en lydfil.");
    }
    if (!references.length && songMode !== "new") throw new Error("Tilføj den musik, du vil bruge som reference.");
    if (songMode === "inspiration" && references.length !== 1) throw new Error("Inspiration bruger én reference. Vælg Remix for sang B.");
    if (songMode === "remix" && draft.references[0].seconds < 10) throw new Error("Originalen skal vare mindst 10 sekunder til remix.");
    if (songMode === "remix" && seconds !== undefined && seconds > draft.references[0].seconds + 0.1) {
      throw new Error("Vælg et remix, der højst varer lige så længe som originalen.");
    }
    if (draft.references[1] && (draft.references[1].seconds > 60 || draft.references[1].bytes > 12_000_000)) {
      throw new Error("Sang B må højst vare 60 sekunder og fylde 12 MB efter klargøring.");
    }
    return {...values, songMode, seconds, language: draft.language || "da",
      preserveRecordedVocal: Boolean(controls.vocal?.checked), instrumental: Boolean(controls.instrumental?.checked),
      lyrics: draft.lyrics || undefined};
  }

  function accept(kind, sentFields) {
    const key = kind === "assistant" ? "arian" : kind;
    const draft = fields.get(key);
    const sent = sentFields?.references;
    if (!draft || !Array.isArray(sent)) return;
    const remaining = draft.references.filter(ref => !sent.includes(ref.id));
    draft.references = remaining;
    if (key === "song" && !remaining.length) draft.songMode = "new";
    paint(key);
    api.onReferencesChanged?.(key);
  }

  async function restore(project) {
    if (!api || !fields.has(project?.kind)) return;
    const kind = project.kind;
    const recipe = project.request || project.recipe || project;
    const draft = fields.get(kind);
    if (draft.busy) throw new Error("Vent på den nuværende fil, før du åbner projektet.");
    const identity = Symbol();
    draft.restoring = identity;
    const supplied = Array.isArray(project.attachments)
      ? new Map(project.attachments.filter(item => item?.id).map(item => [item.id, item])) : null;
    const refs = await Promise.allSettled((Array.isArray(recipe.references) ? recipe.references : []).slice(0, 2).map(async item => {
      if (supplied) return supplied.get(item?.id || item);
      if (item?.id && item?.previewUrl) return item;
      return api.request(inputPath + "/" + encodeURIComponent(item) + "?meta=1");
    }));
    if (draft.restoring !== identity) return;
    draft.references = refs.filter(entry => entry.status === "fulfilled" && entry.value?.id).map(entry => entry.value);
    for (const key of ["songMode", "seconds", "language", "lyrics", "preserveRecordedVocal", "instrumental", "preview"]) {
      draft[key] = recipe[key];
    }
    paint(kind);
    if (draft.references.length < refs.length) notify(kind, "En tidligere reference er væk. Vælg filen igen, hvis du vil bruge den.");
    api.onReferencesChanged?.(kind, recipe.mode);
  }

  async function showResult(container, job, context) {
    if (!api) return false;
    const result = job.result || {};
    const refs = [result.references, job.references, context?.references, job.recipe?.references, job.request?.references]
      .find(entries => Array.isArray(entries) && entries.length);
    if (!Array.isArray(refs) || !refs.length || !result.url || !result.mime) return false;
    const get = typeof context === "function" ? context : api.request;
    const [available, output] = await Promise.all([Promise.allSettled(refs.slice(0, 2).map(async (item, index) => {
      const ref = typeof item === "string" ? await get(inputPath + "/" + encodeURIComponent(item) + "?meta=1") : item;
      if (!ref?.id || !ref.mime) throw new Error("Referencen mangler.");
      const title = job.kind === "video" ? (index ? "Slutbillede" : "Startbillede") :
        job.kind === "song" ? (index ? "Stilreference" : "Original") : "Reference " + (index + 1);
      return {data: ref, title, payload: await loadReference(ref)};
    })), get(result.url, {binary: true})]);
    if (!container.isConnected) return true;
    const outputUrl = URL.createObjectURL(output);
    const panel = node("div", "studio-comparison");
    const players = [];
    const sourceURLs = [];
    for (const entry of [...available.filter(source => source.status === "fulfilled").map(source => source.value),
      {data: result, title: "Resultat", url: outputUrl}]) {
      const cell = node("section", "studio-comparison-cell");
      const url = entry.url || URL.createObjectURL(entry.payload);
      if (!entry.url) sourceURLs.push(url);
      const player = media(entry.data.mime, url, entry.title);
      cell.append(node("h4", "", entry.title), player);
      if (player instanceof HTMLMediaElement) players.push(player);
      panel.append(cell);
    }
    for (const player of players) player.addEventListener("play", () => {
      for (const other of players) if (other !== player) other.pause();
    });
    const save = node("a", "button secondary", "Gem resultat");
    save.href = outputUrl;
    save.download = result.name || "FadedAI-resultat";
    const actions = node("div", "button-row");
    actions.append(save);
    if (job.kind === "song" && available[0]?.status === "fulfilled" && players.length >= 2 &&
        players[0].tagName === "AUDIO" && players.at(-1).tagName === "AUDIO") {
      const original = players[0];
      const rendered = players.at(-1);
      const switchSide = button("Skift A/B", "secondary");
      switchSide.setAttribute("aria-label", "Skift mellem original og resultat ved samme tidspunkt");
      switchSide.addEventListener("click", async () => {
        const [from, to] = !rendered.paused ? [rendered, original] : [original, rendered];
        const position = from.currentTime;
        from.pause();
        try {
          if (Number.isFinite(to.duration)) to.currentTime = Math.min(position, Math.max(0, to.duration - .01));
          await to.play();
        } catch {
          api.toast?.("Afspilningen kunne ikke skifte. Prøv den anden afspiller.");
        }
      });
      actions.prepend(switchSide);
    }
    const missing = available.some(source => source.status === "rejected");
    container.replaceChildren(panel, ...(missing ? [node("p", "muted", "En reference er ikke længere tilgængelig.")] : []), actions);
    releaseOnRemoval(panel, () => {
      for (const player of players) player.pause();
      for (const url of [outputUrl, ...sourceURLs]) URL.revokeObjectURL(url);
    });
    return true;
  }

  function videoReferenceCount() {
    return fields.get("video").references.length;
  }

  return {init, configure, assistantFields: () => getFields("arian"), studioFields: () => getFields(current),
    accept, restore, showResult, videoReferenceCount, refreshOptions: paintOptions};
})();
