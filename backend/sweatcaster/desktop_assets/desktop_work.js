"use strict";

window.FadedWork = {
  mount({root, memoryRoot, followupRoot, request, onUpdate, onRestore, render, currentCase}) {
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
    root.append(heading, status, nav, detail);
    const states = {queued: "Næste trin", working: "Arbejder", waiting: "Afventer værktøj", paused: "På pause", needsInput: "Venter på dig", approval: "Til gennemgang", completed: "Afsluttet", cancelled: "Stoppet"};
    async function control(message) {
      render(await post("work", {id: selected, message, caseId: currentCase?.()}));
      await refresh();
    }
    function paint() {
      const signature = selected + JSON.stringify(rows.map(r => [r.id, r.updated]));
      if (signature === stamp) return;
      stamp = signature;
      nav.replaceChildren();
      for (const row of rows.slice(0, 12)) {
        const n = button(row.title, () => { remember(row.id); paint(); });
        n.classList.toggle("selected", row.id === selected);
        n.setAttribute("aria-pressed", String(row.id === selected));
        n.append(el("small", states[row.state] || row.state)); nav.append(n);
      }
      detail.replaceChildren();
      const row = rows.find(r => r.id === selected);
      if (restored !== selected) { restored = selected; onRestore?.(row || null); }
      if (!row) {
        detail.append(el("p", "Fortæl Arian, hvad du vil have gjort. Plan, kilder og resultat samles her, mens samtalen fortsætter.", "muted"));
        return;
      }
      detail.append(el("h3", row.title), el("p", states[row.state], "status-pill"));
      if (row.plan?.length) { const plan = el("ol", "", "work-plan"); row.plan.forEach(text => plan.append(el("li", text))); detail.append(plan); }
      const controls = el("div", "", "button-row");
      if (["queued", "working", "waiting"].includes(row.state)) controls.append(button("Vent", () => control("vent")));
      else if (row.state !== "cancelled") controls.append(button("Fortsæt", () => control("fortsæt")));
      if (!["completed", "cancelled"].includes(row.state)) controls.append(button("Stop opgaven", () => control("stop")));
      detail.append(controls);
      const history = el("details"); history.append(el("summary", "Se hvad Arian har gjort"));
      for (const e of row.events || []) {
        if (e.kind === "observation") continue;
        history.append(el("p", e.text, e.kind === "user" ? "muted" : ""));
      }
      detail.append(history);
      if (row.answer) detail.append(el("div", row.answer, "work-answer"));
      if (row.document) {
        const doc = el("details"); doc.open = true; doc.append(el("summary", "Dit dokument"), el("pre", row.document, "work-document"));
        doc.append(button("Gem dokument", async () => {
          const blob = new Blob([row.document], {type: "text/markdown;charset=utf-8"});
          const url = URL.createObjectURL(blob), a = el("a"); a.href = url; a.download = "Arian-" + row.id.slice(5, 13) + ".md"; a.click(); setTimeout(() => URL.revokeObjectURL(url), 1000);
        })); detail.append(doc);
      }
      if (["approval", "needsInput"].includes(row.state) && row.ui && shownUI.get(row.id) !== JSON.stringify(row.ui)) {
        shownUI.set(row.id, JSON.stringify(row.ui)); render({...row.ui, agentTask: row.id});
      }
    }
    async function refresh() {
      if (busy || disposed) return;
      busy = true;
      try {
        const data = await request("/api/desktop/work"); rows = data.tasks || [];
        for (const row of rows) {
          const last = seen.get(row.id);
          if (last !== undefined && row.id === selected && restored === selected) {
            const updates = row.events.filter(e => e.id > last && ["step", "answer", "status"].includes(e.kind));
            for (const e of updates) onUpdate?.(row.id, e.text, e.kind);
          }
          seen.set(row.id, row.seq || 0);
        }
        paint(); status.textContent = "";
      } catch (e) { status.textContent = e.message; }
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
      box.append(el("p", "Følg nye mails i den valgte sag hvert femte minut, mens PC’en kører. Nye svar og sammenligninger gemmes i sagen. Del sagen for at læse dem på din iPhone.", "muted"));
      for (const row of data.watches || []) {
        const item = el("div", "", "stack"); item.append(el("strong", row.query), el("p", row.detail), el("small", row.checked ? "Senest kontrolleret " + new Date(row.checked * 1000).toLocaleString("da-DK") : "Første kontrol afventer"));
        item.append(button(row.enabled ? "Pause opfølgning" : "Fortsæt opfølgning", async () => { await post("followups", {action: row.enabled ? "pause" : "resume", id: row.id}); await watches(); }), button("Fjern opfølgning", async () => { await post("followups", {action: "remove", id: row.id}); await watches(); }));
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
    return {active: () => selected || null, select: id => { if (id !== selected) remember(id); refresh(); }, memory: memories};
  }
};
