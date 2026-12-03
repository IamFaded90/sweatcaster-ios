"use strict";

window.FadedPerformance = {
  mount(root, request) {
    const make = (tag, text) => {
      const el = document.createElement(tag);
      if (text) el.textContent = text;
      return el;
    };
    const address = "/api/desktop/performance";
    const form = make("form");
    const status = make("p");
    status.setAttribute("role", "status");
    const report = make("div");
    const choices = make("div");
    choices.className = "actions";
    const symptom = make("input");
    symptom.maxLength = 500;
    symptom.required = true;
    symptom.placeholder = "Fx når jeg skifter fane i Brave";
    const label = make("label", "Hvornår føles din PC langsom?");
    label.append(symptom);
    const windows = make("select");
    const windowLabel = make("label", "Vindue at måle på");
    windowLabel.append(windows);
    windows.add(new Option("Hele PC’en", ""));
    const start = make("button", "Mål mens jeg arbejder");
    start.type = "submit";
    start.className = "button primary";
    form.append(label, windowLabel, start);
    root.append(form, status, report, choices);
    let timer, loading = false;
    const refresh = async (body) => {
      if (loading) return;
      loading = true;
      clearTimeout(timer);
      choices.querySelectorAll("button").forEach(el => { el.disabled = true; });
      start.disabled = true;
      try {
        paint(await request(address, body ? {body} : {}));
      } catch (error) {
        status.textContent = error.message;
        choices.querySelectorAll("button").forEach(el => { el.disabled = false; });
        if (root.open) timer = setTimeout(() => refresh(), 4000);
      } finally {
        loading = false;
        start.disabled = false;
      }
    };
    function button(text, body) {
      const action = make("button", text);
      action.className = "button secondary";
      action.type = "button";
      action.onclick = () => refresh(body);
      choices.append(action);
    }
    function paint(data) {
      const busy = ["before", "after"].includes(data.state);
      form.hidden = busy || data.state === "restoreNeeded";
      status.textContent = [data.symptom, data.message, busy ? (data.progress || 0) + " %" : ""].filter(Boolean).join(" · ");
      report.replaceChildren();
      choices.replaceChildren();
      if (data.baseline) {
        const table = make("table");
        table.append(make("caption", data.window || "Hele PC’en"));
        const head = table.createTHead().insertRow();
        ["Måling (median)", "Før", "Efter"].forEach(s => head.append(make("th", s)));
        const rows = table.createTBody();
        for (const [k, title, unit] of [["cpu","CPU","%"],["gpu","Grafikkort","%"],["ram","RAM i brug","%"],["windowMs","Vinduesrespons","ms"]]) {
          if (k === "windowMs" && !data.window) continue;
          const row = rows.insertRow();
          row.append(make("th", title));
          for (const measurement of [data.baseline, data.comparison]) {
            const value = measurement?.values?.[k];
            row.append(make("td", Number.isFinite(value) ? value.toLocaleString("da-DK") + " " + unit : "—"));
          }
        }
        report.append(table);
        for (const [phase, m] of [["Før", data.baseline], ["Efter", data.comparison]]) {
          if (m) report.append(make("p", phase + " · Arian-opgaver: " + (m.jobs.join(", ") || (m.jobsUnavailable ? "ukendt" : "ingen observeret"))));
          if (m?.processes?.length) report.append(make("p", phase + " · Mest CPU: " + m.processes.map(p => p.name + " " + p.percent.toLocaleString("da-DK") + " %").join(", ")));
        }
      }
      if (data.state === "ready") {
        report.append(make("p", "Gentag samme arbejde under anden måling. Hvis du afprøver en ændring, stiller Arian den tilbage bagefter."));
        if (data.priorityOffer) button("Afprøv højere CPU-prioritet til " + data.priorityOffer.name,
          {action:"after", id:data.id, change:"priority", confirmed:true});
        if (data.offer) button("Afprøv " + data.offer.label, {action:"after", id:data.id, change:"power", confirmed:true});
        button("Gentag med nuværende indstillinger", {action:"after", id:data.id, change:"repeat"});
      }
      if (data.state === "restoreNeeded") button("Gendan indstillingen", {action:"restore", id:data.id});
      if (data.comparison) report.append(make("p", "Afprøvet: " + data.change + ". Belastningen kan variere mellem målingerne."));
      if (busy && root.open) timer = setTimeout(() => refresh(), 950);
    }
    form.onsubmit = (e) => {
      e.preventDefault();
      if (form.reportValidity()) refresh({action:"start", symptom:symptom.value, window:windows.value});
    };
    root.addEventListener("toggle", async () => {
      clearTimeout(timer);
      if (!root.open) return;
      refresh();
      try {
        const items = await request(address + "/windows");
        const selected = windows.value;
        windows.replaceChildren(new Option("Hele PC’en", ""));
        for (const w of items.windows) windows.add(new Option(w.title, w.id));
        windows.value = selected;
      } catch (error) { windowLabel.title = error.message; }
    });
  }
};
