"use strict";

window.FadedCases = {
  mount(element, transport) {
    const {root, request} = transport ? {root: element, request: transport} : element;
    const endpoint = "/api/desktop/cases";
    const storeKey = "faded.arian.currentCase";
    const make = (tag, text = "") => {
      const node = document.createElement(tag);
      node.textContent = text;
      return node;
    };
    const field = (label, input) => {
      const el = make("label", label);
      el.append(input);
      return el;
    };
    const input = (placeholder, area = false) => {
      const el = make(area ? "textarea" : "input");
      el.placeholder = placeholder;
      if (area) el.rows = 3;
      return el;
    };
    const select = choices => {
      const el = make("select");
      for (const [value, label] of choices) {
        const option = make("option", label);
        option.value = value;
        el.append(option);
      }
      return el;
    };
    const button = (text, fn) => {
      const node = make("button", text);
      node.type = "button";
      node.className = "button secondary";
      node.addEventListener("click", () => run(fn));
      return node;
    };
    const details = (name, ...elements) => {
      const el = make("details");
      el.append(make("summary", name), ...elements);
      return el;
    };
    const group = (...elements) => {
      const el = make("div");
      el.className = "stack";
      el.append(...elements);
      return el;
    };
    const roleNames = [["source", "Bilag"], ["requirements", "Krav"], ["offer", "Tilbud"]];
    const kinds = Object.entries({note: "Note", decision: "Beslutning", task: "Næste skridt", done: "Meldt udført", draft: "Udkast"});
    const stateNames = {supports: "Understøttet", gap: "Mulig afvigelse", review: "Se tekststed", unconfirmed: "Ikke belyst"};
    let wanted = "";
    try { wanted = localStorage.getItem(storeKey) || ""; } catch {}
    let record = null, busy = false, revision = 0;
    const status = make("p");
    status.setAttribute("role", "status");
    const work = group();
    const nav = group();
    root.append(nav, status, work);

    function remember(id) {
      wanted = id || "";
      try {
        if (wanted) localStorage.setItem(storeKey, wanted);
        else localStorage.removeItem(storeKey);
      } catch {}
    }
    function display(row) {
      remember(row?.id);
      record = row || null;
      draw();
    }
    async function run(fn) {
      if (busy) return;
      busy = true;
      status.textContent = "Arbejder…";
      root.setAttribute("aria-busy", "true");
      try { await fn(); if (status.textContent === "Arbejder…") status.textContent = ""; }
      catch (error) { status.textContent = error.message || "Sagen kunne ikke hentes."; }
      finally { busy = false; root.removeAttribute("aria-busy"); }
    }
    const post = (body) => request(endpoint, {body});
    async function change(action, data = {}) {
      const row = await post({caseId: record.id, action, ...data});
      display(row);
      return row;
    }
    function drawNav(rows) {
      const list = select([["", "Vælg en sag"], ...rows.map(r => [r.id, r.title])]);
      list.value = wanted;
      list.onchange = () => run(async () => {
        if (list.value) await open(list.value);
        else display(null);
      });
      const name = input("Fx tre tilbud på vinduer");
      name.maxLength = 120;
      nav.replaceChildren(field("Arbejd videre med", list), details("Ny sag", field("Sagsnavn", name),
        button("Opret sag", async () => {
          const next = await post({action: "create", title: name.value, requestId: crypto.randomUUID()});
          await refresh(next.id);
        })));
    }
    async function open(id) {
      const version = ++revision;
      const data = await request(endpoint + "/" + encodeURIComponent(id));
      if (version === revision) display(data);
    }
    async function refresh(id = wanted) {
      const version = ++revision;
      const page = await request(endpoint);
      if (version !== revision) return;
      const selected = page.cases.some(r => r.id === id) ? id : "";
      remember(selected);
      drawNav(page.cases);
      if (selected) await open(selected); else display(null);
    }
    async function showSource(source, panel, n = 0) {
      const data = await post({action: "read", caseId: record.id, sourceId: source.id});
      const readout = make("div");
      const count = data.passages.length;
      const start = n ? Math.max(0, n - 3) : 0;
      const stop = n ? Math.min(count, n + 2) : count;
      for (let i = start; i < stop; i++) {
        const el = make("p", (i + 1) + ". " + data.passages[i]);
        if (i + 1 === n) { const mark = make("mark", el.textContent); el.replaceChildren(mark); }
        readout.append(el);
      }
      panel.replaceChildren(readout, button("Luk tekststed", () => panel.replaceChildren()));
    }
    async function original(s) {
      const blob = await request(endpoint + "/" + record.id + "/sources/" + s.id, {binary: true});
      const url = URL.createObjectURL(blob);
      const a = make("a");
      a.href = url; a.download = s.name;
      a.click();
      setTimeout(() => URL.revokeObjectURL(url), 12000);
    }
    function documents(row) {
      const role = select(roleNames);
      const files = make("input");
      files.type = "file"; files.multiple = true; files.accept = ".pdf,.docx,.xlsx,.pptx,.md,.txt,.csv,.eml";
      const shelf = group();
      for (const s of row.sources) {
        const panel = group();
        const tools = [button("Læs tekst", () => showSource(s, panel)), button("Hent originalfil", () => original(s))];
        if (s.role === "requirements") tools.push(button("Brug som udgangspunkt for kravene", async () => {
          const data = await post({action: "read", caseId: row.id, sourceId: s.id});
          const el = work.querySelector("[data-criteria]");
          el.value = data.passages.filter(p => !/^Side \d+$/.test(p)).map(p => p.replace(/^\s*[-*•]+\s*/, "")).slice(0,16).join("\n");
          el.closest("details").open = true; el.focus();
          status.textContent = "Gennemgå kravene, og tryk Gem krav.";
        }));
        tools.push(button("Fjern fra sagen", async () => {
          if (window.confirm("Fjern " + s.name + " og sammenligningen, der bruger bilaget?"))
            await change("removeSource", {sourceId: s.id, confirmed: true});
        }));
        shelf.append(details(s.name + " · " + Object.fromEntries(roleNames)[s.role], ...tools, panel));
      }
      const attach = button("Tilføj de valgte filer", async () => {
        const selected = [...files.files];
        if (!selected.length) throw Error("Vælg først en eller flere filer.");
        let index = 0;
        try {
          for (const f of selected) {
            if (f.size > 8000000) throw Error(f.name + " er større end 8 MB.");
            status.textContent = "Læser " + f.name + " (" + (++index) + "/" + selected.length + ")…";
            await request(endpoint + "/" + row.id + "/sources?" + new URLSearchParams({name: f.name, role: role.value}), {body: f});
          }
        } finally { await open(row.id); }
        status.textContent = "Bilagene er gemt i sagen.";
      });
      const search = input("Søg fx på afsender eller emne");
      const matches = group();
      const mails = details("Hent en mail fra Gmail", field("Gmail-søgning", search), button("Find mails", async () => {
        const data = await post({action: "mailSearch", caseId: row.id, query: search.value});
        matches.replaceChildren();
        for (const m of data.messages)
          matches.append(button([m.subject || "Uden emne", m.sender].filter(Boolean).join(" · "), () =>
            change("attachMail", {messageID: m.id, role: role.value})));
        if (!data.messages.length) matches.append(make("p", "Ingen mails passer til søgningen."));
        else matches.prepend(make("p", "Vælg den mail, der skal gemmes i sagen."));
      }), matches);
      return details("Dokumenter og mails · " + row.sources.length, shelf, field("Gem bilag som", role),
        field("Vælg filer fra PC’en", files), attach, mails);
    }
    function comparisons(row) {
      const criteria = input("Ét krav per linje", true);
      criteria.dataset.criteria = "1";
      criteria.value = row.criteria.join("\n");
      const box = details("Sammenlign tilbud", field("Krav", criteria),
        button("Gem krav", () => change("criteria", {criteria: criteria.value.split(/\r?\n/).map(x => x.trim()).filter(Boolean)})),
        button("Sammenlign med de aktuelle tilbud", async () => {
          status.textContent = "Læser tilbuddene på PC’en og kontrollerer citater…";
          await change("compare"); work.querySelector("[data-comparison]").open = true;
          status.textContent = "Sammenligningen er klar.";
        }));
      box.dataset.comparison = "1";
      const report = row.report;
      if (report) {
        if (report.outdated) box.append(make("p", "Krav eller bilag er ændret. Kør sammenligningen igen."));
        box.append(make("p", "Vurderingen gælder de læste tekststeder. Åbn citatet for at kontrollere priser og vilkår."));
        const origins = group();
        for (const ref of report.requirementSources || []) {
          const panel = group(), source = row.sources.find(s => s.id === ref.sourceId);
          if (source) origins.append(button(ref.criterion + " · " + ref.name, () => showSource(source, panel, ref.passage)), panel);
        }
        if (origins.childElementCount) box.append(details("Krav i originaldokumenterne", origins));
        for (const offer of report.offers) {
          const sub = group(make("h4", offer.name));
          const source = row.sources.find(s => s.id === offer.sourceId);
          for (const result of offer.rows) {
            const panel = group();
            sub.append(make("strong", result.criterion), make("span", stateNames[result.status]));
            if (result.quote) sub.append(make("blockquote", result.quote));
            if (source && result.passage) sub.append(button("Se afsnit " + result.passage, () => showSource(source, panel, result.passage)), panel);
          }
          box.append(sub);
        }
      }
      if (row.criteria.length) {
        const name = input("Navn på den nye sag");
        box.append(details("Genbrug kravene i en ny sag", field("Sagsnavn", name), button("Opret med samme krav", async () => {
          const next = await post({action: "template", caseId: row.id, title: name.value, requestId: crypto.randomUUID()});
          await refresh(next.id);
        })));
      }
      return box;
    }
    function draw() {
      work.replaceChildren();
      if (!record) return;
      const row = record;
      const kind = select(kinds);
      const body = input("Hvad skal sagen huske?", true);
      body.maxLength = 4000;
      const ledger = group();
      for (const e of [...row.entries].reverse()) {
        ledger.append(make("strong", Object.fromEntries(kinds)[e.kind] + " · " + e.device),
          make("p", e.body));
      }
      work.append(make("h3", row.title), documents(row), comparisons(row),
        details("Noter og beslutninger · " + row.entries.length, field("Type", kind), field("Tekst", body),
          button("Gem i sagen", () => change("note", {kind: kind.value, text: body.value, requestId: crypto.randomUUID()})), ledger),
        button(row.shared ? "Stop deling med iPhone" : "Vis sagen på min parrede iPhone",
          () => change("share", {enabled: !row.shared})));
      if (row.shared) work.append(make("p", "Åbn Få det ordnet → Arians sager fra PC på din tilsluttede iPhone."));
      work.append(details("Administrér sag", button("Slet denne sag og dens kopier af bilag", async () => {
        if (!window.confirm("Slet " + row.title + " med alle sagsnoter og bilag permanent?")) return;
        await post({action: "remove", caseId: row.id, confirmed: true});
        await refresh("");
      })));
    }
    const render = data => {
      if (data?.caseId) {
        remember(data.caseId);
        return refresh(data.caseId).catch(error => { status.textContent = error.message; });
      }
    };
    root.addEventListener("toggle", () => { if (root.open) run(() => refresh()); });
    run(() => refresh());
    return {active: () => wanted || null, render, refresh};
  }
};
