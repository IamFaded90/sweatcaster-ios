"use strict";

window.FadedWork = {
  // Only public UI labels and confirmed counts go to the home summary.
  // Case titles, prompts, draft excerpts and events stay inside the selected task.
  activity(tasks) {
    const groups = {attention:[], working:[], queued:[], done:[]};
    const states = {approval:["attention","Godkendelse"], needsInput:["attention","Mangler dit svar"],
      paused:["attention","På pause"], working:["working","Arbejder"], waiting:["working","Afventer værktøj"],
      queued:["queued","I kø"], completed:["done","Færdig"]};
    const methods = {compare:"Sammenligning", draft:"Svarudkast", decision:"Sagsoverblik",
      research:"Undersøgelse", brief:"Designbrief"};
    const ids = new Set();
    for (const task of tasks) {
      if (!task?.id || ids.has(task.id) || !Object.hasOwn(states, task.state) || task.private) continue;
      ids.add(task.id);
      const [group, status] = states[task.state];
      const name = Object.hasOwn(methods, task.method) ? methods[task.method] : "Arian-opgave";
      const progress = Number.isInteger(task.version) ? "Version " + task.version :
        Number.isInteger(task.steps) && task.steps > 0 ? (task.steps === 1 ? "1 registreret trin" : task.steps + " registrerede trin") : "";
      groups[group].push({id:task.id, name, status, progress, state:task.state, updated:Number(task.updated) || 0});
    }
    const priority = {approval:0, needsInput:1, paused:2};
    for (const items of Object.values(groups)) items.sort((a,b) =>
      (priority[a.state] ?? 3) - (priority[b.state] ?? 3) || b.updated - a.updated);
    return groups;
  },
  mount({root, activityRoot, memoryRoot, followupRoot, request, onUpdate, onRestore, render, currentCase}) {
    const el = (tag, text = "", cls = "") => { const n = document.createElement(tag); n.textContent = text; n.className = cls; return n; };
    const button = (text, fn) => { const n = el("button", text, "button secondary"); n.type = "button"; n.onclick = async () => { n.disabled = true; try { await fn(); } catch (e) { status.textContent = e.message; } finally { n.disabled = false; } }; return n; };
    const field = (name, input) => { const n = el("label", name); n.append(input); return n; };
    const post = (path, body) => request("/api/desktop/" + path, {body});
    const status = el("p", "", "muted"); status.setAttribute("role", "status");
    const nav = el("div", "", "work-tabs"), detail = el("div", "", "work-detail");
    const heading = el("div", "", "split");
    let selected = "", rows = [], timer, busy = false, disposed = false, stamp = "", restored = null;
    const seen = new Map(), shownUI = new Map(), checkedWatches = new Map();
    try { selected = localStorage.getItem("faded.arian.goal") || ""; } catch {}
    const remember = id => { selected = id || ""; try { localStorage.setItem("faded.arian.goal", selected); } catch {} stamp = ""; };
    heading.append(el("h2", "Dit arbejdsområde"), button("Ny opgave", () => { remember(""); paint(); document.getElementById("repair-input")?.focus(); }));
    const methods = el("details", "", "work-methods");
    const chooser = el("div", "", "stack"), choices = el("select"), source = el("select"), prompt = el("textarea");
    const sourceField = field("Sag", source), rules = el("p"), access = el("small", "", "muted");
    const savedRule = el("div", "", "work-rule stack");
    const ready = el("small", "", "muted"), alert = el("p", "", "muted");
    alert.setAttribute("role", "status");
    prompt.rows = 3;
    const preview = el("div", "", "job");
    preview.setAttribute("aria-live", "polite");
    let catalog = [], edition = 0, canStart = false, boundCase = null, previewVersion = 0;
    async function readScope() {
      const current = ++previewVersion;
      boundCase = null;
      preview.replaceChildren(el("strong", "Lokal kladde · gemmes i opgaven som Markdown"),
                              el("small", "Ingen afsendelse eller udgivelse. Ret og eksportér selv bagefter."));
      const id = source.value;
      if (!id || picked()?.scope !== "case") return;
      preview.append(el("small", "Henter bilagsliste…"));
      try {
        const scope = await request("/api/desktop/work/scope/" + encodeURIComponent(id));
        if (current !== previewVersion || disposed) return;
        preview.lastChild.remove();
        preview.append(el("small", scope.criteria + " krav · " + scope.sources.length + " af " + scope.count + " bilag"));
        for (const file of scope.sources) {
          const role = {offer:"Tilbud", source:"Bilag", requirements:"Krav"}[file.role] || "Bilag";
          preview.append(el("small", role + " · " + file.name));
        }
        if (scope.count > scope.sources.length) preview.append(el("p",
          "Kun de viste bilag indgår. " + (scope.count - scope.sources.length) + " er udeladt."));
        if (!scope.sources.length) preview.append(el("p", "Tilføj et bilag i sagen først."));
        else boundCase = {caseId: id, generation: scope.generation};
      } catch (e) {
        if (current === previewVersion) preview.replaceChildren(el("p", e.message));
      }
    }
    source.onchange = readScope;
    const picked = () => catalog.find(item => item.id === choices.value);
    const launch = button("Start opgave", async () => {
      const item = picked(), message = prompt.value.trim();
      alert.textContent = "";
      if (!message) { alert.textContent = "Beskriv opgaven først."; prompt.focus(); return; }
      if (!canStart || !item) return;
      const body = {method: item.id, message};
      if ("savedRule" in item) body.expectedRule = item.savedRule?.id ?? null;
      if (item.scope === "case") {
        if (!source.value) { alert.textContent = "Vælg først en sag med bilag."; return; }
        if (boundCase?.caseId !== source.value) { alert.textContent = "Tjek bilagslisten, før du starter."; return; }
        Object.assign(body, boundCase);
        if (item.id === "compare") body.excerptMode = "prices-v1";
      }
      if (item.scope === "web") {
        if (!window.confirm("Send denne præcise søgning til websøgning? Undlad private oplysninger.\n\n" + message)) return;
        body.publicQuery = message;
      }
      try {
        const created = await post("work", body);
        if (prompt.value.trim() === message) prompt.value = "";
        drafts.delete(item.id);
        remember(created.agentTask); methods.open = false;
        render(created); await refresh();
      } catch (e) { alert.textContent = e.message; }
    });
    launch.className = "button primary";
    function describe() {
      const item = picked();
      if (!item) return;
      const web = item.scope === "web", usesCase = item.scope === "case";
      rules.textContent = item.instruction;
      showSavedRule(item);
      prompt.placeholder = item.example; prompt.maxLength = web ? 490 : 1600;
      sourceField.hidden = !usesCase;
      readScope();
      access.textContent = web ? "Du godkender søgeteksten først. Kræver internet og PC-tjenesten. Resten sker lokalt."
        : item.id === "compare" ? "Lokalt · Jeg søger i teksten i de første seks bilag efter priser, fragt og vilkår. Krav og op til 1.100 tegn pr. bilag gemmes i opgaven."
        : usesCase ? "Lokalt · Krav og de første 1.100 tegn fra hvert af de første seks bilag gemmes i opgaven. Vælg sagen igen for et nyt udtræk."
          : "Lokalt · Kun det, du skriver her. Ingen adgang til sager eller nettet.";
      launch.textContent = web ? "Gennemgå søgning" : "Lav dokument på PC";
      launch.disabled = !canStart;
      alert.textContent = "";
    }
    function showSavedRule(item) {
      savedRule.replaceChildren();
      const saved = item?.savedRule;
      if (!saved) return;
      savedRule.append(el("strong", "Din regel til nye opgaver"), el("p", saved.title),
        button("Slet regel", async () => {
          if (!window.confirm("Slet reglen for nye opgaver? Allerede oprettede opgaver og dokumenter bevares.")) return;
          await post("work/rule", {method:item.id, code:saved.id, replace:saved.id, confirmed:true, remove:true});
          item.savedRule = null;
          if (picked() === item) showSavedRule(item);
          detailStamp = ""; stamp = ""; paint();
        }));
    }
    function chooseMethod(id) {
      if (prompt.value && !window.confirm("Ryd det, du er ved at skrive, og start en ny opgave?")) return;
      prompt.value = ""; source.value = ""; drafts.delete(id);
      methods.open = true; loadMethods(id);
      methods.scrollIntoView({block: "nearest"});
    }
    async function loadMethods(id) {
      const version = ++edition, keep = source.value;
      launch.disabled = true; canStart = false;
      ready.textContent = "Tjekker lokale modeller…";
      try {
        const data = await request("/api/desktop/work/skills");
        if (version !== edition || disposed) return;
        const previous = id || choices.value;
        catalog = data.methods; choices.replaceChildren();
        for (const item of catalog) choices.add(new Option(item.title, item.id));
        if (catalog.some(item => item.id === previous)) choices.value = previous;
        activeMethod = choices.value;
        ready.textContent = data.error || "Tilgængelig lokalt · " + data.model + " · Auto";
        canStart = !!data.model;
        source.replaceChildren(new Option("Vælg sag…", ""));
        describe();
        const dataCases = await request("/api/desktop/cases");
        if (version !== edition || disposed) return;
        for (const row of dataCases.cases) source.add(new Option(row.title, row.id));
        if (dataCases.cases.some(row => row.id === keep)) { source.value = keep; readScope(); }
        if (!dataCases.cases.length) source.options[0].text = "Tilføj bilag under Mine sager og dokumenter";
      } catch (e) { if (version === edition) alert.textContent = e.message; }
    }
    const drafts = new Map();
    let activeMethod = "";
    // Keep unsent text separate between private local methods and the public search.
    choices.onchange = () => {
      drafts.set(activeMethod, prompt.value); activeMethod = choices.value;
      prompt.value = drafts.get(activeMethod) || ""; describe();
    };
    methods.addEventListener("toggle", () => { if (methods.open && !catalog.length) loadMethods(); });
    chooser.append(field("Vælg metode", choices), rules, savedRule, sourceField, access, preview, field("Dit ønske", prompt),
                   ready, alert, launch, button("Tjek modeller og sager igen", () => loadMethods()));
    methods.append(el("summary", "Arbejdsmetoder · fra idé til dokument"), chooser);
    const past = el("details"), previous = el("div", "", "stack");
    past.append(el("summary", "Alle opgaver fra arbejdsmetoder"), previous);
    past.addEventListener("toggle", async () => {
      if (!past.open) return;
      previous.replaceChildren();
      try {
        const data = await request("/api/desktop/work/methods");
        const items = data.methods.map(item => button(item.title + " · " +
          new Date(item.updated * 1000).toLocaleString("da-DK"), async () => {
          remember(item.id); past.open = false; await refresh();
        }));
        previous.replaceChildren(...(items.length ? items : [el("p", "Ingen gemte opgaver endnu.", "muted")]));
      } catch (e) { previous.replaceChildren(el("p", e.message)); }
    });
    root.append(heading, methods, status, nav, detail, past);
    const states = {queued: "Næste trin", working: "Arbejder", waiting: "Afventer værktøj", paused: "På pause", needsInput: "Venter på dig", approval: "Til gennemgang", completed: "Afsluttet", cancelled: "Stoppet"};
    async function control(message) {
      render(await post("work", {id: selected, message, caseId: currentCase?.()}));
      await refresh();
    }
    const corrections = new Map();
    const localDate = at => new Date(at * 1000).toLocaleString("da-DK", {dateStyle:"short", timeStyle:"short"});
    let detailStamp = "";
    let displayGroup = "", summaryKey = "", lastChecked = null, activityFailed = false;
    const groups = {attention:"Venter på dig", working:"I gang", queued:"I kø", done:"Færdige"};
    const activityList = el("div", "", "hq-list"), tally = el("div", "", "hq-tally");
    const updated = el("small", "", "muted"), activityNotice = el("span", "", "sr-only");
    const filters = new Map();
    function visitTask(id) {
      if (!rows.some(row => row.id === id)) return;
      remember(id);
      paint();
      const target = rows.find(row => row.id === id);
      const node = target?.state === "approval" ? document.getElementById("repair-thread") || detail : detail;
      node.tabIndex = -1;
      node.focus({preventScroll:true});
      node.scrollIntoView({block:"center"});
    }
    function initActivity() {
      if (!activityRoot) return;
      const title = el("div", "", "split");
      title.append(el("h2", "Arians opgaver"), updated);
      tally.setAttribute("aria-label", "Opgaver i den aktuelle oversigt, højst 60");
      tally.setAttribute("role", "group");
      activityNotice.setAttribute("role", "status");
      activityList.id = "hq-activity-list";
      for (const [group, label] of Object.entries(groups)) {
        const filter = el("button", "", "hq-filter");
        filter.type = "button";
        filter.setAttribute("aria-controls", activityList.id);
        filter.append(el("strong", "–"), el("span", label));
        filter.onclick = () => { displayGroup = group; drawActivity(activityFailed); };
        filters.set(group, filter); tally.append(filter);
      }
      activityRoot.replaceChildren(title, activityNotice, tally, activityList);
    }
    function drawActivity(error = false) {
      if (!activityRoot) return;
      activityFailed = error;
      activityRoot.setAttribute("aria-busy","false");
      const time = lastChecked?.toLocaleTimeString("da-DK", {hour:"2-digit", minute:"2-digit"});
      updated.textContent = error ? (time ? "Forbindelsen afbrudt · senest " + time : "Afventer forbindelse") :
        time ? "Tjekket " + time : "Henter…";
      updated.classList.toggle("hq-offline", error);
      if (!lastChecked) return;
      const snapshot = window.FadedWork.activity(rows.slice(0,60));
      const active = displayGroup || Object.keys(groups).find(group => snapshot[group].length) || "attention";
      const key = JSON.stringify([active, snapshot, error]);
      if (summaryKey === key) return;
      summaryKey = key;
      for (const [group, control] of filters) {
        control.firstChild.textContent = String(snapshot[group].length);
        control.setAttribute("aria-pressed", String(group === active));
      }
      const focus = activityList.contains(document.activeElement) ? document.activeElement?.dataset.task : "";
      const items = snapshot[active];
      activityNotice.textContent = error ? "Opgavestatus kan være forældet." : groups[active] + " · " + items.length;
      const links = items.map(item => {
        const row = el("button", "", "hq-task"); row.type = "button";
        row.dataset.task = item.id;
        const description = el("span"), detail = [item.status, item.progress];
        if (item.updated) detail.push(localDate(item.updated));
        description.append(el("strong", item.name), el("small", detail.filter(Boolean).join(" · ")));
        row.append(description, el("span", item.state === "approval" ? "Gennemgå ›" : "Åbn ›", "hq-open"));
        row.onclick = () => visitTask(item.id);
        return row;
      });
      const empty = displayGroup ? "Ingen opgaver i dette felt." : "Her kan du følge din første opgave.";
      activityList.replaceChildren(...(links.length ? links : [el("p", empty, "muted")]));
      if (focus) (links.find(item => item.dataset.task === focus) || filters.get(active)).focus({preventScroll:true});
    }
    initActivity();
    const pendingSelections = new Map();
    function selectionEditor(row, version) {
      const area = el("details", "", "work-selection");
      const source = el("textarea");
      source.readOnly = true; source.value = row.draft; source.rows = 7;
      const replacement = el("textarea"); replacement.rows = 3; replacement.maxLength = 1600;
      const info = el("p", "", "muted"); info.setAttribute("role", "status");
      const save = button("Gem kun markeringen", async () => {
        const edit = pendingSelections.get(row.id);
        if (!edit || edit.version !== version || !edit.selected) {
          info.textContent = "Markér teksten i den aktuelle version først."; source.focus(); return;
        }
        if (!edit.replacement.trim() || edit.replacement === edit.selected) {
          info.textContent = "Skriv den nye tekst."; replacement.focus(); return;
        }
        if (!window.confirm("Erstat kun markeringen i version " + version + "? Den gamle version bevares.")) return;
        try {
          await post("work/selection", {id:row.id, seq:row.seq, version, confirmed:true, start:edit.start,
            end:edit.end, selected:edit.selected, replacement:edit.replacement});
          pendingSelections.delete(row.id); await refresh();
        } catch (e) { info.textContent = e.message; }
      });
      const resume = pendingSelections.get(row.id);
      if (resume) {
        area.open = true; replacement.value = resume.replacement;
        if (resume.version === version && resume.selected) {
          source.setSelectionRange(resume.a, resume.b);
          info.textContent = "Markeret · " + resume.selected;
        } else info.textContent = "Din tekst er bevaret. Markér det rigtige afsnit i den aktuelle version.";
      }
      source.onselect = () => {
        const a = source.selectionStart, b = source.selectionEnd;
        if (a === b) return;
        const selected = row.draft.slice(a,b);
        // Browser indices use UTF-16, Python counts Unicode code points.
        pendingSelections.set(row.id, {version, a, b, start:Array.from(row.draft.slice(0,a)).length,
          end:Array.from(row.draft.slice(0,b)).length, selected, replacement:replacement.value});
        info.textContent = "Markeret · " + selected;
      };
      replacement.oninput = () => pendingSelections.set(row.id, {...pendingSelections.get(row.id), replacement:replacement.value});
      const actions = el("div", "", "button-row");
      actions.append(save,button("Kassér rettelse", () => {
        pendingSelections.delete(row.id); replacement.value = ""; source.setSelectionRange(0,0);
        info.textContent = ""; area.open = false;
      }));
      area.append(el("summary", "Ret et markeret afsnit"), field("Markér i teksten", source), info,
        field("Erstat markeringen med", replacement), actions,
        el("small", "Gemmer lokalt uden modelkald. Kilder og resten af teksten bevares.", "muted"));
      return area;
    }

    function editDocument(row, active) {
      const area = el("div", "", "work-editor stack");
      const queue = row.after ? [row.after, ...(row.afterQueue || [])] : [];
      if (queue.length) {
        const queued = el("div", "", "work-queued stack");
        queued.append(el("strong", "I kø · " + queue.length + " af 3"));
        queue.forEach((text, index) => {
          const line = el("div", "", "split");
          const remove = button("Fjern fra kø", async () => {
            await post("work", {id:row.id, seq:row.seq, mode:"withdraw", index});
            await refresh();
          });
          remove.setAttribute("aria-label", "Fjern fra kø · nummer " + (index + 1));
          line.append(el("p", (index + 1) + ". " + text), remove);
          queued.append(line);
        });
        area.append(queued);
      }
      if (!active && row.state !== "completed") return area;
      const change = el("textarea");
      change.rows = 2; change.maxLength = 1600;
      change.value = corrections.get(row.id) || "";
      change.oninput = () => corrections.set(row.id, change.value);
      change.placeholder = row.method === "compare" ? "Ret kun fragten på tilbud A til 10 kr." : "Gør det kortere og bevar alle aftaler.";
      const actions = el("div", "", "button-row");
      const submit = async mode => {
        const message = change.value.trim();
        if (!message) { change.focus(); return; }
        const reply = await post("work", {id:row.id, seq:row.seq, mode, message});
        if (corrections.get(row.id)?.trim() === message) corrections.delete(row.id);
        if (selected === row.id) render(reply);
        await refresh();
      };
      const now = button(active ? "Ret nu" : "Ret kladden", () => submit("now"));
      now.className = "button primary";
      actions.append(now);
      if (active && queue.length < 3) actions.append(button("Tag bagefter", () => submit(queue.length ? "append" : "after")));
      area.append(field("Ret i samme opgave", change),
        el("small", active ? "Ret nu ændrer den igangværende kladde. En rettelse i kø bruges først, når kladden er gemt."
          : "Arian bruger den gemte kladde og de samme kilder. Der er ingen ny søgning eller deling.", "muted"), actions);
      return area;
    }

    function rulePicker(row, data) {
      const area = el("div", "", "work-rule stack"), menu = el("select"), example = el("div", "", "stack");
      const options = data.options || [];
      let current = options.find(option => option.id === data.activeRule);
      for (const option of options) menu.add(new Option(option.title, option.id));
      const notice = el("small", "", "muted"); notice.setAttribute("role","status");
      const save = button("Gem regel til nye opgaver", async () => {
        const choice = options.find(option => option.id === menu.value);
        if (!choice || current === choice) return;
        const previous = current ? "\n\nErstatter\n" + current.title : "";
        if (!window.confirm("Brug denne regel i Arians fremtidige opgaver med samme metode?\n\n" + choice.title + previous)) return;
        await post("work/rule", {id:row.id, seq:row.seq, method:row.method, code:choice.id,
          confirmed:true, replace:current?.id ?? null});
        const item = catalog.find(method => method.id === row.method);
        if (item) { item.savedRule = choice; if (picked() === item) showSavedRule(item); }
        current = choice;
        previewRule();
        notice.textContent = "Gemt. Du kan slette reglen under Arbejdsmetoder.";
      });
      function previewRule() {
        const chosen = options.find(option => option.id === menu.value);
        example.replaceChildren(el("strong", "Fiktivt eksempel"), el("p", chosen.example));
        if (current) example.append(el("small", (chosen === current ? "Aktiv regel · " : "Erstatter · ") + current.title, "muted"));
        notice.textContent = "";
        save.hidden = chosen === current;
      }
      menu.onchange = previewRule;
      area.append(el("strong", "Gør sådan fremover"),
        el("small", "Rettelsen gælder kun her, indtil du vælger en regel til nye opgaver. Kun den viste regel gemmes. Sagsdata og tilladelser bliver her.", "muted"),
        field("Vælg en regel til Arian", menu), example, save, notice);
      previewRule();
      return area;
    }

    function versionPanel(row) {
      const panel = el("details", "", "work-versions"), body = el("div", "", "stack");
      panel.append(el("summary", "Se ændringer og tidligere versioner · Gør sådan fremover"), body);
      async function load(before) {
        const path = "/api/desktop/work/" + encodeURIComponent(row.id) + "/versions";
        const data = await request(path + (before ? "?before=" + before : ""));
        if (data.seq !== row.seq) throw new Error("Opgaven er ændret. Åbn historikken igen.");
        if (!before) body.replaceChildren(el("small", "Sammenlignet med version " + row.version + ". Minus viser tidligere tekst og plus viser den nye.", "muted"));
        for (const old of data.versions) {
          const card = el("details", "", "work-version");
          card.open = !before && old === data.versions[0];
          const tag = old.review ? " · Gennemgået" : "";
          const diff = el("div", "", "work-diff");
          for (const line of old.changes.split("\n")) {
            if (line.startsWith("@@ ")) continue;
            const kind = line.startsWith("+") ? "added" : line.startsWith("-") ? "removed" : "";
            diff.append(el("div", line || "Ingen tekstændring", kind));
          }
          const full = el("details");
          full.append(el("summary", "Læs hele versionen"), el("pre", old.document, "work-document"));
          card.append(el("summary", "Version " + old.version + " · " + localDate(old.updated) + tag), diff, full);
          if (row.state === "completed") card.append(button("Gendan version " + old.version, async () => {
            if (!window.confirm("Gendan version " + old.version + " som ny kladde? Nuværende version gemmes i historikken. Ingen besked sendes.")) return;
            await post("work/restore", {id:row.id, seq:row.seq, version:old.version, confirmed:true});
            await refresh();
          }));
          body.append(card);
        }
        if (data.moreBefore) {
          const more = button("Vis ældre versioner", async () => { await load(data.moreBefore); more.remove(); });
          body.append(more);
        }
        if (!before && row.state === "completed" && data.options?.length) body.append(rulePicker(row, data));
      }
      panel.addEventListener("toggle", async () => {
        if (!panel.open) return;
        body.replaceChildren(el("p", "Henter lokale versioner…"));
        try { await load(); } catch (e) { body.replaceChildren(el("p", e.message)); }
      });
      return panel;
    }

    function paint() {
      const signature = selected + JSON.stringify(rows.map(r => [r.id, r.updated]));
      if (signature === stamp) return;
      stamp = signature;
      nav.replaceChildren();
      const recentRows = rows.slice(0, 12);
      const older = rows.slice(12).find(item => item.id === selected);
      if (older) recentRows.unshift(older);
      for (const row of recentRows) {
        const n = button(row.title, () => { remember(row.id); paint(); });
        n.classList.toggle("selected", row.id === selected);
        n.setAttribute("aria-pressed", String(row.id === selected));
        n.append(el("small", states[row.state] || row.state)); nav.append(n);
      }
      const row = rows.find(r => r.id === selected);
      const next = selected + "|" + (row?.updated || "");
      // Changes to other work must never steal focus from an in-progress correction.
      if (detailStamp === next) return;
      detailStamp = next;
      const focused = detail.querySelector(".work-editor textarea:focus");
      const caret = focused && restored === selected ? [focused.selectionStart, focused.selectionEnd] : null;
      detail.replaceChildren();
      if (restored !== selected) {
        // Returning to a task must bring back its pending approval in the live thread.
        shownUI.delete(selected);
        restored = selected; onRestore?.(row || null);
      }
      if (!row) {
        detail.append(el("p", "Fortæl Arian, hvad du vil have gjort. Plan, kilder og resultat samles her, mens samtalen fortsætter.", "muted"));
        return;
      }
      detail.append(el("h3", row.title), el("p", states[row.state], "status-pill"));
      if (row.plan?.length) { const plan = el("ol", "", "work-plan"); row.plan.forEach(text => plan.append(el("li", text))); detail.append(plan); }
      const controls = el("div", "", "button-row");
      if (["queued", "working", "waiting"].includes(row.state)) controls.append(button("Vent", () => control("vent")));
      else if (row.state !== "cancelled" && !(row.method && row.state === "completed") &&
        !(row.webRequested && !row.evidence && !row.child)) controls.append(button("Fortsæt", () => control("fortsæt")));
      if (!["completed", "cancelled"].includes(row.state)) controls.append(button("Stop opgaven", () => control("stop")));
      if (row.method) {
        const recent = row.events?.at(-1);
        if (recent && ["status", "step"].includes(recent.kind)) detail.append(el("p", recent.text, "muted"));
        if (row.model) detail.append(el("small", "Lokal model · " + row.model));
        if (row.ruleTitle) detail.append(el("small", "Regel for denne opgave · " + row.ruleTitle, "muted"));
        if (row.state === "completed" && row.document) {
          const reviewed = row.review ? "Gennemgået " + localDate(row.review.at) : "Kladde klar til gennemgang";
          detail.append(el("strong", reviewed + " · filen er læst tilbage"));
        }
        const active = ["working", "waiting", "queued"].includes(row.state);
        if (row.after || active || row.state === "completed") {
          const editor = editDocument(row, active);
          detail.append(editor);
          const input = editor.querySelector("textarea");
          if (input && caret) { input.focus({preventScroll:true}); input.setSelectionRange(...caret); }
        }
        if (row.evidence) {
          const sources = el("details");
          sources.append(el("summary", "Kildegrundlag · " + (row.evidence.caseTitle || "Websøgning")));
          if (row.evidence.sourceCount) sources.append(el("p", "Uddrag fra " + row.evidence.sources.length + " af " + row.evidence.sourceCount + " bilag. Gemmes sammen med opgaven.", "muted"));
          if (row.evidence.summary) sources.append(el("p", row.evidence.summary));
          for (const criterion of row.evidence.criteria || []) sources.append(el("p", "Krav · " + criterion));
          for (const [i, ref] of row.evidence.sources.entries()) {
            const name = "[" + (i + 1) + "] " + ref.title;
            let item = el("strong", name);
            if (ref.url) {
              try {
                const url = new URL(ref.url);
                if (url.protocol === "https:" && !url.username && !url.password) {
                  item = el("a", name); item.href = url.href; item.target = "_blank"; item.rel = "noopener noreferrer";
                }
              } catch {}
            }
            const card = el("div", "", "job");
            card.append(item);
            if (ref.partial) card.append(el("small", "Forkortet bilag · Tjek originalen ved tvivl om vilkår."));
            if (ref.excerpt) card.append(el("small", ref.excerpt));
            sources.append(card);
          }
          detail.append(sources);
        }
        controls.append(button("Brug metoden igen", () => chooseMethod(row.method)));
        if (["completed", "cancelled", "paused", "needsInput"].includes(row.state) && !row.child) {
          const remove = button("Slet opgave", async () => {
            if (!window.confirm("Slet opgaven, dens kildetekster, rettelser og alle versioner af det lokale dokument? Gemte regler, originale bilag, eksporterede kopier og separat webresearch bevares.")) return;
            await post("work/remove", {id: row.id, confirmed: true, seq: row.seq});
            if (selected === row.id) remember("");
            past.open = false; previous.replaceChildren();
            pendingSelections.delete(row.id); corrections.delete(row.id); seen.delete(row.id); await refresh();
          });
          remove.className = "button danger"; controls.append(remove);
        }
      }
      detail.append(controls);
      const history = el("details"); history.append(el("summary", "Se hvad Arian har gjort"));
      for (const e of row.events || []) {
        if (e.kind === "observation") continue;
        history.append(el("p", e.text, e.kind === "user" ? "muted" : ""));
      }
      detail.append(history);
      if (row.answer) detail.append(el("div", row.answer, "work-answer"));
      if (row.document) {
        const doc = el("details"); doc.open = true;
        const title = row.method && row.state !== "completed" ? "Tidligere gemt dokument" : "Dit dokument";
        const version = row.version || 1;
        doc.append(el("summary", row.method ? title + " · Version " + version : title), el("pre", row.document, "work-document"));
        if (row.method && row.state === "completed") {
          if (row.draft) doc.append(selectionEditor(row, version));
          doc.append(button(row.review ? "Fjern markering" : "Markér som gennemgået", async () => {
            const note = row.review ? "Fjern markeringen fra denne version?" :
              "Markér version " + version + " som gennemgået? Det sendes ingen steder og giver ingen nye tilladelser.";
            if (!window.confirm(note)) return;
            await post("work/review", {id:row.id, seq:row.seq, version, confirmed:true, undo:!!row.review});
            await refresh();
          }));
        }
        doc.append(button("Gem dokument", async () => {
          const blob = new Blob([row.document], {type: "text/markdown;charset=utf-8"});
          const url = URL.createObjectURL(blob), a = el("a"); a.href = url; a.download = "Arian-" + row.id.slice(5, 13) + ".md"; a.click(); setTimeout(() => URL.revokeObjectURL(url), 1000);
        })); detail.append(doc);
        if (row.method && version > 1) detail.append(versionPanel(row));
      }
      if (["approval", "needsInput"].includes(row.state) && row.ui && shownUI.get(row.id) !== JSON.stringify(row.ui)) {
        shownUI.set(row.id, JSON.stringify(row.ui)); render({...row.ui, agentTask: row.id});
      }
    }
    async function refresh() {
      if (busy || disposed) return;
      busy = true;
      try {
        const selection = selected;
        const suffix = selection ? "?selected=" + encodeURIComponent(selection) : "";
        const data = await request("/api/desktop/work" + suffix);
        if (selection !== selected) return;
        rows = data.tasks || [];
        if (selected && !rows.some(row => row.id === selected)) remember("");
        for (const row of rows) {
          const last = seen.get(row.id);
          if (last !== undefined && row.id === selected && restored === selected) {
            const updates = row.events.filter(e => e.id > last && ["step", "answer", "status"].includes(e.kind));
            for (const e of updates) onUpdate?.(row.id, e.text, e.kind);
          }
          seen.set(row.id, row.seq || 0);
        }
        paint(); status.textContent = "";
        lastChecked = new Date();
        drawActivity();
      } catch (e) { status.textContent = e.message; drawActivity(true); }
      finally { busy = false; if (!disposed) { clearTimeout(timer); timer = setTimeout(refresh, 2500); } }
    }
    async function memories() {
      const data = await request("/api/desktop/memory");
      memoryRoot.querySelector(".memory-content")?.remove();
      const box = el("div", "", "stack memory-content");
      box.append(el("p", "Det, du udtrykkeligt beder Arian huske. Rettelser erstatter den tidligere værdi i nye svar.", "muted"));
      for (const row of data.memories || []) {
        const text = el("textarea"); text.value = row.text; text.rows = 2; text.maxLength = 500;
        const item = el("div", "", "stack"); item.append(field("Præference " + row.id, text), el("small", [row.source, row.updated && new Date(row.updated).toLocaleString("da-DK")].filter(Boolean).join(" · ")));
        item.append(button("Gem rettelse", async () => { await post("memory", {action: "edit", id: row.id, text: text.value}); await memories(); }), button("Glem", async () => { await post("memory", {action: "remove", id: row.id}); await memories(); }));
        if (row.previous) { const old = el("details"); old.append(el("summary", "Tidligere værdi"), el("p", row.previous)); item.append(old); }
        box.append(item);
      }
      const add = el("input"); add.maxLength = 500;
      box.append(field("Noget Arian skal huske", add), button("Husk dette", async () => { await post("memory", {action: "save", text: add.value}); await memories(); })); memoryRoot.append(box);
    }
    async function watches() {
      const data = await request("/api/desktop/followups");
      followupRoot.querySelector(".watch-content")?.remove();
      const box = el("div", "", "stack watch-content");
      box.append(el("p", "Følg nye mails i den valgte sag hvert femte minut, mens PC’en kører. Nye svar gemmes som bilag. Kun genkendte tilbud med pris sammenholdes med dine krav. Del sagen for at læse dem på din iPhone.", "muted"));
      for (const row of data.watches || []) {
        const item = el("div", "", "stack work-version");
        const actions = el("div", "", "button-row");
        const change = async action => {
          await post("followups", {action, id:row.id});
          await watches();
        };
        item.append(el("strong", row.query), el("p", row.detail),
          el("small", row.checked ? "Senest kontrolleret " + localDate(row.checked) : "Første kontrol afventer"));
        if (row.enabled) actions.append(button("Tjek nu", () => change("check")));
        actions.append(button(row.enabled ? "Pause opfølgning" : "Fortsæt opfølgning", () => change(row.enabled ? "pause" : "resume")),
          button("Fjern opfølgning", async () => {
            if (window.confirm("Stop og slet opfølgningen? Allerede gemte bilag, noter og dine mails bevares.")) await change("remove");
          }));
        item.append(actions);
        box.append(item);
        if (checkedWatches.has(row.id) && checkedWatches.get(row.id) !== row.checked && /^[1-9]/.test(row.detail)) onUpdate?.("watch-" + row.id, row.detail, "answer");
        checkedWatches.set(row.id, row.checked);
      }
      followupRoot.insertBefore(box, watchForm);
    }
    const watchForm = el("div", "", "stack");
    const query = el("input"); query.placeholder = "from:værksted@example.dk subject:tilbud"; query.maxLength = 160;
    watchForm.append(field("Gmail-søgning til den valgte sag", query), button("Følg nye svar", async () => {
        const caseId = currentCase?.(); if (!caseId) throw new Error("Vælg først en sag under Mine sager og dokumenter.");
        await post("followups", {action: "create", caseId, query: query.value}); query.value = ""; await watches();
    })); followupRoot.append(watchForm);
    memoryRoot.addEventListener("toggle", () => { if (memoryRoot.open) memories().catch(e => { status.textContent = e.message; }); });
    followupRoot.addEventListener("toggle", () => { if (followupRoot.open) watches().catch(e => { status.textContent = e.message; }); });
    const watchTimer = setInterval(() => { watches().catch(() => {}); }, 30000);
    window.addEventListener("pagehide", () => { disposed = true; clearTimeout(timer); clearInterval(watchTimer); }, {once: true});
    watches().catch(() => {});
    refresh();
    return {active: () => selected || null, select: id => { if (id !== selected) remember(id); refresh(); },
      visit: id => { if (rows.some(row => row.id === id)) visitTask(id); else { remember(id); refresh(); } },
      memory: memories};
  }
};
