/* Arian in the user's chosen Windows app. Only explicit demonstration steps become a routine. */
(() => {
  "use strict";
  function element(tag, style = "", label = "") {
    const item = document.createElement(tag);
    item.className = style;
    item.textContent = label;
    return item;
  }
  function button(label, fn, style = "secondary") {
    const item = element("button", "button " + style, label);
    item.type = "button";
    item.addEventListener("click", fn);
    return item;
  }
  function group(style, ...children) {
    const item = element("div", style);
    item.append(...children);
    return item;
  }
  function field(label, control) {
    const item = element("label", "field");
    item.append(element("span", "muted", label), control);
    return item;
  }
  function note(item, message) {
    if (item.textContent !== message) item.textContent = message;
  }
  function option(label, value) {
    const item = element("option", "", label);
    item.value = value;
    return item;
  }
  function mount({root, request, onSummon, onSupportUpdate}) {
    if (!root || typeof request !== "function") return null;
    const route = "/api/desktop/companion";
    const panel = element("details", "utility-panel");
    const summary = element("summary", "", "Hjælp i et Windows-vindue");
    const shortcut = element("p", "muted");
    const selected = element("strong");
    const feedback = element("p", "muted");
    feedback.setAttribute("role", "status");
    const windows = element("select");
    windows.setAttribute("aria-label", "Tilgængelige Windows-vinduer");
    const browse = button("Vælg vindue", listWindows);
    const choose = button("Brug vindue", async () => {
      if (await act("select", {window: windows.value})) picker.hidden = true;
    }, "primary");
    const release = button("Stop deling", () => act("release"), "subtle");
    const ask = button("Spørg Arian om vinduet", () => onSummon?.(state.target));
    const picker = group("button-row", windows, choose);
    picker.hidden = true;
    const goal = element("input");
    goal.maxLength = 1000;
    goal.placeholder = "Fx Find bogmærkerne i Brave";
    const reference = element("textarea");
    reference.maxLength = 4000;
    reference.rows = 3;
    reference.placeholder = "Indsæt den del, du vil sammenligne med vinduet.";
    const source = element("details", "utility-panel");
    source.append(element("summary", "", "Brug en vejledning"), field("Uddrag fra manual eller hjemmeside", reference));
    const supportAction = (command, extra = {}) => act("support", {
      target: state.target?.id, session: state.support?.id, command, ...extra
    });
    const guide = button("Vis mig trinnene", async () => {
      if (await supportAction(state.support?.phase === "goal" && state.support.mode === "assist" ? "assist" : "start",
                              {goal: goal.value, reference: reference.value})) {
        reference.value = "";
        source.open = false;
      }
    }, "primary");
    const startSupport = group("stack", field("Hvad vil du gøre i vinduet?", goal), source, group("button-row", guide));
    const supportGoal = element("strong");
    const supportStep = element("p");
    supportStep.setAttribute("role", "status");
    const historyList = element("ol");
    const historyPanel = element("details", "utility-panel");
    historyPanel.append(element("summary", "", "Hidtidige trin"), historyList);
    const nextStep = button("Næste trin", () => supportAction("next"));
    const assist = button("Arian tager over", () => supportAction("assist"));
    const handoff = button("Jeg tager over", () => supportAction("handoff"));
    const pause = button("Pause", () => supportAction("pause"), "subtle");
    const why = button("Hvorfor dette trin?", () => supportAction("why"), "subtle");
    const resume = button("Fortsæt", () => supportAction("resume"));
    const end = button("Afslut hjælp", () => supportAction("end"), "subtle");
    const progress = group("stack", supportGoal, supportStep, group("button-row", nextStep, resume, assist, handoff, pause, why, end), historyPanel);
    const routines = element("details", "utility-panel");
    const header = element("summary", "", "Mine Windows-rutiner");
    const title = element("input");
    title.maxLength = 64;
    title.placeholder = "Fx Klargør mit dokument";
    const teach = button("Vis Arian trinnene", async () => {
      if (await act("teach", {title: title.value, target: state.target?.id})) title.value = "";
    });
    const setup = group("stack", field("Ny rutine", title), group("button-row", teach));
    const modes = element("select");
    modes.append(option("Tryk på kontrol", "click"), option("Udfyld tekst næste gang", "input"), option("Kontrollér en synlig kontrol", "verify"));
    modes.addEventListener("change", () => act("mode", {mode: modes.value}));
    const instructions = element("p", "muted");
    const recorded = element("ol");
    const undo = button("Fjern sidste trin", () => act("undo"), "subtle");
    const save = button("Gem rutine", () => act("save"), "primary");
    const cancel = button("Afbryd demonstration", () => act("stop"), "subtle");
    const demoTitle = element("h4");
    const demonstration = group("stack", demoTitle, field("Næste trin", modes), instructions, recorded, group("button-row", save, undo, cancel));
    const saved = element("select");
    const previewSteps = element("ol");
    const params = group("stack");
    const play = button("Kør i det valgte vindue", async () => {
      const inputs = {};
      params.querySelectorAll("input").forEach(input => { inputs[input.dataset.key] = input.value; });
      if (await act("run", {routine: saved.value, target: state.target?.id, confirmed: true, inputs})) {
        params.querySelectorAll("input").forEach(input => { input.value = ""; });
      }
    }, "primary");
    const remove = button("Slet rutine", () => {
      const recipe = state.routines.find(r => r.id === saved.value);
      if (recipe && window.confirm("Slet rutinen “" + recipe.title + "” fra denne PC?")) act("remove", {routine: recipe.id});
    }, "subtle");
    const preview = group("stack", previewSteps, params, group("button-row", play, remove));
    const savedField = field("Gemt på denne PC", saved);
    const stage = element("p", "muted");
    stage.setAttribute("role", "status");
    const stop = button("Stop rutinen", () => act("stop"), "subtle");
    routines.append(header, group("stack", savedField, preview, setup, demonstration));
    panel.append(summary, group("stack", shortcut, selected, group("button-row", browse, ask, release), picker, startSupport, progress, routines, stage, stop, feedback));
    root.replaceChildren(panel);
    let state = {target: null, routines: []};
    let disposed = false, writing = false, polling = false, version = 0, timer;
    let listStamp, demoStamp, previewStamp, suggestionStamp, lastSummon, supportStamp, historyStamp;
    let localError = "";
    saved.addEventListener("change", () => apply(state));
    title.addEventListener("input", updateButtons);
    goal.addEventListener("input", updateButtons);
    params.addEventListener("input", updateButtons);
    function updateButtons() {
      const busy = state.run?.state === "working";
      const target = !!state.target;
      const help = state.support;
      const activeHelp = !!help && help.phase !== "done";
      startSupport.hidden = !target || activeHelp && help.phase !== "goal" || busy || !!state.teaching;
      note(guide, help?.phase === "goal" && help.mode === "assist" ? "Start i vinduet" : "Vis mig trinnene");
      progress.hidden = !help;
      guide.disabled = writing || !goal.value.trim();
      nextStep.hidden = !["step", "waiting"].includes(help?.phase) || help?.mode === "assist" && help?.phase !== "waiting";
      resume.hidden = help?.phase !== "paused";
      assist.hidden = !activeHelp || help?.mode === "assist" || ["reading", "goal"].includes(help?.phase);
      handoff.hidden = !activeHelp || help?.mode !== "assist";
      pause.hidden = !activeHelp || ["paused", "goal"].includes(help?.phase);
      why.hidden = !activeHelp || !help?.why;
      for (const control of [nextStep, resume, assist, handoff, pause, why, end]) control.disabled = writing;
      browse.disabled = writing || busy || !!state.teaching;
      choose.disabled = browse.disabled || !windows.value;
      ask.hidden = release.hidden = !target;
      release.disabled = writing || busy || !!state.teaching;
      teach.disabled = writing || !target || !title.value.trim() || busy || activeHelp;
      save.disabled = undo.disabled = writing || !state.teaching?.steps?.length;
      modes.disabled = cancel.disabled = saved.disabled = remove.disabled = writing || busy;
      play.disabled = writing || busy || !target || activeHelp || Array.from(params.querySelectorAll("input")).some(input => !input.value.trim());
      stop.hidden = !busy;
      stop.disabled = writing;
    }
    function apply(value) {
      if (disposed || !value) return;
      if (state.target?.id && state.target.id !== value.target?.id) {
        reference.value = "";
        source.open = false;
      }
      state = value;
      const help = state.support;
      if (help) {
        note(supportGoal, help.goal);
        note(supportStep, help.detail);
        historyPanel.hidden = !help.history.length;
        const stamp = JSON.stringify(help.history);
        if (stamp !== historyStamp) {
          historyStamp = stamp;
          historyList.replaceChildren(...help.history.map(line => element("li", "", line)));
        }
        const mark = JSON.stringify([help.id, help.phase, help.detail]);
        if (mark !== supportStamp && ["step", "waiting", "done"].includes(help.phase)) onSupportUpdate?.(help);
        supportStamp = mark;
      } else supportStamp = null;
      note(shortcut, state.shortcut ? "Tryk Ctrl + Alt + mellemrum i dit program for at kalde på Arian." : "Vælg det program, du vil spørge Arian om.");
      selected.hidden = !state.target;
      note(selected, state.target?.title || "");
      note(summary, state.target ? "Windows-vindue · " + state.target.title : "Hjælp i et Windows-vindue");
      if (state.teaching) routines.open = true;
      demonstration.hidden = !state.teaching;
      setup.hidden = !!state.teaching || state.run?.state === "working";
      savedField.hidden = !state.routines.length || !!state.teaching;
      const stamp = JSON.stringify(state.routines.map(r => [r.id, r.title]));
      if (stamp !== listStamp) {
        listStamp = stamp;
        const previous = saved.value;
        saved.replaceChildren(option("Vælg en rutine", ""), ...state.routines.map(r => option(r.title, r.id)));
        saved.value = state.routines.some(r => r.id === previous) ? previous : "";
      }
      if (state.suggested?.request && state.suggested.request !== suggestionStamp) {
        suggestionStamp = state.suggested.request;
        saved.value = state.suggested.id;
        panel.open = true;
        routines.open = true;
      }
      const recipe = state.routines.find(r => r.id === saved.value);
      preview.hidden = !recipe || !!state.teaching;
      const next = JSON.stringify(recipe || null);
      if (next !== previewStamp) {
        previewStamp = next;
        previewSteps.replaceChildren(...(recipe?.steps || []).map(s => element("li", "", s)));
        params.replaceChildren(...(recipe?.inputs || []).map(param => {
          const input = element("input");
          input.maxLength = 1000;
          input.autocomplete = "off";
          input.dataset.key = param.key;
          return field(param.label, input);
        }));
      }
      if (state.teaching) {
        const d = state.teaching;
        note(demoTitle, d.title);
        modes.value = d.mode;
        const hint = {
          click: "Peg på kontrollen i programmet, og tryk Ctrl + Alt + F8. Arian udfører klikket og husker trinnet.",
          input: "Peg på tekstfeltet i programmet, og tryk Ctrl + Alt + F8. Udfyld det selv under demonstrationen. Arian spørger om en ny værdi, når rutinen køres.",
          verify: "Peg på den kontrol, der viser det ønskede resultat, og tryk Ctrl + Alt + F8. Arian skal kunne finde den, når rutinen køres."
        };
        note(instructions, state.markShortcut ? hint[d.mode] : "Venter på Ctrl + Alt + F8. Hvis genvejen er optaget i Windows, så frigiv den og start demonstrationen igen.");
        const stamp = JSON.stringify(d.steps);
        if (stamp !== demoStamp) {
          demoStamp = stamp;
          recorded.replaceChildren(...d.steps.map(s => element("li", "", s)));
        }
      }
      stage.hidden = !state.run;
      if (state.run) {
        const s = state.run;
        note(stage, [s.title, s.step ? "trin " + s.step : "", s.detail].filter(Boolean).join(" · "));
      }
      note(feedback, localError || state.notice || "");
      feedback.hidden = !feedback.textContent;
      updateButtons();
      if (state.summonId && state.target) {
        const event = state.summonId;
        let last = lastSummon;
        try { last ??= sessionStorage.getItem("arian-window-summon"); } catch {}
        if (event !== last) {
          lastSummon = event;
          panel.open = true;
          try { sessionStorage.setItem("arian-window-summon", event); } catch {}
          onSummon?.(state.target);
        }
      }
    }
    async function listWindows() {
      if (writing) return;
      writing = true;
      version++;
      updateButtons();
      try {
        const response = await request(route, {body: {action: "windows"}});
        windows.replaceChildren(...response.windows.map(row => option(row.title, row.id)));
        picker.hidden = !response.windows.length;
        localError = picker.hidden ? "Windows viser ingen åbne programvinduer." : "";
        if (!picker.hidden) windows.focus();
      } catch (error) { localError = error.message; }
      finally { writing = false; apply(state); }
    }
    async function act(action, details = {}) {
      if (writing) return false;
      writing = true;
      version++;
      updateButtons();
      try {
        const update = await request(route, {body: {action, ...details}});
        localError = "";
        apply(update);
        return true;
      } catch (error) { localError = error.message; return false; }
      finally { writing = false; apply(state); schedule(300); }
    }
    function schedule(delay) {
      clearTimeout(timer);
      if (!disposed && !document.hidden) timer = setTimeout(poll, delay);
    }
    async function poll() {
      if (disposed || document.hidden) return;
      if (writing || polling) { schedule(400); return; }
      polling = true;
      const before = version;
      try {
        const update = await request(route);
        if (before === version) apply(update);
      } catch (error) {
        if (before === version) {
          feedback.hidden = false;
          note(feedback, error.message);
        }
      } finally {
        polling = false;
        schedule(state.teaching || state.run?.state === "working" || state.support?.phase === "reading" ? 800 : 4500);
      }
    }
    const wake = () => schedule(0);
    window.addEventListener("focus", wake);
    document.addEventListener("visibilitychange", wake);
    apply({routines: [], target: null});
    schedule(0);
    return {
      target: () => state.target?.id || null,
      destroy() {
        disposed = true;
        clearTimeout(timer);
        window.removeEventListener("focus", wake);
        document.removeEventListener("visibilitychange", wake);
      }
    };
  }
  window.FadedCompanion = {mount};
})();
