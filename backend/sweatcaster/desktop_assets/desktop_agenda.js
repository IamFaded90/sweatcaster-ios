"use strict";

window.FadedAgenda = {
  mount({root, request, send}) {
    let active = null;
    let editor = null;
    let choices = [];
    const make = (name, text = "") => {
      const el = document.createElement(name);
      el.textContent = text;
      return el;
    };
    const action = (label, fn) => {
      const b = make("button", label);
      b.type = "button";
      b.className = "button secondary";
      b.addEventListener("click", fn);
      return b;
    };
    const status = make("div");
    status.setAttribute("role", "status");
    async function refresh() {
      status.textContent = "Henter status fra den parrede PC-tjeneste…";
      try {
        const data = await request("/api/desktop/agenda");
        status.replaceChildren();
        if (!data.receiverReady) status.append(make("p", "Vælg Forbindelser → Apple og iPhone → Modtag fra denne PC på iPhone."));
        const items = Array.isArray(data.items) ? data.items : [];
        if (!items.length) status.append(make("p", "Ingen aftaler eller påmindelser i køen."));
        for (const row of items.slice(0, 8)) {
          const label = {pending: "Venter på iPhone", saved: "Gemt på iPhone", needsReview: "Se på iPhone", failed: "Kunne ikke gemmes"}[row.state];
          status.append(make("p", [row.title, label, row.detail].filter(Boolean).join(" · ")));
        }
      } catch (error) {
        status.textContent = error.message;
      }
    }
    const controls = make("div");
    controls.className = "button-row";
    for (const [label, kind] of [["Ny påmindelse", "reminder"], ["Ny aftale", "event"]]) {
      controls.append(action(label, () => send({action: "agenda-draft", agenda: {
        kind, id: crypto.randomUUID(), title: "", start: "", end: "", location: ""
      }})));
    }
    controls.append(action("Tjek levering", refresh));
    root.append(controls, status);
    root.addEventListener("toggle", () => { if (root.open) refresh(); });

    function dismiss() {
      if (editor) editor.disabled = true;
      editor = null;
      active = null;
    }
    function render(data, bubble) {
      if (data.agendaReceipt || data.agendaDismissed) {
        dismiss();
        if (root.open) refresh();
        if (data.agendaReceipt) bubble.append(action("Se levering på iPhone", () => { root.open = true; refresh(); root.scrollIntoView({block: "nearest"}); }));
      }
      choices = data.agendaChoices || [];
      for (const [index, choice] of choices.entries()) {
        bubble.append(action([String(index + 1) + ". " + choice.title, choice.start.replace("T", " ")].filter(Boolean).join(" · "), () => send({action: "agenda-draft", agenda: choice})));
      }
      if (!data.agendaDraft) {
        if (!data.retainAgenda) dismiss();
        return;
      }
      dismiss();
      active = {...data.agendaDraft};
      const fields = make("fieldset");
      editor = fields;
      fields.className = "stack agenda-fields";
      fields.append(make("legend", active.kind === "event" ? "Aftale i Kalender" : "Påmindelse"));
      for (const [key, title, type] of [
        ["title", "Titel", "text"], ["start", active.kind === "event" ? "Starter" : "Tidspunkt (valgfrit)", "datetime-local"],
        ...(active.kind === "event" ? [["end", "Slutter", "datetime-local"], ["location", "Sted (valgfrit)", "text"]] : [])
      ]) {
        const label = make("label", title);
        const input = make("input");
        input.type = type;
        input.value = active[key] || "";
        input.maxLength = key === "location" ? 240 : 120;
        input.addEventListener("input", () => { if (editor === fields) active[key] = input.value; });
        label.append(input);
        fields.append(label);
      }
      fields.append(action("Send til iPhone", () => send({action: "agenda-submit", agenda: {...active}})),
        action("Læg udkastet væk", dismiss));
      bubble.append(fields);
    }
    function choose(message) {
      if (!choices.length || typeof message !== "string") return null;
      const m = /^(?:(?:vælg|tag) )?(?:(?:nummer|nr\.?|den) )?(1|2|3|4|5|6|et|en|to|tre|fire|fem|seks|første|anden|tredje|fjerde|femte|sjette)[.! ]*$/i.exec(message.trim());
      const ranks = {et:1, en:1, første:1, to:2, anden:2, tre:3, tredje:3, fire:4, fjerde:4, fem:5, femte:5, seks:6, sjette:6};
      return m && choices[(ranks[m[1].toLowerCase()] || Number(m[1])) - 1];
    }
    return {render, choose, current: () => active && {...active}};
  }
};
