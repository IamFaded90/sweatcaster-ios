"use strict";

const $ = id => document.getElementById(id);
const apiRoot = "/api/desktop";
const session = document.querySelector('meta[name="faded-session"]')?.content;
let chatSession = crypto.randomUUID();
let work;
const installedStates = new Set(["installed", "loaded", "verified", "ready", "selected"]);
const terminalStates = new Set(["ready", "done", "complete", "completed", "succeeded", "failed", "error", "cancelled", "stopped", "needsInput"]);
const isChat = kind => kind === "chat" || kind === "private";
const available = value => value !== null && value !== undefined;
const asArray = value => Array.isArray(value) ? value : [];
const state = {
  page: "overview",
  status: null,
  catalog: null,
  jobs: new Map(),
  pendingChat: new Map(),
  retiredJobs: new Set(),
  retiredChatJobs: new Set(),
  chatRevision: {chat: 0, private: 0},
  chatJobs: {chat: new Set(), private: new Set()},
  chat: {chat: [], private: []},
  jobLimits: new Map(),
  repair: [],
  ci: null,
  ciJob: null,
  callJobs: new Map(),
  callUpdates: new Map(),
  busy: new Set(),
  voiceCatalog: null,
  voiceError: "",
  voiceScope: "default",
  voiceChoices: readVoiceChoices(),
  call: false,
  callEpoch: 0,
  capture: null,
  playback: null,
  speech: null,
  voicePaused: false,
  voicePending: false,
  studioArian: false,
  projects: [],
  projectApprovals: [],
  projectsLimit: 5,
  projectsOffset: 0,
  projectsNotice: "",
  projectsStamp: "",
  currentProject: null,
  timer: null,
};

const pages = {
  overview: ["Hovedkvarter"],
  pc: ["PC-center"],
  voices: ["Stemmer"],
  models: ["Modelcenter"],
  repair: ["Arian"],
  builds: ["GitHub-builds"],
  chat: ["Agenter og chat", "Skriv til en agent på denne PC.", "Besked", "Send besked"],
  private: ["Privat chat", "En lokal session på denne PC.", "Besked", "Send besked"],
  image: ["Billedstudie", "Skab et billede med din billedmotor.", "Beskriv billedet", "Skab billede"],
  video: ["Videostudie", "Gør din idé til et videoklip på denne PC.", "Beskriv motiv og bevægelse", "Skab video"],
  song: ["Sangstudie", "Skab musik med din PC’s sangmotor.", "Beskriv genre, stemning og vokal", "Skab sang"],
};
const labels = {
  ready: ["Klar", "green"], verified: ["Afprøvet", "green"], selected: ["Valgt", "green"],
  healthy: ["Klar", "green"], online: ["Forbundet", "green"], connected: ["Forbundet", "green"],
  installed: ["På denne PC", "green"], loaded: ["Indlæst", "green"], complete: ["Færdig", "green"],
  completed: ["Færdig", "green"], done: ["Færdig", "green"], succeeded: ["Færdig", "green"],
  available: ["Kan hentes", "sky"], busy: ["I brug", "sky"], running: ["Arbejder", "sky"], working: ["Arbejder", "sky"],
  approval: ["Til godkendelse", "yellow"], paused: ["På pause", "idle"], waiting: ["Afventer værktøj", "sky"],
  starting: ["Starter", "sky"], queued: ["I kø", "sky"], downloading: ["Henter", "sky"],
  offline: ["Stoppet", "idle"], stopped: ["Stoppet", "idle"], cancelled: ["Afbrudt", "idle"],
  interrupted: ["Afbrudt", "idle"],
  failed: ["Fejl", "red"], error: ["Fejl", "red"], gpuError: ["GPU-fejl", "red"],
  unresponsive: ["Svarer langsomt", "yellow"], missing: ["Mangler", "yellow"], needsInput: ["Kræver hjælp", "yellow"],
  needsSetup: ["Kræver opsætning", "yellow"], needsRepair: ["Kræver hjælp", "yellow"], unknown: ["Ukendt", "idle"],
};
const fitLabels = {
  fit: "Passer til din PC", fits: "Passer til din PC", good: "Passer til din PC", recommended: "Passer til din PC", likely: "Passer sandsynligvis",
  limited: "Kan blive langsom", possible: "Kan blive langsom", tight: "Kræver mere ledig hukommelse",
  blocked: "Kræver mere kapacitet", notFit: "Kræver mere kapacitet", insufficient: "Kræver mere kapacitet", noFit: "Kræver mere kapacitet",
  unknown: "Ikke afprøvet på din PC",
};
const engineRoutes = {
  ollama: "chat", chat: "chat", private: "private", comfyui: "image", comfy: "image", image: "image",
  video: "video", wan: "video", vace: "video", song: "song", music: "song", "ace-step": "song",
  voice: "voices", piper: "voices", roest: "voices", kokoro: "voices",
};
const engineIcons = {chat: "◫", private: "◇", image: "▧", video: "▷", song: "♫", voices: "◖"};
const mediaFlow = globalThis.StudioFlow;
let liveWindow;
let companion, agenda, cases;

function elem(name, className = "", value = "") {
  const element = document.createElement(name);
  if (className) element.className = className;
  if (value) element.textContent = value;
  return element;
}

function button(label, type, fn) {
  const value = elem("button", "button " + type, label);
  value.type = "button";
  value.addEventListener("click", fn);
  return value;
}

function link(label, target, type = "subtle") {
  const value = elem("a", "button " + type, label);
  value.href = target;
  return value;
}

async function request(path, {body, binary = false, method = body === undefined ? "GET" : "POST", signal} = {}) {
  const url = new URL(path, location.origin);
  if (url.origin !== location.origin) throw new Error("Resultatet er uden for denne PC-app.");
  const headers = session ? {"X-Faded-Session": session} : {};
  const form = body instanceof FormData;
  const file = body instanceof Blob;
  if (body !== undefined && !form) headers["Content-Type"] = file ? "application/octet-stream" : "application/json";
  const response = await fetch(url, {headers, method, body: body === undefined || form || file ? body : JSON.stringify(body), signal, cache: "no-store"});
  if (response.ok && binary) return response.blob();
  const data = await response.json().catch(() => null);
  if (!response.ok || data?.error) {
    const message = data?.error?.message || data?.detail?.message || data?.message || data?.detail || data?.error;
    throw new Error(typeof message === "string" ? message : "FadedAI kunne ikke udføre handlingen (" + response.status + ").");
  }
  if (data === null) throw new Error("FadedAI returnerede et uventet svar.");
  return data;
}

function toast(message) {
  const item = $("toast");
  item.textContent = message;
  item.hidden = false;
  clearTimeout(state.timer);
  state.timer = setTimeout(() => { item.hidden = true; }, 5400);
}

function labeledState(value) {
  return labels[value] || (value ? [value, "idle"] : labels.unknown);
}

function signal(tone) {
  const dot = elem("span", "signal");
  dot.dataset.tone = tone;
  dot.setAttribute("aria-hidden", "true");
  return dot;
}

function setTag(node, value, override) {
  const [label, tone] = labeledState(value);
  node.replaceChildren(signal(tone), document.createTextNode(override || label));
  return node;
}

function tag(value, override) {
  return setTag(elem("span", "tag"), value, override);
}

function bytes(value, unit = 1) {
  if (!available(value) || !Number.isFinite(Number(value))) return "–";
  const mib = Number(value) * unit / 1048576;
  if (mib < 1024) return new Intl.NumberFormat("da-DK", {maximumFractionDigits: 0}).format(mib) + " MB";
  return new Intl.NumberFormat("da-DK", {maximumFractionDigits: 1}).format(mib / 1024) + " GB";
}

function metric(label, count, value) {
  const item = elem("dl", "metric");
  item.append(elem("dt", "", label), elem("dd", "", count));
  if (Number.isFinite(value)) {
    const progress = elem("progress");
    progress.setAttribute("aria-label", label);
    progress.max = 100;
    progress.value = Math.max(0, Math.min(100, value));
    item.append(progress);
  }
  return item;
}

function paintHardware(node, hardware, compact = false) {
  const metrics = [];
  const gpus = asArray(hardware?.gpus);
  if (hardware?.memoryTotal) {
    const used = hardware.memoryUsed;
    const copy = available(used) ? bytes(used) + " / " + bytes(hardware.memoryTotal) : bytes(hardware.memoryTotal);
    metrics.push(metric("RAM", copy, available(used) ? used / hardware.memoryTotal * 100 : null));
  }
  for (const gpu of (compact ? gpus.slice(0, 1) : gpus)) {
    const copy = available(gpu.usedMiB) ? bytes(gpu.usedMiB, 1048576) + " / " + bytes(gpu.totalMiB, 1048576) : bytes(gpu.totalMiB, 1048576);
    metrics.push(metric(compact ? "Grafikhukommelse" : gpu.name || "Grafikhukommelse", copy, gpu.totalMiB && available(gpu.usedMiB) ? gpu.usedMiB / gpu.totalMiB * 100 : null));
  }
  if (available(hardware?.diskFree)) metrics.push(metric("Ledig plads", bytes(hardware.diskFree)));
  if (available(hardware?.cpuPercent)) metrics.push(metric("Processor", hardware.cpuPercent + " %", hardware.cpuPercent));
  node.replaceChildren(...(metrics.length ? metrics : [elem("p", "muted", "Ressourcetal er ikke tilgængelige lige nu.")]));
}

function paintDevices(devices) {
  const node = $("overview-device");
  if (!Array.isArray(devices)) {
    node.replaceChildren(elem("p", "muted", "iPhone-status er ikke tilgængelig."));
    return;
  }
  if (!devices.length) {
    node.replaceChildren(elem("p", "muted", "Ingen iPhone-forbindelse registreret."));
    return;
  }
  node.replaceChildren(...devices.map(device => {
    const row = elem("p");
    const [label, tone] = labeledState(device.state);
    row.append(signal(tone), document.createTextNode((device.name || "iPhone") + " · " + (device.detail || label)));
    return row;
  }));
}

function routeFor(engine) {
  return engineRoutes[String(engine || "").toLowerCase()] || "models";
}

function paintEngines(engines) {
  const node = $("overview-engines");
  const cards = asArray(engines).map(engine => {
    const target = routeFor(engine.id);
    const card = elem("a", "surface engine-card");
    card.href = "#" + target;
    const icon = elem("span", "tile-icon " + ({image:"purple", video:"sky", song:"amber"}[target] || ""), engineIcons[target] || "▣");
    icon.setAttribute("aria-hidden", "true");
    const detail = engine.detail || labeledState(engine.state)[0];
    const queue = Number.isInteger(engine.queue) && engine.queue > 0 ? (engine.queue === 1 ? "1 opgave i køen" : engine.queue + " opgaver i køen") : "";
    card.append(icon, elem("h3", "", engine.name || engine.title || pages[target][0]), elem("p", "", [detail, queue].filter(Boolean).join(" · ")), tag(engine.state));
    return card;
  });
  node.replaceChildren(...(cards.length ? cards : [elem("p", "empty", "Start FadedAI for at hente motorernes status.")]));
}

function paintStatus() {
  const status = state.status || {};
  const startup = status.startup || {};
  const starting = ["starting", "repairing"].includes(startup.state);
  const stopping = startup.state === "stopping";
  const transition = starting || stopping;
  const power = $("power");
  power.disabled = !state.status || transition || state.busy.has("startup");
  power.setAttribute("aria-pressed", String(Boolean(status.backendOnline)));
  $("power-label").textContent = stopping ? "Slukker…" : starting ? "Starter…" : status.backendOnline ? "Sluk FadedAI" : "Tænd FadedAI";
  const serverLabel = stopping ? "Stopper PC-server" : starting ? "Starter PC-server" :
    status.backendOnline ? "PC-server forbundet" : "PC-server stoppet";
  setTag($("backend-status"), transition ? "starting" : status.backendOnline ? "online" : "offline", serverLabel);
  $("side-status").textContent = status.backendOnline ? "Denne PC er forbundet" : "PC-serveren er stoppet";
  $("side-signal").dataset.tone = status.backendOnline ? "green" : "idle";
  $("helper-status").textContent = startup.detail || (status.backendOnline ? "FadedAI kører." : "Brug Start eller Reparér FadedAI for at få forbindelsen tilbage.");
  $("windows-status").textContent = status.windowsAvailable ? "Vælg det vindue, FadedAI må bruge, og følg opgaven undervejs." : "Windows-styring er ikke tilgængelig lige nu.";
  $("load-windows").disabled = !status.windowsAvailable || state.busy.has("windows");
  $("start-window").disabled = !status.windowsAvailable || state.busy.has("startWindow");
  $("voice-call").disabled = !state.call && (!status.voiceAvailable || !navigator.mediaDevices?.getUserMedia || typeof MediaRecorder !== "function");
  updateVoiceButton();
  if (!state.call && !state.capture) {
    const voice = voiceName("repair");
    $("voice-status").textContent = $("voice-call").disabled ? "Lokal stemmesamtale er ikke tilgængelig. Du kan stadig skrive." :
      voice ? "Lokal stemme · " + voice : "Stemmen behandles på denne PC.";
  }
  document.querySelectorAll("[data-start]").forEach(node => {
    node.disabled = transition || state.busy.has("startup") ||
      (node.dataset.start === "rollback" && (startup.canRollback ?? startup.rollbackAvailable) === false);
  });
  paintHardware($("overview-hardware"), status.hardware, true);
  paintDevices(status.pairedDevices);
  paintEngines(status.engines);
  const updates = Array.isArray(status.modelUpdates) ? status.modelUpdates.length : status.modelUpdates;
  const newModels = Array.isArray(status.newModels) ? status.newModels.length : status.newModels;
  const newItems = [];
  if (Number.isInteger(updates) && updates > 0) newItems.push(updates === 1 ? "1 modelopdatering" : updates + " modelopdateringer");
  if (Number.isInteger(newModels) && newModels > 0) newItems.push(newModels === 1 ? "1 ny model" : newModels + " nye modeller");
  $("model-overview-updates").hidden = !newItems.length;
  $("model-overview-link").textContent = newItems.join(" · ");
  const choices = status.choices || {};
  fillChoices($("studio-agent"), choices.agents, "Standardassistent");
  if (state.page === "voices") paintVoiceContext();
  paintVoiceLinks();
  if (state.page === "models") {
    const videoChoices = JSON.stringify(asArray(choices.videoModes));
    if (videoChoices !== state.videoChoices) paintModels();
    state.videoChoices = videoChoices;
  }
  paintStudioChoices();
  const mediaChoices = JSON.stringify([state.page, choices.videoModes, choices.songRecordedVocalRemix]);
  if (mediaChoices !== state.mediaChoices) {
    state.mediaChoices = mediaChoices;
    mediaFlow?.configure(state.page, choices);
  }
  const notice = $("connection-notice");
  notice.hidden = Boolean(status.backendOnline) && startup.state !== "failed";
  if (!notice.hidden) {
    const text = startup.detail || "Forbindelsen til FadedAI mangler. Opstart og gendannelse er stadig tilgængelig.";
    notice.replaceChildren(document.createTextNode(text + " "), link("Åbn Fiks det", "#repair"));
  }
}

function sourceLink(model) {
  try {
    const source = new URL(model.sourceUrl);
    if (source.protocol !== "https:" || source.username || source.password) return null;
    const name = typeof model.source === "string" && model.source ? model.source : "Modelkilde";
    const item = elem("a", "", name);
    item.href = source.href;
    item.target = "_blank";
    item.rel = "noopener noreferrer";
    return item;
  } catch {
    return null;
  }
}

function addReleaseLink(parent, address) {
  const item = sourceLink({sourceUrl: address, source: "Se udgivelsen på GitHub"});
  if (item && new URL(item.href).hostname === "github.com") parent.append(item);
}

function modelActions(model) {
  const actions = asArray(model.actions).map(value => typeof value === "string" ? value : value?.id);
  if (typeof model.action === "string" && !actions.includes(model.action)) actions.unshift(model.action);
  return new Set(actions.filter(action => ["download", "activate", "test", "update", "rollback"].includes(action)));
}

function modelUse(model) {
  if (typeof model.use === "string") return model.use;
  return asArray(model.use).filter(item => typeof item === "string").join(", ");
}

function catalogGroup(model) {
  const route = routeFor(model.engine);
  if (model.localProfile) return "diagnostics";
  if (model.kind === "embed") return "search";
  if (route === "chat") {
    if (!installedStates.has(model.state)) return "discover";
    return model.chatEligible === false ? "unavailable" : "chat";
  }
  return ["image", "video", "song", "voices"].includes(route) ? route : "other";
}

function isUsableChatModel(model) {
  return routeFor(model.engine) === "chat" && (!model.kind || model.kind === "chat") && !model.localProfile
    && model.chatEligible !== false && installedStates.has(model.state);
}

function selectChatFromCatalog(id) {
  studioModels.set("chat", id);
  if (state.page === "chat") paintStudioChoices();
}

const expandedModelGroups = new Set();

function autoHint(preview) {
  if (state.modelCatalogStale) return "Modelstatus kunne ikke opdateres. Tjek forbindelsen til PC’en.";
  if (!preview) return "Auto vælger en lokal model til din besked.";
  if (preview.state === "offline") return "Ollama svarer ikke. Start Ollama og opdatér status.";
  if (preview.state === "busy") return "En lokal modelopgave er i gang. Vent, til den er færdig.";
  if (preview.state === "missing") return "Ingen egnet lokal chatmodel. Se modellerne i Modelcenter.";
  return "Auto vælger efter opgaven. Til almindelig chat foreslås " + preview.choices.chat.title + ".";
}

function paintAuto() {
  const panel = $("auto-detail"), scenario = $("auto-scenario").value;
  const preview = state.catalog?.autoPreview, model = preview?.choices?.[scenario];
  const signature = JSON.stringify([scenario,preview,state.modelCatalogStale]);
  if (panel.dataset.stamp === signature) return;
  panel.dataset.stamp = signature;
  if (state.modelCatalogStale || !preview || preview.state !== "available") {
    panel.replaceChildren(elem("p", "", autoHint(preview)));
    return;
  }
  if (!model) {
    panel.replaceChildren(elem("p", "", "Ingen matchende lokal model i denne kategori."));
    return;
  }
  const record = asArray(state.catalog?.models).find(row => row.id === model.id);
  panel.replaceChildren(elem("strong", "", model.title), elem("p", "", model.reason),
    elem("small", "muted", record && modelUse(record) || "Lokalt forslag ud fra modellerne på PC’en."));
  const detail = model.tested ? "Registrerede resultater for denne version · " + model.passed + " af " + model.tested + " positive."
    : "Ingen registrerede resultater for denne version endnu.";
  panel.append(elem("small", "muted", detail + " Forhåndsvisning uden modelkald."));
}

function paintModels() {
  const catalog = state.catalog;
  if (!catalog) return;
  const query = $("model-search").value.trim().toLocaleLowerCase("da-DK");
  const filter = $("model-filter").value;
  const models = asArray(catalog.models);
  const filtered = models.filter(model => {
    if (query && ![model.title, model.id, model.engine, modelUse(model)].filter(Boolean).join(" ").toLocaleLowerCase("da-DK").includes(query)) return false;
    if (filter === "installed") return installedStates.has(model.state);
    if (filter === "new") return model.updateAvailable || model.recent || model.state === "available";
    return true;
  });
  const container = $("model-cards");
  const openIds = new Set(Array.from(container.querySelectorAll("details[open]"), node => node.dataset.key));
  const cards = new Map();
  for (const model of filtered) {
    const card = elem("article", "surface model-card");
    const heading = elem("div", "split");
    heading.append(elem("h3", "", model.title || model.id), tag(model.state, catalog.selectedModel === model.id || model.selected ? "Standard" : undefined));
    card.append(heading);
    if (modelUse(model)) card.append(elem("p", "", modelUse(model)));
    if (isUsableChatModel(model)) {
      const tasks = {chat:"Chat", agent:"Arian", analysis:"Analyse", code:"Kode", creative:"Kreativ tekst", vision:"Billedforståelse"};
      const matches = Object.entries(catalog.autoPreview?.choices || {}).filter(([, choice]) => choice.id === model.id);
      if (matches.length) card.append(elem("small", "model-strength", "Auto · " + matches.map(([key]) => tasks[key]).join(" · ")));
    }
    const details = elem("details", "model-details");
    details.dataset.key = model.id;
    details.open = openIds.has(model.id);
    details.append(elem("summary", "", "Tekniske detaljer"));
    if (model.detail) details.append(elem("p", "muted", model.detail));
    const meta = elem("div", "model-meta");
    for (const value of [model.id, model.engine, model.sizeBytes ? bytes(model.sizeBytes) : "", model.version, model.quantization]) {
      if (value) meta.append(elem("span", "", String(value)));
    }
    const source = sourceLink(model);
    if (source) meta.append(source);
    if (meta.childElementCount) details.append(meta);
    if (model.fit?.state || model.fit?.detail) {
      const box = elem("div", "model-fit");
      const label = model.fit.title || fitLabels[model.fit.state];
      if (label) box.append(elem("strong", "", label));
      if (model.fit.detail) details.append(elem("p", "", model.fit.detail));
      if (label && !model.localProfile) card.append(box);
    }
    if (model.updateAvailable) {
      const version = model.candidateVersion ? " · " + model.candidateVersion : "";
      const size = model.candidateSizeBytes ? " · " + bytes(model.candidateSizeBytes) : "";
      card.append(tag("available", "Ny version" + version + size));
    }
    card.append(details);
    const actions = elem("div", "button-row");
    const actionNames = {download: "Hent", update: "Opdatér", test: "Afprøv", activate: "Vælg som standard", rollback: "Gendan forrige version"};
    for (const action of modelActions(model)) {
      const control = button(actionNames[action], action === "test" ? "secondary" : "primary", () => runModelAction(model, action));
      control.disabled = state.busy.has("model:" + model.id);
      actions.append(control);
    }
    const route = routeFor(model.engine);
    const modeId = route === "video" && model.id.startsWith("video:") ? model.id.slice(6) : null;
    const videoMode = asArray(state.status?.choices?.videoModes).find(item => item.id === modeId && item.ready !== false);
    if (installedStates.has(model.state) && route !== "models" && (route !== "chat" || isUsableChatModel(model)) && (route !== "video" || videoMode)) {
      const open = link("Åbn " + pages[route][0].toLowerCase(), "#" + route);
      open.addEventListener("click", () => {
        if (route === "chat") selectChatFromCatalog(model.id);
        state.preferredMode = videoMode ? modeId : null;
        if (state.page === route) paintStudioChoices();
      });
      actions.append(open);
    }
    if (actions.childElementCount) card.append(actions);
    const group = catalogGroup(model);
    if (!cards.has(group)) cards.set(group, []);
    cards.get(group).push(card);
  }
  const titles = {chat: "Chatmodeller på din PC", discover: "Chatmodeller i kataloget", search: "Søgning i dokumenter",
    image: "Billedmodeller", video: "Videotyper", song: "Sangstudie", voices: "Stemmer", other: "Andre værktøjer",
    unavailable: "Øvrige chatmodeller på PC’en", diagnostics: "Interne tjenesteprofiler"};
  const groups = [];
  for (const [group, title] of Object.entries(titles)) {
    const items = cards.get(group);
    if (!items) continue;
    const panel = elem(group === "chat" ? "section" : "details", "model-group");
    panel.dataset.group = group;
    const heading = elem(group === "chat" ? "h2" : "summary", "", title);
    heading.append(elem("span", "model-count", String(items.length)));
    if (group !== "chat") {
      const narrowed = Boolean(query || filter !== "all");
      panel.open = narrowed || expandedModelGroups.has(group);
      panel.addEventListener("toggle", () => {
        if (narrowed || !panel.isConnected) return;
        if (panel.open) expandedModelGroups.add(group);
        else expandedModelGroups.delete(group);
      });
    }
    const grid = elem("div", "model-grid");
    grid.append(...items);
    panel.append(heading, grid);
    groups.push(panel);
  }
  container.replaceChildren(...(groups.length ? groups : [elem("p", "empty", query || filter !== "all" ? "Ingen modeller matcher valget." : "Modelkataloget er tomt lige nu.")]));
}

function paintDiscovery(discovery) {
  const node = $("model-discovery");
  node.hidden = !discovery?.detail;
  node.textContent = discovery?.detail || "";
}

async function refreshModels(discover = false) {
  const key = discover ? "discover" : "models";
  if (state.busy.has(key) || (!discover && state.busy.has("discover"))) return;
  state.busy.add(key);
  if (discover) {
    $("discover").disabled = true;
    paintDiscovery({detail: "Tjekker officielle modelkilder og sammenligner dem med din PC…"});
  }
  try {
    const received = await request(apiRoot + "/models" + (discover ? "?discover=1" : ""));
    if (!discover && state.busy.has("discover")) return;
    const previous = state.catalog;
    const sameModels = previous && JSON.stringify(received.models) === JSON.stringify(previous.models)
      && JSON.stringify(received.autoPreview) === JSON.stringify(previous.autoPreview) && received.selectedModel === previous.selectedModel;
    state.catalog = received;
    state.modelCatalogStale = false;
    paintAuto();
    paintHardware($("model-hardware"), received.hardware || state.status?.hardware);
    if (discover || received.discovery?.detail || !previous?.discovery?.detail) paintDiscovery(received.discovery);
    if (!sameModels) paintModels();
    paintStudioChoices();
    paintJobList($("model-jobs"), asArray(received.jobs).map(job => ({...job, kind: "model", title: job.title || job.model, progress: job.progress ?? job.percent})), "");
  } catch (error) {
    state.modelCatalogStale = true;
    paintAuto();
    paintStudioChoices();
    if (discover || !state.catalog) paintDiscovery({detail: error.message});
  } finally {
    state.busy.delete(key);
    if (discover) $("discover").disabled = false;
  }
}

let confirmationPending = false;
function confirmAction(title, detail, action = "Godkend", destructive = false) {
  const dialog = $("confirmation");
  if (confirmationPending) return Promise.resolve(false);
  confirmationPending = true;
  $("confirmation-title").textContent = title;
  $("confirmation-detail").textContent = detail;
  const control = $("confirmation-action");
  control.textContent = action;
  control.classList.toggle("danger", destructive);
  control.classList.toggle("primary", !destructive);
  dialog.returnValue = "";
  dialog.showModal();
  return new Promise(resolve => dialog.addEventListener("close", () => {
    confirmationPending = false;
    resolve(dialog.returnValue === "confirm");
  }, {once: true}));
}

async function runModelAction(model, action) {
  const id = model.id;
  const key = "model:" + id;
  if (state.busy.has(key)) return;
  state.busy.add(key);
  paintModels();
  try {
    const title = model.title || id;
    const details = {
      update: ["Opdatér " + title, "FadedAI henter den nye version og prøver den på denne PC. " + (model.candidateSizeBytes ? "Den fylder cirka " + bytes(model.candidateSizeBytes) + ". " : "") + (model.fit?.detail || "")],
      download: ["Hent " + title, (model.sizeBytes ? "Modellen fylder cirka " + bytes(model.sizeBytes) + ". " : "") + (model.fit?.detail || "FadedAI henter modellen til denne PC.")],
      activate: ["Vælg " + title, "FadedAI bruger modellen som standard i chat på denne PC."],
      rollback: ["Gendan " + title, "FadedAI gendanner og afprøver den gemte version."],
    };
    if (details[action] && !await confirmAction(...details[action])) return;
    const data = await request(apiRoot + "/models/action", {body: {id, action, confirmed: true}});
    const job = data.job || data;
    toast(job.detail || "Modelopgaven er startet.");
    await refreshModels();
  } catch (error) {
    toast(error.message);
  } finally {
    state.busy.delete(key);
    paintModels();
  }
}

function fillChoices(select, choices, placeholder, defaultId = "") {
  const options = asArray(choices).map(choice => typeof choice === "string" ? {id: choice, name: choice} : choice);
  const signature = JSON.stringify([placeholder, defaultId, options]);
  if (signature === select.dataset.choices) return;
  const previous = select.value;
  const defaults = new Option(placeholder, defaultId);
  const items = options.filter(item => item?.id).map(item => new Option(item.name || item.title || item.label || item.id, item.id));
  select.replaceChildren(defaults, ...items);
  if (items.some(item => item.value === previous)) select.value = previous;
  select.dataset.choices = signature;
}

function paintStudioChoices() {
  const kind = state.page;
  if (!pages[kind]?.[1]) return;
  $("studio-model-field").hidden = !isChat(kind);
  const help = $("studio-model-help");
  help.hidden = !isChat(kind);
  if (isChat(kind)) {
    const models = asArray(state.catalog?.models);
    const selected = studioModels.get(kind) || "auto";
    const choices = models.filter(isUsableChatModel).map(({id, title}) => ({id, title}));
    const picked = models.find(model => model.id === selected);
    const unavailable = selected !== "auto" && !choices.some(option => option.id === selected);
    if (unavailable) choices.push({id: selected, title: (picked?.title || selected) + " · utilgængelig"});
    const picker = $("studio-model");
    fillChoices(picker, choices, "Auto", "auto");
    picker.value = selected;
    help.textContent = selected === "auto" ? autoHint(state.catalog?.autoPreview)
      : unavailable ? "Modellen er utilgængelig. Vælg Auto eller en anden model."
      : modelUse(picked);
  }
  const modeField = $("studio-mode-field");
  const photos = kind === "video" ? mediaFlow?.videoReferenceCount() || 0 : 0;
  const modes = asArray(state.status?.choices?.videoModes).filter(mode => mode.ready !== false && (mode.photos || 0) === photos);
  modeField.hidden = kind !== "video" || !modes.length;
  if (!modeField.hidden) {
    fillChoices($("studio-mode"), modes, "Standard");
    if (state.preferredMode && modes.some(mode => mode.id === state.preferredMode)) $("studio-mode").value = state.preferredMode;
  }
  state.preferredMode = null;
}

function readVoiceChoices() {
  try {
    const saved = JSON.parse(localStorage.getItem("faded-local-voices") || "{}");
    return new Map(Object.entries(saved).filter(([, voiceId]) => typeof voiceId === "string"));
  } catch {
    return new Map();
  }
}

function chosenVoice(scope) {
  return state.voiceChoices.get(scope) || state.voiceChoices.get("default");
}

function voiceName(scope) {
  const choice = chosenVoice(scope) || state.voiceCatalog?.defaultVoice;
  return asArray(state.voiceCatalog?.voices).find(voice => voice.id === choice)?.name;
}

function chatVoiceScope(kind, agentId) {
  if (kind === "private") return "private";
  return agentId ? "agent:" + agentId : "default";
}

function paintVoiceLinks() {
  const chat = $("chat-voice-link");
  if (!chat.hidden) {
    const name = voiceName(chatVoiceScope(state.page, $("studio-agent").value));
    chat.title = name ? "Stemme · " + name : "Vælg en lokal stemme";
    chat.querySelector("span").textContent = name || "Stemme";
    chat.setAttribute("aria-label", name ? "Skift stemme, " + name : "Vælg stemme");
  }
}

function paintVoiceContext() {
  const scopes = [
    {id: "private", name: "Privat chat"},
    {id: "repair", name: "Fiks det"},
    ...asArray(state.status?.choices?.agents).map(agent => ({id: "agent:" + agent.id, name: agent.name})),
  ];
  const select = $("voice-scope");
  fillChoices(select, scopes, "Standardstemme");
  if (state.voiceScope !== "default" && !scopes.some(scope => scope.id === state.voiceScope)) state.voiceScope = "default";
  select.value = state.voiceScope === "default" ? "" : state.voiceScope;
  const own = state.voiceChoices.get(state.voiceScope);
  const name = voiceName(state.voiceScope);
  $("voice-choice").textContent = name ? (own ? "Valgt · " : "Standard · ") + name :
    chosenVoice(state.voiceScope) && state.voiceCatalog ? "Den valgte stemme er ikke tilgængelig" : "Automatisk stemmevalg";
  $("reset-voice").hidden = !own;
  $("reset-voice").textContent = state.voiceScope === "default" ? "Brug automatisk valg" : "Brug standard";
}

function saveVoiceChoice(id) {
  if (id) state.voiceChoices.set(state.voiceScope, id);
  else state.voiceChoices.delete(state.voiceScope);
  try {
    localStorage.setItem("faded-local-voices", JSON.stringify(Object.fromEntries(state.voiceChoices)));
  } catch {
    toast("Stemmen er valgt i dette vindue. Windows kunne ikke gemme valget.");
  }
  paintVoiceLinks();
  paintVoices();
  if (id) {
    Array.from($("voice-cards").querySelectorAll("[data-voice-select]"))
      .find(node => node.dataset.voiceSelect === id)?.focus();
  } else {
    $("voice-scope").focus();
  }
}

function voiceFeedback(message = "", error = false) {
  const feedback = $("voice-feedback");
  feedback.textContent = message;
  feedback.dataset.error = String(error);
  feedback.hidden = !message;
}

function paintVoices() {
  paintVoiceContext();
  const list = $("voice-cards");
  const voices = asArray(state.voiceCatalog?.voices);
  if (!voices.length) {
    const message = state.voiceError || (state.voiceCatalog ? "Der er ingen lokale stemmer klar. Kontrollér stemmemotorerne i Modelcenter." : "Henter lokale stemmer…");
    list.replaceChildren(elem("p", "empty", message));
    return;
  }
  const selected = chosenVoice(state.voiceScope) || state.voiceCatalog.defaultVoice;
  const cards = voices.map(voice => {
    const isDanish = voice.language?.toLowerCase().startsWith("da");
    const language = isDanish ? "Dansk" : voice.language?.toLowerCase().startsWith("en") ? "Engelsk" : voice.language;
    const card = elem("article", "surface voice-card");
    card.dataset.selected = String(voice.id === selected);
    const identity = elem("div", "voice-identity");
    const icon = elem("span", "tile-icon sky", "◖");
    icon.setAttribute("aria-hidden", "true");
    const title = elem("div");
    title.append(elem("h2", "", voice.name), elem("p", "muted", [language, voice.engine].filter(Boolean).join(" · ")));
    identity.append(icon, title);
    const actions = elem("div", "button-row");
    const sample = isDanish ? "Hej, jeg er en lokal stemme i FadedAI. Sådan lyder jeg, når jeg læser dit svar op." :
      "Hi, this is a local voice in FadedAI. This is how I sound when I read your answers aloud.";
    const preview = button("Lyt", "secondary", () => playManualSpeech("voice:" + voice.id, sample, voice.id, voice.name));
    preview.dataset.speechKey = "voice:" + voice.id;
    preview.dataset.speechLabel = "Lyt";
    preview.dataset.speechName = voice.name;
    preview.setAttribute("aria-label", "Lyt til " + voice.name);
    const assigned = state.voiceChoices.get(state.voiceScope) === voice.id;
    const choose = button(assigned ? "Valgt" : "Vælg", "subtle", () => saveVoiceChoice(voice.id));
    choose.dataset.voiceSelect = voice.id;
    choose.setAttribute("aria-pressed", String(assigned));
    choose.setAttribute("aria-label", (assigned ? "Valgt stemme, " : "Vælg ") + voice.name);
    preview.disabled = choose.disabled = !voice.ready;
    actions.append(preview, choose);
    card.append(identity, actions);
    if (!voice.ready) card.append(elem("p", "muted", "Stemmen kræver opsætning."));
    return card;
  });
  list.replaceChildren(...cards);
  updateSpeechButtons();
}

async function refreshVoices() {
  if (state.busy.has("voices")) return;
  const list = $("voice-cards");
  state.busy.add("voices");
  $("reload-voices").disabled = true;
  list.setAttribute("aria-busy", "true");
  try {
    state.voiceCatalog = await request(apiRoot + "/voice/catalog");
    state.voiceError = "";
    if (!state.playback) voiceFeedback();
  } catch (error) {
    state.voiceError = error.message;
    if (state.voiceCatalog) voiceFeedback(error.message, true);
  } finally {
    state.busy.delete("voices");
    $("reload-voices").disabled = false;
    list.setAttribute("aria-busy", "false");
    if (state.page === "voices") paintVoices();
    paintVoiceLinks();
  }
}

function getJobKind(job) {
  return job.private ? "private" : job.kind;
}

function jobResult(job) {
  return typeof job.result === "string" ? {text: job.result} : job.result || {};
}

function rememberJob(job) {
  if (!job?.id || state.retiredJobs.has(job.id)) return;
  if (state.retiredChatJobs.has(job.id)) {
    if (job.deletable && terminalStates.has(job.state)) removeRetiredChatJob(job.id);
    return;
  }
  const old = state.jobs.get(job.id);
  const kind = state.pendingChat.get(job.id)?.kind || getJobKind(old || {}) || getJobKind(job);
  const value = {...old, ...job, kind, private: kind === "private"};
  state.jobs.set(job.id, value);
  reportCallProgress(value);
  const chat = state.pendingChat.get(job.id);
  if (!chat || !terminalStates.has(value.state)) return;
  state.pendingChat.delete(job.id);
  const result = jobResult(value);
  if (result.text) {
    state.chat[chat.kind].push({id: job.id, role: "assistant", content: result.text, author: chat.agent || "FadedAI",
      route: result.route, modelTitle: result.modelTitle || asArray(state.catalog?.models).find(model => model.id === result.model)?.title || result.model,
      auto: chat.model === "auto", autoReason: result.autoReason, voiceScope: chatVoiceScope(chat.kind, chat.agentId)});
  }
  else if (["failed", "error", "cancelled", "stopped", "needsInput"].includes(value.state)) state.chat[chat.kind].push({role: "status", content: value.detail || "Opgaven blev afbrudt. Prøv igen.", author: "Opgavestatus"});
  if (state.page === chat.kind) paintChat();
}

function mediaElement(result, className = "job-media") {
  const mime = result.mime || result.previewMime || "";
  let media;
  if (mime.startsWith("image/")) {
    media = elem("img", className);
    media.alt = result.name || "Forhåndsvisning";
  } else if (mime.startsWith("video/") || mime.startsWith("audio/")) {
    media = elem(mime.startsWith("audio/") ? "audio" : "video", className);
    media.controls = true;
    media.preload = "metadata";
    media.setAttribute("aria-label", result.name || "Afspil resultat");
  } else {
    media = link("Gem resultat", "#", "secondary");
    media.download = result.name || "FadedAI-resultat";
  }
  return media;
}

async function loadMedia(node, result, source) {
  const blob = await request(source, {binary: true});
  if (!node.isConnected) return;
  const url = URL.createObjectURL(blob);
  const media = mediaElement({...result, mime: result.mime || blob.type});
  media.dataset.objectUrl = url;
  if (media.tagName === "A") {
    media.href = url;
    node.replaceChildren(media);
  } else {
    media.src = url;
    const save = result.name && link("Gem " + result.name, url);
    if (save) save.download = result.name;
    node.replaceChildren(...(save ? [media, save] : [media]));
  }
}

function jobCard(job) {
  const card = elem("article", "job");
  card.dataset.job = job.id;
  const result = jobResult(job);
  const title = elem("div", "split");
  title.append(elem("h3", "", job.title || pages[getJobKind(job)]?.[0] || "Opgave"), tag(job.state));
  card.append(title);
  if (job.detail) card.append(elem("p", "muted", job.detail));
  if (job.kind === "goal") card.append(button("Åbn opgaven", "secondary", () => {
    location.hash = "overview"; openPage(); work?.visit(job.id);
  }));
  if (Number.isFinite(job.progress)) {
    const progress = elem("progress");
    progress.setAttribute("aria-label", "Opgavens fremdrift");
    progress.max = 100;
    progress.value = Math.max(0, Math.min(100, job.progress));
    card.append(progress);
  }
  if (asArray(job.steps).length) {
    const details = elem("details");
    details.open = getJobKind(job) === "window" && !terminalStates.has(job.state);
    const list = elem("ol");
    for (const step of job.steps) {
      const text = typeof step === "string" ? step : step?.detail || step?.title || step?.label || step?.state;
      if (text) list.append(elem("li", "", text));
    }
    if (list.childElementCount) {
      details.append(elem("summary", "", "Se udførte trin"), list);
      card.append(details);
    }
  }
  if (result.text && result.text !== job.detail && !isChat(getJobKind(job))) card.append(elem("p", "job-result", result.text));
  if (getJobKind(job) === "research") appendResearchSources(card, result.sources);
  const preview = result.previewUrl || (typeof job.preview === "string" ? job.preview : job.preview?.url);
  const source = result.url || result.mediaUrl;
  if (preview || source) {
    const wrap = elem("div", "stack");
    const mediaResult = preview ? {...result, mime: result.previewMime || "image/png"} : result;
    if (preview && getJobKind(job) === "window") {
      const placeholder = elem("p", "muted", "Henter vinduets billede…");
      wrap.append(placeholder);
      setTimeout(() => loadMedia(wrap, mediaResult, preview).catch(error => {
        placeholder.textContent = error.message;
      }), 0);
    } else {
      wrap.append(button("Åbn resultat", "secondary", async event => {
        event.target.disabled = true;
        try {
          if (!await mediaFlow?.showResult(wrap, job, job.recipe || job.request)) await loadMedia(wrap, mediaResult, source || preview);
        } catch (error) {
          toast(error.message);
          event.target.disabled = false;
        }
      }));
    }
    card.append(wrap);
  }
  if (job.cancellable && !terminalStates.has(job.state)) {
    card.append(button("Stop opgaven", "secondary", async event => {
      event.target.disabled = true;
      try {
        const data = await request(apiRoot + "/jobs/" + encodeURIComponent(job.id) + "/stop", {body: {}});
        rememberJob(data.job || data);
        paintAllJobs();
      } catch (error) {
        toast(error.message);
        event.target.disabled = false;
      }
    }));
  }
  if (source && job.state === "ready" && ["image", "video", "song"].includes(getJobKind(job))) {
    card.append(button("Brug igen", "secondary", () => continueProject(job.id)));
  }
  if (job.deletable && !isChat(getJobKind(job))) {
    const remove = button("Slet", "danger", event => deleteCreation(job, event.currentTarget));
    remove.setAttribute("aria-label", "Slet " + (job.title || "resultatet"));
    card.append(remove);
  }
  return card;
}

async function deleteJob(id) {
  const data = await request(apiRoot + "/jobs/" + encodeURIComponent(id) + "/remove", {body: {confirmed: true}});
  if (data.removed !== id) throw new Error("FadedAI kunne ikke bekræfte sletningen.");
  state.retiredJobs.add(id);
  state.jobs.delete(id);
}

async function removeRetiredChatJob(id) {
  const key = "remove:" + id;
  if (state.busy.has(key)) return;
  state.busy.add(key);
  try {
    await deleteJob(id);
    state.retiredChatJobs.delete(id);
  } catch {
    // Keep a cleared reply out of the conversation and retry on the next job update.
  } finally {
    state.busy.delete(key);
  }
}

async function deleteCreation(job, control) {
  const key = "remove:" + job.id;
  if (state.busy.has(key)) return;
  state.busy.add(key);
  try {
    if (!await confirmAction("Slet resultatet?", "FadedAI sletter “" + (job.title || "Resultat") + "” fra sit bibliotek på denne PC.", "Slet", true)) return;
    control.disabled = true;
    await deleteJob(job.id);
    if (state.currentProject?.id === job.id) showPreviousProject(null);
    paintAllJobs();
    refreshProjects();
    toast("Resultatet er slettet.");
    return true;
  } catch (error) {
    toast(error.message);
    control.disabled = false;
  } finally {
    state.busy.delete(key);
  }
}

function removeJob(node) {
  for (const item of node.querySelectorAll("[data-object-url]")) URL.revokeObjectURL(item.dataset.objectUrl);
  node.remove();
}

function paintJobList(parent, jobs, emptyText) {
  const previous = new Map(Array.from(parent.children).map(child => [child.dataset.job, child]));
  const wanted = new Set(jobs.map(job => String(job.id)));
  for (const [key, node] of previous) {
    if (!wanted.has(key)) removeJob(node);
  }
  if (!jobs.length && emptyText) {
    parent.append(elem("p", "empty", emptyText));
    return;
  }
  jobs.forEach((job, index) => {
    const id = String(job.id);
    const stamp = JSON.stringify(job);
    let node = previous.get(id);
    if (!node || node.dataset.stamp !== stamp) {
      if (node) removeJob(node);
      node = jobCard(job);
      node.dataset.stamp = stamp;
    }
    const before = parent.children[index];
    if (before !== node) parent.insertBefore(node, before || null);
  });
}

function paintAllJobs() {
  const items = Array.from(state.jobs.values()).reverse().sort((left, right) => (right.createdAt || 0) - (left.createdAt || 0));
  paintJobList($("overview-jobs"), items.filter(job => !isChat(getJobKind(job))).slice(0, 5), "Du har ingen aktive opgaver lige nu.");
  const isWindow = job => ["window", "windows"].includes(job.kind);
  const assistant = items.filter(job => job.fromRepair && !isWindow(job));
  $("assistant-work").hidden = !assistant.length;
  paintJobList($("assistant-jobs"), assistant.slice(0, 5), "");
  paintJobList($("window-jobs"), items.filter(isWindow).slice(0, 5), "");
  if (isChat(state.page)) {
    paintJobList($("studio-jobs"), [], "");
    $("more-results").hidden = true;
    paintChat();
    return;
  }
  const studio = items.filter(job => getJobKind(job) === state.page);
  const limit = state.jobLimits.get(state.page) || 12;
  paintJobList($("studio-jobs"), studio.slice(0, limit), "Dine opgaver og færdige resultater ligger her.");
  $("more-results").hidden = studio.length <= limit;
}

async function refreshJobs(showErrors = false) {
  if (state.busy.has("jobs")) return;
  state.busy.add("jobs");
  try {
    const jobs = await request(apiRoot + "/jobs");
    const received = asArray(jobs.jobs || jobs);
    const goals = new Set(received.filter(job => job.kind === "goal").map(job => job.id));
    for (const [id, job] of state.jobs) {
      if (job.kind === "goal" && !goals.has(id)) state.jobs.delete(id);
    }
    received.forEach(rememberJob);
    if (state.repairReview) paintRepairReview(received.find(job => job.id === state.repairReview));
    paintAllJobs();
  } catch (error) {
    if (state.repairReview) paintRepairReview();
    if (showErrors) toast(error.message);
  } finally {
    state.busy.delete("jobs");
  }
}

function chatBubble(role, copy, author) {
  const node = elem("div", "bubble " + role);
  node.append(elem("span", "", author || (role === "user" ? "Dig" : "FadedAI")), elem("p", "", copy));
  return node;
}

function conversationRow(turn) {
  const row = elem("article", "conversation-row " + turn.role);
  const header = elem("div", "conversation-author");
  if (turn.role === "assistant") {
    const emblem = elem("img", "conversation-avatar");
    emblem.src = "/assets/faded-logo.png";
    emblem.alt = "";
    header.append(emblem);
  }
  header.append(elem("span", "", turn.author || "Dig"));
  if (turn.route && turn.route !== turn.author) header.append(elem("span", "conversation-route", turn.route));
  row.append(header, elem("p", "conversation-message", turn.content));
  if (turn.role === "assistant") {
    if (turn.modelTitle) {
      const label = (turn.auto ? "Auto · " : "") + turn.modelTitle;
      if (turn.auto && turn.autoReason) {
        const info = elem("details", "conversation-model");
        info.append(elem("summary", "", label), elem("p", "", turn.autoReason));
        row.append(info);
      } else {
        row.append(elem("p", "conversation-model", label));
      }
    }
    const copy = button("Kopiér", "subtle", async () => {
      try {
        await navigator.clipboard.writeText(turn.content);
        toast("Svaret er kopieret.");
      } catch {
        toast("Svaret kunne ikke kopieres automatisk. Markér teksten for at kopiere den.");
      }
    });
    const speak = button("Læs højt", "subtle", () => playManualSpeech("chat:" + turn.id, turn.content, chosenVoice(turn.voiceScope)));
    speak.dataset.speechKey = "chat:" + turn.id;
    speak.dataset.speechLabel = "Læs højt";
    copy.classList.add("conversation-copy");
    speak.classList.add("conversation-copy");
    const tools = elem("div", "conversation-tools");
    tools.append(speak, copy);
    row.append(tools);
  }
  return row;
}

function isNearLatest(thread) {
  return thread.scrollHeight - thread.clientHeight - thread.scrollTop < 50;
}

function paintChat(followLatest = false) {
  const kind = state.page;
  const thread = $("studio-thread");
  const welcome = $("chat-welcome");
  const turns = state.chat[kind] || [];
  const modeChanged = thread.dataset.kind !== kind;
  const pending = Array.from(state.pendingChat).find(([, task]) => task.kind === kind);
  const sending = state.busy.has("studio:" + kind);
  const waitingJob = pending && state.jobs.get(pending[0]);
  const status = $("chat-work-status");
  const message = sending ? "Sender beskeden…" : pending ? waitingJob?.detail || (pending[1].agent || "FadedAI") + " arbejder på svaret…" : "";
  if (status.textContent !== message) status.textContent = message;
  status.hidden = !message;
  if (isChat(kind)) $("studio-submit").disabled = !!pending || sending || !$("studio-input").value.trim();
  thread.hidden = !turns.length;
  welcome.hidden = !!turns.length;
  const follow = followLatest || modeChanged || isNearLatest(thread);
  if (modeChanged || thread.childElementCount > turns.length) thread.replaceChildren();
  for (const turn of turns.slice(thread.childElementCount)) thread.append(conversationRow(turn));
  updateSpeechButtons();
  thread.dataset.kind = kind;
  if (follow && !thread.hidden) thread.scrollTop = thread.scrollHeight;
  $("chat-latest").hidden = thread.hidden || isNearLatest(thread);
}

function clearChat(kind) {
  if (state.page === kind) stopSpeaking();
  state.chatRevision[kind] += 1;
  if (kind === "chat") chatSession = crypto.randomUUID();
  for (const id of state.chatJobs[kind]) {
    const job = state.jobs.get(id);
    state.retiredChatJobs.add(id);
    state.jobs.delete(id);
    state.pendingChat.delete(id);
    if (job?.deletable && terminalStates.has(job.state)) removeRetiredChatJob(id);
  }
  state.chatJobs[kind].clear();
  state.chat[kind] = [];
  studioDrafts.delete(kind);
  if (state.page === kind) {
    $("studio-input").value = "";
    paintChat(true);
    $("studio-input").focus();
  }
  paintAllJobs();
}

const studioDrafts = new Map();
const studioModels = new Map();

function placeArian() {
  const home = state.page === "overview";
  const repair = state.page === "repair";
  const studio = ["image", "video", "song"].includes(state.page);
  const sidecar = studio && (state.call || state.studioArian);
  const workspace = $("arian-workspace");
  const holder = home ? $("home-workspace") : $("repair-workspace");
  if (workspace.parentElement !== holder) holder.append(workspace);
  const conversation = $("arian-conversation");
  const panel = sidecar ? $("studio-arian") : $("arian-conversation-home");
  if (conversation.parentElement !== panel) panel.append(conversation);
  $("studio-arian").hidden = !sidecar;
  $("studio-open-arian").hidden = !studio;
  $("studio-open-arian").setAttribute("aria-expanded", String(sidecar));
  $("studio-open-arian").textContent = sidecar ? "Skjul Arian" : "Vis Arian";
  $("studio-open-arian").disabled = sidecar && state.call;
  $("studio-page").classList.toggle("with-arian", sidecar);
  liveWindow?.setVisible(home || repair);
}

function followLiveWindow(job) {
  if (!liveWindow) return;
  const panel = $("arian-live");
  panel.parentElement.prepend(panel);
  liveWindow.follow(job);
}

function paintContinue() {
  const container = $("continue-list");
  const rows = [];
  for (const approval of state.projectApprovals) {
    const row = elem("div", "continue-card continue-review");
    const text = elem("div");
    text.append(elem("strong", "", approval.title || "Afventer dig"), elem("small", "", approval.detail || "Arian har en handling klar til gennemgang."));
    row.append(text, button("Gennemgå", "secondary", async () => {
      if (await confirmAction(approval.title || "Godkend handlingen", approval.detail || "Fortsæt opgaven med Arian.")) {
        await sendRepair({confirmation: approval.id});
        refreshProjects();
      }
    }));
    rows.push(row);
  }
  for (const project of state.projects) {
    const row = elem("button", "continue-card");
    row.type = "button";
    const icon = elem("span", "tile-icon " + ({image:"purple", video:"sky", song:"amber"}[project.kind] || "sky"),
      engineIcons[project.kind] || "⌕");
    icon.setAttribute("aria-hidden", "true");
    const text = elem("span", "continue-copy");
    text.append(elem("strong", "", project.title || "Opgave"), elem("small", "", project.request?.prompt || project.detail || ""));
    row.append(icon, text, tag(project.state));
    row.addEventListener("click", () => continueProject(project.id));
    rows.push(row);
  }
  if (!rows.length) rows.push(elem("p", "empty", state.projectsNotice || "Dine gemte opgaver vises her."));
  container.replaceChildren(...rows);
}

async function refreshProjects() {
  if (state.busy.has("projects")) return;
  state.busy.add("projects");
  try {
    const data = await request(apiRoot + "/continue?limit=" + state.projectsLimit + "&offset=" + state.projectsOffset);
    if (state.projectsOffset > 0 && !asArray(data.projects).length) {
      state.projectsOffset = Math.max(0, state.projectsOffset - state.projectsLimit);
      setTimeout(refreshProjects, 0);
    }
    const projects = asArray(data.projects);
    const approvals = asArray(data.approvals);
    const stamp = JSON.stringify([projects, approvals, data.notice]);
    if (stamp !== state.projectsStamp) {
      state.projectsStamp = stamp;
      state.projects = projects;
      state.projectApprovals = approvals;
      state.projectsNotice = data.notice || "";
      paintContinue();
    }
    $("continue-more").hidden = !data.more;
    $("continue-back").hidden = !state.projectsOffset;
  } catch {
    if (!state.projectsStamp) $("continue-list").textContent = "De gemte opgaver kunne ikke hentes. Prøv Opdatér status.";
  } finally {
    state.busy.delete("projects");
  }
}

function showPreviousProject(project) {
  const target = $("studio-previous");
  for (const item of target.querySelectorAll("[data-object-url]")) URL.revokeObjectURL(item.dataset.objectUrl);
  target.replaceChildren();
  target.hidden = !project;
  state.currentProject = project;
  if (!project) return;
  const heading = elem("div", "split");
  heading.append(elem("h3", "", "Du fortsætter en gemt opgave"), button("Luk", "subtle", () => showPreviousProject(null)));
  target.append(heading);
  if (asArray(project.missingReferences).length) target.append(elem("p", "muted", "En referencefil mangler. Vælg den igen for at bruge den."));
  if (project.missingResult) target.append(elem("p", "muted", "Den tidligere resultatfil mangler på PC’en."));
  if (project.result?.url) {
    const wrap = elem("div", "stack");
    const open = button("Åbn tidligere resultat", "secondary", async () => {
      open.disabled = true;
      try {
        if (!await mediaFlow?.showResult(wrap, project, project.request)) await loadMedia(wrap, project.result, project.result.url);
      } catch (error) {
        toast(error.message);
        open.disabled = false;
      }
    });
    wrap.append(open);
    target.append(wrap);
  }
}

async function continueProject(id) {
  try {
    const data = await request(apiRoot + "/continue/" + encodeURIComponent(id));
    const project = data.project || data;
    if (project.kind === "research") {
      location.hash = "overview";
      openPage();
      const prompt = project.request?.prompt;
      if (prompt) {
        state.repair.push({role: "user", content: prompt});
        appendRepairTurn(chatBubble("user", prompt, "Gemt spørgsmål"));
      }
      const card = chatBubble("assistant", project.result?.text || project.detail || "Researchopgave", "Gemt research");
      if (project.result?.text) state.repair.push({role: "assistant", content: project.result.text});
      appendResearchSources(card, project.result?.sources);
      if (terminalStates.has(project.state) || project.state === "interrupted") {
        card.append(button("Slet gemt research", "danger", async event => {
          if (await deleteCreation(project, event.currentTarget)) card.remove();
        }));
      }
      appendRepairTurn(card);
      $("repair-input").focus({preventScroll: true});
      return;
    }
    if (!["image", "video", "song"].includes(project.kind)) return;
    location.hash = project.kind;
    openPage();
    const draft = project.request || {};
    $("studio-input").value = draft.prompt || "";
    await mediaFlow?.restore(project);
    paintStudioChoices();
    if (draft.mode && Array.from($("studio-mode").options).some(option => option.value === draft.mode)) $("studio-mode").value = draft.mode;
    showPreviousProject(project);
    $("studio-input").focus({preventScroll: true});
  } catch (error) {
    toast(error.message);
  }
}

function openPage(options = {}) {
  const hash = location.hash.slice(1);
  if (hash === "content") return;
  const next = Object.hasOwn(pages, hash) ? hash : "overview";
  if (pages[state.page]?.[1] && next !== state.page) studioDrafts.set(state.page, $("studio-input").value);
  const changed = state.page !== next;
  if (changed && !state.call) stopSpeaking();
  state.page = next;
  document.documentElement.dataset.section = next;
  for (const key of ["overview", "pc", "models", "voices", "repair", "builds", "studio"]) $(key + "-page").hidden = key !== (pages[next][1] ? "studio" : next);
  placeArian();
  if (["models", "voices", "repair", "builds"].includes(next)) $("pc-navigation").open = true;
  document.querySelectorAll("[data-page]").forEach(node => {
    if (node.dataset.page === next) node.setAttribute("aria-current", "page");
    else node.removeAttribute("aria-current");
  });
  $("breadcrumb").textContent = pages[next][0];
  if (pages[next][1]) {
    const chat = isChat(next);
    const privateChat = next === "private";
    $("studio-page").dataset.kind = next;
    $("studio-page").classList.toggle("chat-mode", chat);
    $("chat-header").hidden = !chat;
    $("chat-body").hidden = !chat;
    $("chat-voice-link").hidden = !chat;
    $("studio-context").hidden = chat;
    $("studio-library").hidden = chat;
    $("studio-media").hidden = chat;
    $("chat-route-title").textContent = privateChat ? "Privat chat" : "Chat";
    $("chat-route").open = false;
    $("chat-welcome-title").textContent = privateChat ? "Hvad har du på hjerte?" : "Hvad skal vi finde på?";
    $("chat-welcome-detail").textContent = privateChat ? "Samtalen kører lokalt på denne PC. Du kan rydde den med ét tryk." : "Stil et spørgsmål, skriv en kladde, eller få hjælp til noget i hverdagen.";
    $("chat-start").hidden = !privateChat;
    $("studio-title").textContent = pages[next][0];
    $("studio-description").textContent = pages[next][1];
    $("studio-input-label").textContent = pages[next][2];
    const input = $("studio-input");
    input.maxLength = next === "song" ? 1500 : 2000;
    input.rows = chat ? 2 : 4;
    input.placeholder = chat ? (privateChat ? "Skriv en privat besked…" : "Skriv en besked…") : "";
    $("studio-submit-label").textContent = pages[next][3];
    $("studio-submit").disabled = state.busy.has("studio:" + next);
    $("studio-agent-field").hidden = next !== "chat";
    $("clear-chat").hidden = next !== "chat";
    $("clear-private").hidden = !privateChat;
    if (changed) {
      input.value = studioDrafts.get(next) || "";
    }
    paintStudioChoices();
    mediaFlow?.configure(next, state.status?.choices);
    if (state.currentProject?.kind !== next) showPreviousProject(null);
    paintChat(changed);
    refreshModels();
  }
  if (next === "models") refreshModels();
  if (next === "voices") {
    paintVoices();
    refreshVoices();
  }
  if ((isChat(next) || next === "repair" || next === "overview") && !state.voiceCatalog) refreshVoices();
  if (next === "overview" || next === "repair") refreshProjects();
  if (next === "builds" && (changed || !state.ci)) refreshCI();
  paintVoiceLinks();
  paintAllJobs();
  if (changed && options.focus) {
    $("content").focus({preventScroll: true});
    scrollTo(0, 0);
  }
}

function formHistory(turns) {
  return turns.filter(turn => turn.role !== "status").slice(-18).map(turn => ({role: turn.role, content: turn.content}));
}

async function submitStudio(event) {
  event.preventDefault();
  const form = event.target;
  const kind = state.page;
  const key = "studio:" + kind;
  const prompt = $("studio-input").value.trim();
  if (!prompt || state.busy.has(key) || (isChat(kind) && Array.from(state.pendingChat.values()).some(job => job.kind === kind))) return;
  const selected = id => $(id).value || undefined;
  const history = isChat(kind) ? formHistory(state.chat[kind]) : undefined;
  const revision = state.chatRevision[kind];
  const agentId = kind === "chat" ? selected("studio-agent") : undefined;
  const agentName = agentId ? $("studio-agent").selectedOptions[0]?.textContent : undefined;
  const model = isChat(kind) ? selected("studio-model") || "auto" : undefined;
  let media;
  try {
    media = isChat(kind) ? {} : mediaFlow?.studioFields() || {};
  } catch (error) {
    toast(error.message);
    return;
  }
  state.busy.add(key);
  $("studio-submit").disabled = true;
  form.setAttribute("aria-busy", "true");
  if (isChat(kind)) paintChat();
  try {
    const data = await request(apiRoot + "/studio", {body: {...media, kind: kind === "private" ? "chat" : kind, prompt, model, agent: agentId, session: kind === "chat" ? chatSession : undefined, private: kind === "private", history, mode: kind === "video" ? selected("studio-mode") || media.mode : undefined}});
    const job = data.job || data;
    if (!job.id) throw new Error("FadedAI returnerede ikke en opgave.");
    if (isChat(kind) && revision !== state.chatRevision[kind]) {
      state.retiredChatJobs.add(job.id);
      rememberJob(job);
      return;
    }
    if (isChat(kind)) {
      state.chat[kind].push({role: "user", content: prompt});
      state.chatJobs[kind].add(job.id);
      state.pendingChat.set(job.id, {kind, model, agent: agentName, agentId});
    }
    rememberJob({...job, kind, private: kind === "private"});
    if (!isChat(kind)) {
      mediaFlow?.accept(kind, media);
      trackCallJob(job);
      if (state.currentProject?.kind === kind) showPreviousProject(null);
      refreshProjects();
    }
    if (state.page === kind) {
      if ($("studio-input").value.trim() === prompt) $("studio-input").value = "";
      paintChat(true);
    } else if (studioDrafts.get(kind)?.trim() === prompt) studioDrafts.delete(kind);
    paintAllJobs();
  } catch (error) {
    toast(error.message);
  } finally {
    state.busy.delete(key);
    if (state.page === kind) {
      if (isChat(kind)) paintChat();
      else $("studio-submit").disabled = false;
    }
    form.setAttribute("aria-busy", "false");
  }
}

function appendRepairTurn(node) {
  const thread = $("repair-thread");
  thread.querySelector(".chat-empty")?.remove();
  thread.append(node);
  thread.scrollTop = thread.scrollHeight;
}

function diagnosticCards(checks) {
  const list = elem("div", "diagnostic-grid"), healthy = elem("details", "diagnostic-ok");
  const good = elem("div", "diagnostic-grid");
  const attention = {low:"Lav kapacitet", warning:"Tjek dette", unavailable:"Ikke tilgængelig", missing:"Mangler", failed:"Fejl"};
  for (const check of checks) {
    if (!check) continue;
    const title = typeof check === "string" ? check : check.title || check.name;
    const copy = check.detail || check.result;
    if (!title && !copy) continue;
    const card = elem("div", "diagnostic-card");
    const line = elem("div", "split");
    if (title) line.append(elem("strong", "", title));
    if (Object.hasOwn(attention, check.state)) {
      line.append(elem("small", "", attention[check.state]));
      card.classList.add("diagnostic-attention");
    }
    card.append(line);
    if (typeof copy === "string") card.append(elem("p", "", copy));
    (check.state === "ready" ? good : list).append(card);
  }
  if (good.childElementCount) {
    healthy.append(elem("summary", "", "Normale målinger · " + good.childElementCount), good);
    healthy.open = !list.childElementCount; list.append(healthy);
  }
  return list;
}

function paintRepairReview(job) {
  const panel = $("pc-review"), summary = $("pc-review-status");
  if (panel.hidden || !state.repairReview) return;
  if (!job) {
    $("pc-review-result")?.removeAttribute("data-stamp");
    summary.textContent = "Mangler svar på den godkendte rettelse. Tjek Aktivitet, før du prøver igen.";
    return;
  }
  const done = terminalStates.has(job.state);
  const verified = done && job.state === "ready" && job.result?.verified === true && job.result?.afterState === "ready";
  const label = verified ? "Efterkontrol bestået" : !done ? "Arian arbejder" :
    job.state === "cancelled" ? "Stoppet" : "Kræver gennemgang";
  const card = $("pc-review-result");
  if (!card || card.dataset.job !== job.id) return;
  const stamp = JSON.stringify([job.state,job.summary,job.steps,job.result]);
  if (stamp === card.dataset.stamp) return;
  card.dataset.stamp = stamp;
  const title = elem("div","split");
  title.append(elem("strong","",job.title), tag(verified ? "verified" : done ? "needsInput" : "working",label));
  card.replaceChildren(title);
  const stages = elem("ol","repair-timeline");
  for (const step of asArray(job.steps)) if (typeof step === "string") stages.append(elem("li","",step));
  card.append(stages, elem("p","",job.summary || job.detail));
  if (job.result?.observation) card.append(elem("small","muted","Efter måling · " + job.result.observation));
  summary.textContent = done ? "Kun den godkendte rettelse blev behandlet." : "Følg den godkendte rettelse her.";
  if (done) {
    state.repairReview = null;
    card.append(button("Tjek PC’en igen","secondary",inspectPC));
  }
}

async function inspectPC() {
  const trigger = $("review-pc-health"), panel = $("pc-review"), content = $("pc-review-content");
  const summary = $("pc-review-status"), close = $("close-pc-review");
  if (trigger.disabled) return;
  state.repairReview = null;
  panel.hidden = false;
  trigger.disabled = close.disabled = true;
  summary.textContent = "Arian læser PC’ens aktuelle målinger…";
  content.replaceChildren(); panel.focus();
  // Diagnostics run outside any selected agent task. Never include chat history,
  // case IDs or references with this read-only request or its separate approval.
  const call = body => request(apiRoot + "/repair", {body});
  try {
    const report = await call({action:"inspectDesktop"});
    const checked = new Date().toLocaleTimeString("da-DK",{hour:"2-digit",minute:"2-digit"});
    summary.textContent = "Kontrolleret " + checked + " · " + report.reply;
    const suggested = report.recommended;
    const run = async (action, guided = false) => {
      if (trigger.disabled) return;
      trigger.disabled = close.disabled = true;
      const buttons = content.querySelectorAll("button");
      buttons.forEach(item => item.disabled = true);
      let approved = false;
      try {
        const preview = await call(guided ? {action:"reviewGuided", target:action.id} : {action:action.id, target:action.target});
        const proposal = preview.confirmation;
        if (!proposal?.id || (guided && (!proposal.guided || proposal.action !== action.id))) {
          summary.textContent = "Forslaget kunne ikke kontrolleres. Tjek PC’en igen."; return;
        }
        if (!await confirmAction(proposal.title || action.title, proposal.detail || proposal.summary || preview.reply)) {
          if (guided) {
            const receipt = await call({action:"declineGuided", target:proposal.id});
            summary.textContent = receipt.reply;
          }
          return;
        }
        approved = true;
        summary.textContent = "Afventer kvittering på din godkendelse…";
        const result = await call({confirmation:proposal.id});
        if (result.job) { rememberJob(result.job); paintAllJobs(); }
        if (guided && result.job?.id === proposal.id && result.job?.guided) {
          state.repairReview = result.job.id;
          const card = elem("div","repair-proposal stack");
          card.id = "pc-review-result"; card.dataset.job = result.job.id;
          content.replaceChildren(card);
          paintRepairReview(result.job);
        } else summary.textContent = result.reply + " Se Aktivitet og tjek derefter PC’en igen.";
      } catch (error) {
        summary.textContent = approved ? "Udfaldet er ukendt. Se Aktivitet og tjek PC’en før et nyt forsøg." : error.message;
      } finally {
        trigger.disabled = close.disabled = false;
        buttons.forEach(item => item.disabled = approved);
        if (approved) panel.focus({preventScroll:true});
      }
    };
    if (suggested) {
      const card = elem("div", "repair-proposal stack");
      card.append(elem("small", "eyebrow", "Arians forslag"),
        elem("h3", "", suggested.title), elem("p", "", suggested.observation),
        elem("p", "muted", suggested.detail), elem("small", "", "Efterkontrol · " + suggested.verification));
      if (suggested.history) card.append(elem("small","muted",suggested.history));
      card.append(button("Gennemgå rettelsen", "primary", () => run(suggested, true)));
      content.append(card);
    }
    content.append(diagnosticCards(asArray(report.checks)));
    const offered = elem("div", "button-row");
    const allowed = new Set(["startImages","releaseImageMemory","startSearch","retryImage","openStorage","openTaskManager","closeApp"]);
    for (const action of asArray(report.actions)) {
      if (!allowed.has(action.id) || !action.title || suggested?.id === action.id) continue;
      offered.append(button(action.title, "secondary", () => run(action)));
    }
    if (offered.childElementCount) {
      const more = elem("details","diagnostic-ok");
      more.append(elem("summary","","Andre muligheder · gennemgå inden godkendelse"), offered);
      content.append(more);
    }
  } catch (error) {
    summary.textContent = "Kontrollen kunne ikke gennemføres. " + error.message;
  } finally { trigger.disabled = close.disabled = false; }
}

function repairActions(actions, parent) {
  const row = elem("div", "button-row");
  for (const action of asArray(actions)) {
    if (!action?.id || !action.title) continue;
    const control = button(action.title, "secondary", async () => {
      control.disabled = true;
      try {
        await sendRepair({action: action.id, target: action.target, confirmation: action.confirmation ? undefined : action.confirmationId});
      } finally {
        control.disabled = false;
      }
    });
    if (action.detail) control.title = action.detail;
    row.append(control);
  }
  if (row.childElementCount) parent.append(row);
}

function appendResearchSources(parent, sources) {
  const items = elem("ul", "assistant-sources");
  for (const source of asArray(sources).slice(0, 10)) {
    const target = sourceLink({sourceUrl: source?.url, source: source?.title || "Kilde"});
    if (!target) continue;
    const item = elem("li");
    item.append(target);
    items.append(item);
  }
  if (items.childElementCount) parent.append(items);
}

function writeRepairResult(data) {
  if (data.agentTask) work?.select(data.agentTask);
  if (data.memoryChanged) work?.memory().catch(() => {});
  const proposal = data.confirmation;
  const reply = data.reply || data.detail || proposal?.summary || "FadedAI har gennemgået opgaven.";
  state.repair.push({role: "assistant", content: reply});
  const bubble = chatBubble("assistant", reply, state.call ? "Arian · FadedAI" : "FadedAI");
  if (data.model) bubble.append(elem("small", "muted", "Lokal model · " + data.model));
  agenda?.render(data, bubble);
  cases?.render(data);
  if (data.textHelper) {
    const panel = $("desktop-helpers");
    const open = elem("button", "button secondary", "Lav tekstværktøj");
    open.onclick = () => { $("arian-tools").open = true; panel.open = true; panel.scrollIntoView({block:"center"}); };
    bubble.append(open);
  }
  if (data.performance) {
    const panel = $("desktop-performance");
    const open = elem("button", "button secondary", "Åbn PC-målingen");
    open.onclick = () => { $("arian-tools").open = true; panel.open = true; panel.scrollIntoView({block: "center"}); panel.querySelector("input")?.focus(); };
    bubble.append(open);
  }
  if (data.microphoneCheck) window.FadedMicrophoneCheck?.mount(bubble, () => Boolean(state.call));
  addReleaseLink(bubble, data.officialURL || proposal?.candidate?.releaseURL);
  appendResearchSources(bubble, data.sources);
  if (asArray(data.checks).length) {
    bubble.append(diagnosticCards(data.checks));
  }
  if (proposal?.id) {
    state.voicePaused = true;
    const approvalDetail = proposal.detail || proposal.summary || reply;
    const approval = elem("div", "button-row");
    const accept = button(proposal.title || "Gennemgå og godkend", "primary", async () => {
      if (!await confirmAction(proposal.title || "Godkend rettelsen", approvalDetail)) return;
      accept.disabled = true;
      reject.disabled = true;
      const done = await sendRepair({confirmation: proposal.id});
      if (!done) {
        accept.disabled = false;
        reject.disabled = false;
      }
    });
    const reject = button("Spring over", "subtle", () => {
      accept.disabled = true;
      reject.disabled = true;
      state.voicePaused = false;
      if (state.call && !state.playback && !state.speech) startCapture();
    });
    approval.append(accept, reject);
    bubble.append(approval);
  }
  repairActions(data.actions, bubble);
  if (data.ciJob) {
    trackCallJob(data.ciJob, "ci");
    showCIJob(data.ciJob);
  }
  if (data.ciJob || data.linkPage === "ci") {
    const row = elem("div", "button-row");
    row.append(link("Se GitHub-build", "#builds", "secondary"));
    bubble.append(row);
  }
  appendRepairTurn(bubble);
  if (data.job) {
    trackCallJob(data.job);
    rememberJob({...data.job, kind: data.job.kind || "repair", fromRepair: true});
    if (data.job.kind === "window") followLiveWindow(data.job);
    paintAllJobs();
  }
  return reply;
}

async function sendRepair(body) {
  if (state.busy.has("repair")) return false;
  const history = formHistory(state.repair);
  let media;
  try {
    media = body.message ? mediaFlow?.assistantFields() || {} : {};
  } catch (error) {
    toast(error.message);
    return false;
  }
  state.busy.add("repair");
  $("repair-form").setAttribute("aria-busy", "true");
  $("repair-form").querySelector("button").disabled = true;
  $("improve-models").disabled = $("improve-desktop").disabled = true;
  const improvement = {improveModels: "Forbedr modelvalg", improveDesktop: "Forbedr FadedAI"}[body.action];
  const requestLabel = body.message || improvement;
  if (requestLabel) {
    state.repair.push({role: "user", content: requestLabel});
    appendRepairTurn(chatBubble("user", requestLabel));
  }
  const progress = improvement ? elem("p", "muted", body.action === "improveModels" ? "Arian undersøger de lokale modeller…" : "Arian undersøger FadedAI på din PC…") : null;
  if (progress) {
    progress.setAttribute("role", "status");
    appendRepairTurn(progress);
  }
  try {
    const draft = body.message && agenda?.current();
    const choice = agenda?.choose(body.message);
    const target = body.message && companion?.target();
    const response = await request(apiRoot + "/repair", {body: {
      ...(draft ? {agenda: draft} : {}), ...(target ? {companionTarget: target} : {}),
      ...(cases?.active() ? {caseId: cases.active()} : {}), ...body, ...media,
      ...(work?.active() ? {agentTask: work.active()} : {}),
      ...(choice ? {action: "agenda-draft", agenda: choice} : {}), history
    }});
    state.voicePaused = false;
    const reply = writeRepairResult(response);
    if (media.references?.length && response.job && ["image", "video", "song"].includes(response.job.kind)) mediaFlow?.accept("assistant", media);
    if (response.job || response.confirmation || body.confirmation) refreshProjects();
    if (state.call) speakReply(reply);
    return true;
  } catch (error) {
    appendRepairTurn(chatBubble("status", error.message, "Reparationsstatus"));
    if (state.call) {
      state.voicePaused = false;
      $("voice-status").textContent = "Samtalen venter. Prøv mikrofonen igen.";
      updateVoiceButton();
    }
    return false;
  } finally {
    state.busy.delete("repair");
    progress?.remove();
    $("improve-models").disabled = $("improve-desktop").disabled = false;
    $("repair-form").setAttribute("aria-busy", "false");
    $("repair-form").querySelector("button").disabled = false;
    updateVoiceButton();
  }
}

async function runStartup(action) {
  if (state.busy.has("startup")) return;
  if (action === "rollback" && !await confirmAction("Rul Windows-appen tilbage", "FadedAI vælger den tidligere Windows-version. Åbn derefter appen igen fra skrivebordet.")) return;
  if (action === "stop" && !await confirmAction("Sluk FadedAI?", "iPhone mister forbindelsen til PC-tjenesten, indtil du tænder FadedAI igen. Computeren bliver ved med at køre.")) return;
  state.busy.add("startup");
  $("power").disabled = true;
  const controls = Array.from(document.querySelectorAll("[data-start]"));
  controls.forEach(node => { node.disabled = true; });
  $("helper-status").textContent = action === "stop" ? "Tjekker, om FadedAI kan slukkes…" : "Arbejder med FadedAIs opstart…";
  try {
    const data = await request(apiRoot + "/start", {body: {action}});
    if (data.startup && state.status) state.status.startup = data.startup;
    const outcome = data.detail || data.startup?.detail || "FadedAI tjekker opstarten.";
    toast(outcome);
    if (data.job) rememberJob({...data.job, kind: "repair"});
  } catch (error) {
    toast(error.message);
  } finally {
    state.busy.delete("startup");
    paintStatus();
    await refreshStatus();
  }
}

async function loadWindows() {
  if (state.busy.has("windows")) return;
  state.busy.add("windows");
  $("load-windows").disabled = true;
  try {
    const data = await request(apiRoot + "/windows");
    fillChoices($("window-picker"), asArray(data.windows).map(window => ({id: String(window.id), name: window.title || window.name})), "Vælg et vindue");
    if (!data.windows?.length) toast("FadedAI fandt ingen tilgængelige vinduer.");
  } catch (error) {
    toast(error.message);
  } finally {
    state.busy.delete("windows");
    $("load-windows").disabled = !state.status?.windowsAvailable;
  }
}

async function startWindow(event) {
  event.preventDefault();
  if (state.busy.has("startWindow")) return;
  const window = $("window-picker").value;
  const goal = $("window-goal").value.trim();
  if (!window || !goal) return;
  state.busy.add("startWindow");
  $("start-window").disabled = true;
  try {
    const data = await request(apiRoot + "/windows", {body: {window, goal}});
    const job = {...(data.job || data), kind: "window"};
    trackCallJob(job);
    rememberJob(job);
    followLiveWindow(job);
    paintAllJobs();
    $("window-goal").value = "";
  } catch (error) {
    toast(error.message);
  } finally {
    state.busy.delete("startWindow");
    $("start-window").disabled = !state.status?.windowsAvailable;
  }
}

function updateVoiceButton() {
  const active = state.call;
  const shortcut = $("call-shortcut");
  $("voice-call").textContent = active ? "Afslut opkald" : "Start stemmesamtale";
  $("voice-call").setAttribute("aria-pressed", String(active));
  shortcut.disabled = !active && $("voice-call").disabled;
  shortcut.setAttribute("aria-pressed", String(active));
  shortcut.title = active ? $("voice-status").textContent : shortcut.disabled ? "Stemmesamtalen er ikke klar på denne PC" : "";
  shortcut.setAttribute("aria-label", active ? "Afslut opkald" : "Ring til FadedAI");
  $("home-call").disabled = shortcut.disabled;
  $("home-call").textContent = active ? "Afslut opkald" : "Ring til Arian";
  $("call-shortcut-label").textContent = active ? "Afslut opkald" : "Ring til FadedAI";
  const status = $("call-shortcut-status");
  status.hidden = !active;
  status.textContent = $("voice-status").textContent;
  $("voice-resume").hidden = !active || state.voicePaused || state.voicePending || state.busy.has("repair");
  $("voice-resume").textContent = callSpeaking() ? "Afbryd og tal" :
    state.capture?.turn || state.capture?.recorder?.state === "recording" ? "Send det, jeg sagde" : "Tal igen";
  placeArian();
}

function voiceLabel(message) {
  $("voice-status").textContent = message;
  updateVoiceButton();
}

function stopCapture(capture, send) {
  if (!capture) return;
  capture.send = send;
  clearInterval(capture.clock);
  capture.probe?.abort();
  capture.turn?.stop();
  if (capture.context?.state !== "closed") capture.context?.close().catch(() => {});
  capture.stream?.getTracks().forEach(track => track.stop());
  if (capture.recorder?.state === "recording") capture.recorder.stop();
  if (state.capture === capture) state.capture = null;
  if (send && capture.turn) {
    const audio = capture.turn.audio();
    if (audio) transcribe([audio], "audio/wav");
    else voiceLabel("Jeg hørte ingen ord. Tryk Tal igen for at prøve.");
  }
}

function callSpeaking() {
  return state.playback?.key === "call" || Boolean(state.speech);
}

function announceSpeech() {
  const canInterrupt = state.capture?.turn && state.capture.stream?.getAudioTracks()[0]?.getSettings().echoCancellation;
  voiceLabel(canInterrupt ? "Arian taler · du kan afbryde ved at tale." : "Arian taler…");
}

function interruptReply() {
  if (state.playback?.key === "call") stopSpeaking();
  if (state.speech) {
    state.speech = null;
    window.speechSynthesis?.cancel();
  }
}

function endCall() {
  if (!state.call) return;
  state.call = false;
  state.callEpoch += 1;
  state.voicePaused = false;
  state.voicePending = false;
  state.callJobs.clear();
  state.callUpdates.clear();
  stopCapture(state.capture, false);
  stopSpeaking();
  if (state.speech) {
    state.speech = null;
    window.speechSynthesis?.cancel();
  }
  voiceLabel("Stemmesamtalen er afsluttet.");
}

function toggleCall() {
  if (state.call) return endCall();
  if ($("voice-call").disabled) return;
  stopSpeaking();
  state.call = true;
  state.voicePaused = false;
  startCapture();
}

function trackCallJob(job, scope = "task") {
  if (!state.call || !job?.id) return;
  state.callJobs.set(scope + ":" + job.id, callSnapshot(job));
}

function callSnapshot(job) {
  return {state: job.state, phase: job.phase, canPush: Boolean(job.canPush), monitoring: Boolean(job.monitoring),
    buildState: job.build?.conclusion || job.build?.status};
}

function reportCallProgress(job, scope = "task") {
  const key = scope + ":" + job.id;
  const previous = state.callJobs.get(key);
  if (!state.call || !previous) return;
  const next = callSnapshot(job);
  if (Object.keys(next).every(field => next[field] === previous[field])) return;
  state.callJobs.set(key, next);
  const title = job.title || (scope === "ci" ? "GitHub-buildet" : "Opgaven");
  let message = "";
  if (next.canPush && !previous.canPush) message = "Forslaget til GitHub-rettelsen er klar. Du kan se ændringen og kontrollen under GitHub-builds.";
  else if (next.monitoring && !previous.monitoring) message = "Rettelsen er sendt til GitHub. Jeg følger det nye build.";
  else if (previous.monitoring && ["success", "failure", "cancelled", "timed_out"].includes(next.buildState)) {
    message = next.buildState === "success" ? "GitHub meldte, at buildet bestod. Du kan se downloadlinkene under GitHub-builds." :
      next.buildState === "cancelled" ? "GitHub-buildet blev afbrudt." : "GitHub har meldt fejl i det nye build. Du kan se fejlen under GitHub-builds.";
  }
  else if (["ready", "completed", "succeeded", "done", "passed"].includes(next.state)) message = title + " er færdig. Du kan se resultatet i appen.";
  else if (next.state === "pushed" && previous.state !== "pushed") message = "Rettelsen er sendt til GitHub. Du kan følge det nye build i appen.";
  else if (["failed", "error", "blocked", "needsInput"].includes(next.state)) message = title + " kræver hjælp. Jeg har lagt status og detaljer i appen.";
  else if (["cancelled", "stopped"].includes(next.state)) message = title + " er stoppet.";
  else if (previous.state === "queued" && ["running", "working", "rendering"].includes(next.state)) message = title + " er gået i gang.";
  else if (next.state === "testing" && previous.state !== "testing") message = "Rettelsen er klar til den lokale kontrol. Jeg kører testen nu.";
  else if (scope === "ci" && next.phase === "diagnosis" && previous.phase !== "diagnosis") message = "Jeg har hentet buildloggen og leder efter årsagen til fejlen.";
  else if (scope === "ci" && next.phase === "proposal" && previous.phase !== "proposal") message = "Jeg gennemgår kildekoden for at finde en rettelse.";
  if ((terminalStates.has(next.state) && !next.monitoring) || ["needsEvidence", "blocked"].includes(next.state)) state.callJobs.delete(key);
  if (!message) return;
  const bubble = chatBubble("status", message, "Opgavestatus");
  if (job.kind === "research" && next.state === "ready") {
    const result = jobResult(job);
    if (result.text) {
      const details = elem("details");
      details.append(elem("summary", "", "Se researchresultatet"), elem("p", "job-result", result.text));
      appendResearchSources(details, result.sources);
      bubble.append(details);
    }
  }
  appendRepairTurn(bubble);
  state.callUpdates.set(key, message);
  maybeSpeakCallUpdate();
}

function maybeSpeakCallUpdate(idleCapture = null) {
  if (!state.call || state.voicePaused || state.voicePending || state.playback || state.speech || state.busy.has("repair")) return false;
  if (state.capture && state.capture !== idleCapture) return false;
  const pending = state.callUpdates.entries().next().value;
  if (!pending) return false;
  const [key, message] = pending;
  state.callUpdates.delete(key);
  speakReply(message);
  return true;
}

async function transcribe(chunks, mime) {
  if (!chunks.length || !state.call) return;
  const epoch = state.callEpoch;
  state.voicePending = true;
  voiceLabel("Omsætter din tale til tekst…");
  const file = new Blob(chunks, {type: mime || "audio/webm"});
  const extension = file.type.includes("ogg") ? "ogg" : file.type.includes("wav") ? "wav" : "webm";
  const form = new FormData();
  form.append("file", file, "fadedai-samtale." + extension);
  let submitted = false;
  try {
    const data = await request(apiRoot + "/voice/transcribe", {body: form});
    if (!state.call || state.callEpoch !== epoch) return;
    state.voicePending = false;
    const text = data.text?.trim();
    if (!text) {
      voiceLabel("Jeg hørte ingen ord. Tryk Tal igen for at prøve.");
      return;
    }
    voiceLabel("FadedAI undersøger det…");
    submitted = true;
    await sendRepair({message: text});
  } catch (error) {
    if (state.call && state.callEpoch === epoch) voiceLabel(error.message);
  } finally {
    if (state.callEpoch === epoch && !submitted) {
      state.voicePending = false;
      updateVoiceButton();
    }
  }
}

async function startCapture(monitor = false) {
  if (!state.call || state.capture || state.voicePending || state.voicePaused) return;
  if (!monitor && (state.playback || state.speech || state.busy.has("repair"))) return;
  const capture = {send: false, stream: null, recorder: null, context: null, clock: null, epoch: state.callEpoch};
  state.capture = capture;
  if (!monitor) voiceLabel("Åbner mikrofonen…");
  try {
    const stream = await navigator.mediaDevices.getUserMedia({audio: {echoCancellation: true, noiseSuppression: true}, video: false});
    capture.stream = stream;
    if (state.capture !== capture || !state.call) {
      stopCapture(capture, false);
      return;
    }
    try {
      capture.context = new AudioContext({sampleRate: 16000});
      capture.probe = new AbortController();
      capture.turn = FadedCallTurn.detector({
        speaking: callSpeaking,
        canInterrupt: () => stream.getAudioTracks()[0]?.getSettings().echoCancellation === true,
        interrupt: interruptReply,
        listening: () => voiceLabel("Lytter til dig…"),
        update: () => maybeSpeakCallUpdate(capture),
        classify: tail => request(apiRoot + "/voice/turn", {body: tail, signal: capture.probe.signal}),
        finished: send => {
          if (state.capture !== capture) return;
          stopCapture(capture, send);
          if (!send && !maybeSpeakCallUpdate()) {
            if (state.callJobs.size) startCapture();
            else voiceLabel("Jeg hørte ingen tale. Tryk Tal igen for at prøve.");
          }
        }
      });
      await FadedCallTurn.connect(capture.context, stream, capture.turn);
      if (state.capture === capture) {
        if (state.playback?.started || state.speech) announceSpeech();
        else if (!callSpeaking()) voiceLabel("Lytter…");
      }
      return;
    } catch {
      capture.turn?.stop();
      capture.turn = null;
      if (capture.context?.state !== "closed") await capture.context?.close().catch(() => {});
      capture.context = null;
      if (state.capture !== capture || !state.call) return;
      if (callSpeaking()) {
        stopCapture(capture, false);
        updateVoiceButton();
        return;
      }
    }
    const chunks = [];
    const recorder = new MediaRecorder(stream);
    capture.recorder = recorder;
    recorder.addEventListener("dataavailable", event => {
      if (event.data.size) chunks.push(event.data);
    });
    recorder.addEventListener("stop", () => {
      if (capture.send && capture.epoch === state.callEpoch) transcribe(chunks, recorder.mimeType);
    }, {once: true});
    recorder.start();
    voiceLabel("Lytter…");
    const started = performance.now();
    const limit = started + 30000;
    let heard = false;
    let lastVoice = 0;
    let speechStreak = 0;
    let samples;
    let analyser;
    try {
      const context = new AudioContext();
      capture.context = context;
      analyser = context.createAnalyser();
      analyser.fftSize = 1024;
      samples = new Float32Array(analyser.fftSize);
      context.createMediaStreamSource(stream).connect(analyser);
      await context.resume();
    } catch {
      analyser = null;
    }
    if (state.capture !== capture || !state.call) return;
    capture.clock = setInterval(() => {
      const now = performance.now();
      if (analyser) {
        analyser.getFloatTimeDomainData(samples);
        const rms = Math.sqrt(samples.reduce((sum, item) => sum + item * item, 0) / samples.length);
        if (rms > 0.022) {
          if (++speechStreak >= 2) {
            heard = true;
            lastVoice = now;
          }
        } else {
          speechStreak = 0;
        }
      }
      if (analyser && !heard && !speechStreak && now - started >= 800 && maybeSpeakCallUpdate(capture)) return;
      if ((heard && now - lastVoice > 1450) || now >= limit) {
        const send = heard || !analyser;
        stopCapture(capture, send);
        if (!send && !maybeSpeakCallUpdate()) {
          if (state.callJobs.size) startCapture();
          else voiceLabel("Jeg hørte ingen tale. Tryk Tal igen for at prøve.");
        }
      }
    }, 100);
  } catch {
    stopCapture(capture, false);
    if (state.call) voiceLabel("Mikrofonen kunne ikke åbnes. Tjek appens mikrofontilladelse.");
  }
}

function resumeAfterReply() {
  if (!state.call) return;
  if (state.voicePaused) voiceLabel("Samtalen venter på, at du gennemgår rettelsen.");
  else if (state.capture) voiceLabel("Lytter…");
  else if (!maybeSpeakCallUpdate()) startCapture();
}

function updateSpeechButtons() {
  for (const control of document.querySelectorAll("[data-speech-key]")) {
    const active = control.dataset.speechKey === state.playback?.key;
    const label = active ? state.playback.started ? "Stop oplæsning" : "Stop klargøring" : control.dataset.speechLabel;
    if (control.textContent !== label) control.textContent = label;
    if (control.dataset.speechName) control.setAttribute("aria-label", label + " · " + control.dataset.speechName);
  }
}

function releaseSpeechAudio(playback) {
  if (!playback.audio) return;
  playback.audio.pause();
  playback.audio.removeAttribute("src");
  URL.revokeObjectURL(playback.url);
  playback.audio = null;
}

function stopSpeaking() {
  const playback = state.playback;
  if (!playback) return;
  state.playback = null;
  playback.controller.abort();
  releaseSpeechAudio(playback);
  updateSpeechButtons();
  if (playback.key.startsWith("voice:")) voiceFeedback();
}

function speechChunks(text, conversational = false) {
  const chars = Array.from(text.trim());
  const chunks = [];
  for (let start = 0; start < chars.length;) {
    let end = Math.min(start + 450, chars.length);
    let firstSentence = 0;
    if (conversational && start === 0 && chars.length > 150) {
      firstSentence = chars.findIndex((ch, index) => index >= 24 && index <= 150 && /\s/u.test(ch) && /[.!?]/u.test(chars[index - 1]));
    }
    if (firstSentence > 0) end = firstSentence;
    else if (end < chars.length) {
      let wordBoundary;
      for (let cursor = end; cursor > start + 225; cursor -= 1) {
        if (!/\s/u.test(chars[cursor])) continue;
        wordBoundary ??= cursor;
        if (/[.!?]/u.test(chars[cursor - 1])) {
          wordBoundary = cursor;
          break;
        }
      }
      end = wordBoundary ?? end;
    }
    const part = chars.slice(start, end).join("").trim();
    if (part) chunks.push(part);
    start = end;
  }
  return chunks;
}

async function playVoiceText(playback, text, voice, onStart) {
  const {signal} = playback.controller;
  const parts = speechChunks(text, playback.key === "call");
  const synthesize = part => request(apiRoot + "/voice/speak", {body: {text: part, voice}, binary: true, signal})
    .then(file => ({file}), error => ({error}));
  let prepared;
  for (let index = 0; index < parts.length; index++) {
    const {file, error} = await (prepared || synthesize(parts[index]));
    if (error) throw error;
    prepared = null;
    signal.throwIfAborted();
    const url = URL.createObjectURL(file);
    const audio = new Audio(url);
    playback.audio = audio;
    playback.url = url;
    let abort;
    try {
      await new Promise((resolve, reject) => {
        abort = () => reject(signal.reason);
        signal.addEventListener("abort", abort, {once: true});
        audio.onended = resolve;
        audio.onerror = () => reject(new Error("Lyden kunne ikke afspilles. Prøv stemmen igen."));
        audio.play().then(() => {
          if (signal.aborted) return;
          if (index + 1 < parts.length && playback.key === "call") prepared = synthesize(parts[index + 1]);
          if (!playback.started) {
            playback.started = true;
            onStart();
          }
        }, reject);
      });
    } finally {
      audio.onended = null;
      audio.onerror = null;
      signal.removeEventListener("abort", abort);
      releaseSpeechAudio(playback);
    }
  }
}

async function playManualSpeech(key, text, voice, previewName) {
  if (state.call || state.capture) return;
  const toggled = state.playback?.key === key;
  stopSpeaking();
  if (toggled) return;
  if (!text?.trim()) return;
  const playback = {key, controller: new AbortController()};
  state.playback = playback;
  if (previewName) voiceFeedback("Gør " + previewName + " klar til afspilning…");
  updateSpeechButtons();
  try {
    await playVoiceText(playback, text, voice, () => {
      if (previewName) voiceFeedback("Afspiller " + previewName + "…");
      updateSpeechButtons();
    });
    if (previewName) voiceFeedback();
  } catch (error) {
    if (!playback.controller.signal.aborted) {
      if (previewName) voiceFeedback(error.message, true);
      else toast(error.message);
    }
  } finally {
    if (state.playback === playback) state.playback = null;
    updateSpeechButtons();
  }
}

function speakLocally(text) {
  const synth = window.speechSynthesis;
  const voices = synth?.getVoices().filter(voice => voice.localService) || [];
  const voice = voices.find(voice => voice.lang.toLowerCase().startsWith("da"));
  if (!voice) {
    voiceLabel(state.voicePaused ? "Gennemgå rettelsen for at fortsætte." : "Svaret står i samtalen. Tryk Tal igen for at fortsætte.");
    return;
  }
  const utterance = new SpeechSynthesisUtterance(text);
  utterance.voice = voice;
  utterance.lang = voice.lang;
  state.speech = utterance;
  announceSpeech();
  startCapture(true);
  const finished = () => {
    if (state.speech !== utterance) return;
    state.speech = null;
    resumeAfterReply();
  };
  utterance.onend = finished;
  utterance.onerror = finished;
  synth.speak(utterance);
}

const ciStates = {
  in_progress: ["Kører", "working"], pending: ["Venter", "queued"], requested: ["Venter", "queued"],
  success: ["Bestået", "ready"], failure: ["Fejl", "failed"], timed_out: ["Tidsgrænse", "failed"],
  completed: ["Færdig", "ready"], review: ["Klar til gennemgang", "ready"],
  proposed: ["Klar til gennemgang", "ready"], needsReview: ["Klar til gennemgang", "ready"],
  reviewReady: ["Klar til gennemgang", "ready"], needsEvidence: ["Kræver flere oplysninger", "needsInput"],
  diagnosing: ["Undersøger fejlen", "working"], inspecting: ["Undersøger fejlen", "working"],
  collecting: ["Henter buildloggen", "working"], reading: ["Henter buildloggen", "working"],
  preparing: ["Forbereder en rettelse", "working"], checking: ["Kontrollerer", "working"],
  fixing: ["Retter i en kopi", "working"], testing: ["Tester", "working"],
  pushing: ["Sender til GitHub", "working"], pushed: ["Sendt til GitHub", "ready"],
  watching: ["Følger næste build", "working"], monitoring: ["Følger næste build", "working"],
  blocked: ["Kræver hjælp", "needsInput"],
};
const activeCI = new Set(["queued", "pending", "in_progress", "requested", "starting", "running", "working",
  "collecting", "reading", "diagnosing", "inspecting", "preparing", "checking", "fixing", "testing", "pushing", "watching", "monitoring"]);

function paintCIState(node, status) {
  const [label, tone] = ciStates[status] || labeledState(status);
  setTag(node, tone, label);
}

function addCILink(parent, url, title) {
  const target = sourceLink({sourceUrl: url, source: title});
  if (!target || new URL(target.href).origin !== "https://github.com") return;
  target.className = "button subtle";
  parent.append(target);
}

function paintCIBuild(build, idle = "Der er ingen buildstatus at vise.") {
  const stateTag = $("ci-build-state");
  const failures = $("ci-build-failures");
  const links = $("ci-build-links");
  const status = build?.conclusion || build?.status;
  const failed = asArray(build?.failures);
  $("ci-latest-title").textContent = build?.number ? "Build " + build.number : "Seneste build";
  paintCIState(stateTag, failed.length && !build?.conclusion ? "failure" : status);
  if (failed.length && !build?.conclusion) setTag(stateTag, "needsInput", "Et job har meldt fejl");
  const activeStep = asArray(build?.jobs).find(job => job.step)?.step;
  const revision = build?.commit || build?.sha;
  $("ci-build-detail").textContent = build ?
    [typeof revision === "string" ? "Commit " + revision.slice(0, 10) : "", activeStep].filter(Boolean).join(" · ") : idle;
  failures.replaceChildren();
  for (const failure of failed) {
    const text = typeof failure === "string" ? failure :
      [failure?.name, asArray(failure?.steps).join(", ") || failure?.detail].filter(Boolean).join(" · ");
    if (text) failures.append(elem("li", "", text));
  }
  failures.hidden = !failures.childElementCount;
  links.replaceChildren();
  addCILink(links, build?.url, "Åbn build på GitHub");
  for (const download of asArray(build?.downloads)) {
    addCILink(links, download?.url, /ram|memory/i.test(download?.name || "") ? "Hent AltStore-IPA med ekstra RAM" : download?.name || "Hent IPA");
  }
}

function ciEvidence(job, field, title, display) {
  const source = job[field];
  if (!asArray(source).length) return;
  const container = elem("section", "stack");
  const list = elem("ul", "ci-checks");
  for (const entry of source) {
    const text = typeof entry === "string" ? entry : display(entry);
    if (text) list.append(elem("li", "", text));
  }
  if (!list.childElementCount) return;
  container.append(elem("h3", "", title), list);
  $("ci-evidence").append(container);
}

function showCIJob(job) {
  if (!job?.id) return;
  state.ciJob = job;
  if (job.build && (!state.ci?.build || !state.ci.build.number || job.build.number >= state.ci.build.number)) paintCIBuild(job.build);
  reportCallProgress(job, "ci");
  const badge = $("ci-state");
  badge.hidden = false;
  const stages = {evidence: "reading", diagnosis: "diagnosing", proposal: "fixing"};
  paintCIState(badge, job.canPush ? "review" : job.state === "working" ? stages[job.phase] || job.state : job.state);
  const detail = job.detail || job.summary || "Venter på status fra FadedAI.";
  if ($("ci-feedback").textContent !== detail) $("ci-feedback").textContent = detail;
  $("ci-evidence").replaceChildren();
  if (job.engine) $("ci-evidence").append(elem("p", "muted", "Kodeværktøj · " + job.engine));
  if (job.summary && job.summary !== detail) $("ci-evidence").append(elem("p", "muted", job.summary));
  ciEvidence(job, "checks", "Kontroller", check =>
    [check?.label || check?.title || check?.name || check?.command, check?.detail || check?.result || check?.status].filter(Boolean).join(" · "));
  ciEvidence(job, "files", "Berørte filer", file => file?.path || file?.name);
  $("ci-evidence").hidden = !$("ci-evidence").childElementCount;
  $("ci-patch").hidden = !job.diff;
  if ($("ci-diff").textContent !== (job.diff || "")) {
    $("ci-diff").textContent = job.diff || "";
    $("ci-patch").open = Boolean(job.diff);
  }
  const diagnostics = typeof job.evidence === "string" ? job.evidence : "";
  $("ci-diagnostics").hidden = !diagnostics;
  if ($("ci-diagnostics-log").textContent !== diagnostics) $("ci-diagnostics-log").textContent = diagnostics;
  const result = $("ci-result");
  result.replaceChildren();
  addCILink(result, (job.newBuild || job.nextBuild || job.result?.build)?.url || job.push?.url, "Følg det nye build");
  $("ci-push").hidden = !(job.canPush === true && typeof job.reviewDigest === "string" && job.reviewDigest);
}

async function refreshCI() {
  if (state.busy.has("ci:overview")) return;
  state.busy.add("ci:overview");
  $("ci-refresh").disabled = true;
  try {
    const data = await request(apiRoot + "/ci");
    state.ci = data;
    const repository = typeof data.repository === "string" ? data.repository : data.repository?.name;
    $("ci-repository").textContent = [repository, data.branch].filter(Boolean).join(" · ") || "Find fejlen, og gennemgå rettelsen før næste build.";
    paintCIBuild(data.build);
    if (data.repair?.id) showCIJob(data.repair);
  } catch (error) {
    if (!state.ci) paintCIBuild(null, error.message);
    else toast(error.message);
  } finally {
    state.busy.delete("ci:overview");
    $("ci-refresh").disabled = false;
  }
}

async function refreshCIJob() {
  const job = state.ciJob;
  if (!job?.id || (!activeCI.has(job.state) && !job.monitoring) || state.busy.has("ci:job") || state.busy.has("ci:push")) return;
  state.busy.add("ci:job");
  try {
    const result = await request(apiRoot + "/ci/" + encodeURIComponent(job.id));
    if (state.ciJob?.id === job.id && !state.busy.has("ci:push")) showCIJob(result.job || result);
  } catch (error) {
    if (state.ciJob?.id === job.id && $("ci-feedback").textContent !== error.message) $("ci-feedback").textContent = error.message;
  } finally {
    state.busy.delete("ci:job");
  }
}

async function submitCI(event) {
  event.preventDefault();
  const control = $("ci-submit");
  if (control.disabled) return;
  const query = $("ci-run").value.trim();
  const details = $("ci-request").value.trim();
  const body = {};
  const engine = $("ci-engine").value;
  if (engine !== "auto") body.engine = engine;
  if (query) {
    body.run = /^\d+$/.test(query) ? Number(query) : query;
    if (typeof body.run === "number" && (!Number.isSafeInteger(body.run) || body.run < 1)) {
      $("ci-feedback").textContent = "Indtast et gyldigt buildnummer.";
      return;
    }
  }
  if (details) body.request = details;
  control.disabled = true;
  $("ci-feedback").textContent = "Henter buildets status og fejllog…";
  try {
    const result = await request(apiRoot + "/ci", {body});
    const job = result.job || result;
    trackCallJob(job, "ci");
    showCIJob(job);
    if (state.page === "builds") $("ci-review-title").focus();
  } catch (error) {
    $("ci-feedback").textContent = error.message;
  } finally {
    control.disabled = false;
  }
}

async function pushCI() {
  const job = state.ciJob;
  if (!job?.canPush || !job.reviewDigest || state.busy.has("ci:push")) return;
  const branch = state.ci?.branch || "buildgrenen";
  const approved = await confirmAction("Push rettelsen og start et nyt build",
    "FadedAI sender den gennemgåede ændring til " + branch + " og følger GitHubs build.", "Push og byg");
  if (!approved || state.ciJob?.id !== job.id || state.ciJob?.reviewDigest !== job.reviewDigest) return;
  trackCallJob(job, "ci");
  state.busy.add("ci:push");
  $("ci-push").disabled = true;
  try {
    const result = await request(apiRoot + "/ci/" + encodeURIComponent(job.id) + "/push", {body: {approved: true, revision: job.reviewDigest}});
    showCIJob(result.job || result);
    await refreshCI();
  } catch (error) {
    $("ci-feedback").textContent = error.message;
  } finally {
    state.busy.delete("ci:push");
    $("ci-push").disabled = false;
  }
}

async function speakReply(text) {
  if (!state.call || typeof text !== "string" || !text.trim()) return;
  const epoch = state.callEpoch;
  stopCapture(state.capture, false);
  stopSpeaking();
  const voice = chosenVoice("repair");
  const playback = {key: "call", controller: new AbortController()};
  state.playback = playback;
  voiceLabel("Gør svaret klar til oplæsning…");
  startCapture(true);
  try {
    await playVoiceText(playback, text, voice, announceSpeech);
    if (state.playback !== playback) return;
    state.playback = null;
    resumeAfterReply();
  } catch (error) {
    if (state.playback !== playback || state.callEpoch !== epoch) return;
    state.playback = null;
    if (!voice && !playback.started) speakLocally(text);
    else voiceLabel(error.message + " Svaret står i samtalen.");
  } finally {
    if (state.callEpoch === epoch) updateVoiceButton();
  }
}

function readTheme() {
  try { return localStorage.getItem("faded-theme") === "light" ? "light" : "dark"; }
  catch { return "dark"; }
}

function showTheme(theme) {
  document.documentElement.dataset.theme = theme;
  const light = theme === "light";
  $("theme").setAttribute("aria-pressed", String(light));
  $("theme-label").textContent = light ? "Mørkt udseende" : "Lyst udseende";
}

async function refreshStatus() {
  if (state.busy.has("status")) return;
  state.busy.add("status");
  try {
    state.status = await request(apiRoot + "/status");
  } catch (error) {
    state.status = {backendOnline: false, startup: {detail: error.message}};
  } finally {
    state.busy.delete("status");
    paintStatus();
  }
}

async function tick() {
  const tasks = [refreshStatus(), refreshJobs(), refreshCIJob()];
  if (state.page === "models") tasks.push(refreshModels());
  if (state.page === "overview" || state.page === "repair") tasks.push(refreshProjects());
  await Promise.allSettled(tasks);
  setTimeout(tick, document.hidden ? 11000 : 4000);
}

function paintCommands() {
  const query = $("command-search").value.trim().toLocaleLowerCase("da");
  const routeCommands = [
    ["Hovedkvarter · Arian", "hjem samtale skrive opgave hjælp", () => { location.hash = "overview"; openPage(); $("repair-input").focus(); }],
    ["Ring til Arian", "mikrofon opkald stemme", () => $("call-shortcut").click()],
    ...["chat", "private", "image", "video", "song", "pc", "models", "voices", "builds"].map(key =>
      [pages[key][0], {image:"foto", video:"klip", song:"musik remix lyd", pc:"motorer drift", builds:"ipa github"}[key] || "", () => { location.hash = key; }]),
  ];
  const recent = state.projects.slice(0, 5).map(project => [
    "Fortsæt · " + (project.title || "Opgave"), project.request?.prompt || project.detail || "",
    () => continueProject(project.id),
  ]);
  const matched = [...routeCommands, ...recent].filter(([title, keywords]) =>
    (title + " " + keywords).toLocaleLowerCase("da").includes(query));
  const target = $("command-results");
  target.replaceChildren(...matched.slice(0, 10).map(([title, , action]) => button(title, "secondary", () => {
    $("command-dialog").close();
    action();
  })));
  if (!target.childElementCount) target.append(elem("p", "muted", "Ingen genveje matcher din søgning."));
}

function openCommands() {
  const dialog = $("command-dialog");
  if (dialog.open) return;
  $("command-search").value = "";
  paintCommands();
  dialog.showModal();
  $("command-search").focus();
}

document.querySelector(".brand-icon img").addEventListener("error", event => { event.target.hidden = true; });
if (document.querySelector(".brand-icon img").complete && !document.querySelector(".brand-icon img").naturalWidth) document.querySelector(".brand-icon img").hidden = true;
$("theme").addEventListener("click", () => {
  const theme = document.documentElement.dataset.theme === "light" ? "dark" : "light";
  try { localStorage.setItem("faded-theme", theme); } catch { /* The theme is still applied for this session. */ }
  showTheme(theme);
});
$("reload").addEventListener("click", async () => {
  $("reload").disabled = true;
  const tasks = [refreshStatus(), refreshJobs(true), refreshModels(), refreshProjects()];
  if (state.page === "voices") tasks.push(refreshVoices());
  if (state.page === "builds") tasks.push(refreshCI(), refreshCIJob());
  try { await Promise.allSettled(tasks); }
  finally { $("reload").disabled = false; }
});
$("reload-voices").addEventListener("click", refreshVoices);
$("voice-scope").addEventListener("change", event => {
  state.voiceScope = event.target.value || "default";
  paintVoices();
});
$("reset-voice").addEventListener("click", () => saveVoiceChoice());
$("chat-voice-link").addEventListener("click", () => {
  state.voiceScope = chatVoiceScope(state.page, $("studio-agent").value);
});
$("repair-voice-link").addEventListener("click", () => { state.voiceScope = "repair"; });
$("studio-agent").addEventListener("change", paintVoiceLinks);
$("studio-model").addEventListener("change", event => {
  if (!isChat(state.page)) return;
  studioModels.set(state.page, event.target.value);
  paintStudioChoices();
});
$("auto-scenario").addEventListener("change", paintAuto);
$("review-pc-health").addEventListener("click", inspectPC);
$("close-pc-review").addEventListener("click", () => {
  state.repairReview = null;
  $("pc-review-content").replaceChildren();
  $("pc-review-status").textContent = "";
  $("pc-review").hidden = true; $("review-pc-health").focus();
});
$("models-auto-chat").addEventListener("click", () => selectChatFromCatalog("auto"));
$("improve-models").addEventListener("click", () => {
  location.hash = "repair";
  sendRepair({action: "improveModels"});
});
$("improve-desktop").addEventListener("click", () => sendRepair({action: "improveDesktop"}));
$("discover").addEventListener("click", () => refreshModels(true));
$("model-search").addEventListener("input", paintModels);
$("model-filter").addEventListener("change", paintModels);
$("studio-form").addEventListener("submit", submitStudio);
$("studio-input").addEventListener("input", () => {
  if (isChat(state.page)) paintChat();
});
$("studio-input").addEventListener("keydown", event => {
  if (event.key !== "Enter" || event.shiftKey || event.isComposing || !isChat(state.page)) return;
  event.preventDefault();
  if (!$("studio-submit").disabled) $("studio-form").requestSubmit($("studio-submit"));
});
$("clear-chat").addEventListener("click", async () => {
  if (!state.chat.chat.length || await confirmAction("Start en ny samtale?", "Den aktuelle samtale ryddes fra denne Windows-app.", "Start ny")) clearChat("chat");
});
$("clear-private").addEventListener("click", () => clearChat("private"));
$("chat-start").addEventListener("click", () => $("studio-input").focus());
$("studio-thread").addEventListener("scroll", event => {
  $("chat-latest").hidden = isNearLatest(event.currentTarget);
}, {passive: true});
$("chat-latest").addEventListener("click", () => {
  paintChat(true);
  $("studio-input").focus({preventScroll: true});
});
$("chat-route").addEventListener("click", event => {
  if (event.target.closest("a")) $("chat-route").open = false;
});
document.addEventListener("click", event => {
  if (!$("chat-route").contains(event.target)) $("chat-route").open = false;
});
document.addEventListener("keydown", event => {
  if (event.key === "Escape" && $("chat-route").open) {
    $("chat-route").open = false;
    $("chat-route").querySelector("summary").focus();
  }
});
$("more-results").addEventListener("click", () => {
  const limit = state.jobLimits.get(state.page) || 12;
  state.jobLimits.set(state.page, limit + 12);
  paintAllJobs();
  $("studio-jobs").children[limit]?.querySelector("button")?.focus({preventScroll: true});
});
$("repair-form").addEventListener("submit", async event => {
  event.preventDefault();
  const entry = $("repair-input");
  const message = entry.value.trim();
  if (!message) return;
  if (await sendRepair({message}) && entry.value.trim() === message) entry.value = "";
});
document.querySelectorAll("[data-task-draft]").forEach(node => node.addEventListener("click", () => {
  const input = $("repair-input");
  input.value = node.dataset.taskDraft;
  input.focus();
  input.setSelectionRange(input.value.length, input.value.length);
}));
document.querySelectorAll("[data-repair]").forEach(node => node.addEventListener("click", () => sendRepair({message: node.dataset.repair})));
document.querySelectorAll("[data-start]").forEach(node => node.addEventListener("click", () => runStartup(node.dataset.start)));
$("power").addEventListener("click", () => runStartup(state.status?.backendOnline ? "stop" : "start"));
$("load-windows").addEventListener("click", loadWindows);
$("windows-form").addEventListener("submit", startWindow);
$("ci-refresh").addEventListener("click", refreshCI);
$("ci-form").addEventListener("submit", submitCI);
$("ci-push").addEventListener("click", pushCI);

let codeProjects = [];
let currentCodeJob = null;
const codeFeedback = $("code-repair-status");
$("code-repair").addEventListener("toggle", async () => {
  if (!$("code-repair").open || codeProjects.length) return;
  try {
    const catalog = await request(apiRoot + "/code");
    codeProjects = asArray(catalog.projects);
    fillChoices($("code-project"), codeProjects, "Vælg et projekt");
    codeFeedback.textContent = codeProjects.length ? "Vælg op til fem kildefiler og beskriv fejlen." : "Kodebiblioteket har ingen projekter klar.";
  } catch (error) {
    codeFeedback.textContent = error.message;
  }
});
$("code-project").addEventListener("change", () => {
  const project = codeProjects.find(item => item.id === $("code-project").value);
  const files = asArray(project?.files).filter(item => item.id?.endsWith(".py"));
  $("code-files").replaceChildren(...files.map(item => new Option(item.id, item.id)));
});
function showCodeJob(job) {
  currentCodeJob = job;
  codeFeedback.textContent = job.summary || "Venter på kodeværktøjet.";
  const diff = $("code-diff");
  diff.textContent = job.diff || "";
  diff.hidden = !job.diff;
  $("code-approve").hidden = job.state !== "review" || !job.after?.passed;
}
async function followCodeJob(job) {
  showCodeJob(job);
  if (["reproducing", "fixing", "testing"].includes(job.state)) {
    setTimeout(async () => {
      if (currentCodeJob?.id !== job.id) return;
      try {
        await followCodeJob(await request(apiRoot + "/code/" + encodeURIComponent(job.id)));
      } catch (error) {
        codeFeedback.textContent = error.message;
      }
    }, 3500);
  }
}
$("code-repair-form").addEventListener("submit", async event => {
  event.preventDefault();
  const button = event.currentTarget.querySelector("button");
  const files = Array.from($("code-files").selectedOptions, option => option.value);
  if (!files.length || files.length > 5) { codeFeedback.textContent = "Vælg mellem én og fem Python-filer."; return; }
  button.disabled = true;
  try {
    const job = await request(apiRoot + "/code", {body: {repository: $("code-project").value, files, report: $("code-report").value}});
    await followCodeJob(job);
  } catch (error) {
    codeFeedback.textContent = error.message;
  } finally { button.disabled = false; }
});
$("code-approve").addEventListener("click", async () => {
  const job = currentCodeJob;
  if (!job || !await confirmAction("Godkend kodeændringen", "FadedAI gemmer den testede ændring på en separat lokal gren til gennemsyn.")) return;
  try {
    showCodeJob(await request(apiRoot + "/code/" + encodeURIComponent(job.id) + "/approve", {body: {approved: true}}));
  } catch (error) {
    codeFeedback.textContent = error.message;
  }
});
$("voice-call").addEventListener("click", toggleCall);
$("call-shortcut").addEventListener("click", () => {
  if (state.call) return endCall();
  if (!["overview", "repair", "image", "video", "song"].includes(state.page)) {
    location.hash = "overview";
    openPage({focus: true});
  }
  toggleCall();
});
$("home-call").addEventListener("click", toggleCall);
$("home-write").addEventListener("click", () => $("repair-input").focus());
$("studio-open-arian").addEventListener("click", () => {
  state.studioArian = !state.studioArian;
  placeArian();
  if (state.studioArian) $("repair-input").focus({preventScroll: true});
});
$("continue-more").addEventListener("click", () => {
  state.projectsOffset += state.projectsLimit;
  refreshProjects();
});
$("continue-back").addEventListener("click", () => {
  state.projectsOffset = Math.max(0, state.projectsOffset - state.projectsLimit);
  refreshProjects();
});
$("command-shortcut").addEventListener("click", openCommands);
$("command-close").addEventListener("click", () => $("command-dialog").close());
$("command-search").addEventListener("input", paintCommands);
$("command-search").addEventListener("keydown", event => {
  if (event.key === "Enter") $("command-results").querySelector("button")?.click();
});
document.addEventListener("keydown", event => {
  if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === "k") {
    event.preventDefault();
    openCommands();
  }
});
$("voice-resume").addEventListener("click", () => {
  if (callSpeaking()) {
    interruptReply();
    stopCapture(state.capture, false);
    startCapture();
  } else if (state.capture?.turn || state.capture?.recorder?.state === "recording") stopCapture(state.capture, true);
  else startCapture();
});
window.addEventListener("hashchange", () => openPage({focus: true}));
window.addEventListener("pagehide", () => {
  endCall();
  stopSpeaking();
  liveWindow?.destroy();
});

$("pc-maintenance").append($("pc-startup-tools"), $("pc-window-tools"), $("code-repair"));
liveWindow = globalThis.FadedDesktopLive?.mount({root: $("arian-live"), request});
window.FadedPerformance?.mount($("desktop-performance"), request);
window.FadedHelpers?.mount($("desktop-helpers"), request);
cases = window.FadedCases?.mount({root: $("desktop-cases"), request});
work = window.FadedWork?.mount({root: $("desktop-work"), activityRoot: $("home-activity"), memoryRoot: $("desktop-memory"), followupRoot: $("desktop-followups"), request,
  onRestore: row => {
    state.repair = [];
    $("repair-thread").replaceChildren();
    if (!row) { $("repair-thread").append(elem("p", "muted chat-empty", "Skriv eller sig, hvad du gerne vil have hjælp til.")); return; }
    for (const event of row.events || []) {
      if (!["user", "answer", "step", "status"].includes(event.kind)) continue;
      const role = event.kind === "user" ? "user" : event.kind === "answer" ? "assistant" : "status";
      appendRepairTurn(chatBubble(role, event.text, role === "user" ? "Dig" : "Arian"));
      if (role !== "status") state.repair.push({role, content: event.text});
    }
  },
  render: writeRepairResult, currentCase: () => cases?.active(), onUpdate: (id, text, kind) => {
    appendRepairTurn(chatBubble(kind === "answer" ? "assistant" : "status", text, "Arian"));
    if (kind === "answer") state.repair.push({role: "assistant", content: text});
    if (state.call) { state.callUpdates.set("goal:" + id, text); maybeSpeakCallUpdate(); }
  }});
agenda = window.FadedAgenda?.mount({root: $("desktop-agenda"), request, send: sendRepair});
companion = window.FadedCompanion?.mount({root: $("desktop-companion"), request, onSupportUpdate: update => {
  if (state.call && update?.detail) {
    state.callUpdates.set("window:" + update.id, update.detail);
    maybeSpeakCallUpdate();
  }
}, onSummon: () => {
  location.hash = "repair";
  openPage();
  $("repair-input").focus();
}});
mediaFlow?.init({request, toast, onReferencesChanged: paintStudioChoices});
showTheme(readTheme());
openPage();
tick();
