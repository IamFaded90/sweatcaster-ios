/* Live view of a chosen Windows window. All requests stay in the local app. */
(() => {
  "use strict";

  function node(tag, name = "", text = "") {
    const element = document.createElement(tag);
    if (name) element.className = name;
    if (text) element.textContent = text;
    return element;
  }

  function button(label, type, listener) {
    const control = node("button", "button " + type, label);
    control.type = "button";
    control.addEventListener("click", listener);
    return control;
  }

  function mount({root, request}) {
    if (!root || typeof request !== "function") return null;
    const base = "/api/desktop/live";
    const allowed = /^[A-Za-z0-9_-]{1,80}$/;
    const heading = node("h2", "", "Windows live");
    const status = node("span", "arian-live-badge", "Klar");
    const frame = node("div", "arian-live-frame");
    const preview = node("img", "arian-live-picture");
    const placeholder = node("div", "arian-live-placeholder", "Vælg det vindue, du vil følge.");
    const details = node("p", "muted arian-live-detail");
    const timeline = node("ol", "arian-live-steps");
    const picker = node("select", "arian-live-picker");
    const pickerRow = node("div", "arian-live-selection");
    const windowRow = node("div", "arian-live-window-actions");
    const listWindows = button("Vælg vindue", "secondary", loadWindows);
    const open = button("Se live", "primary", () => {
      if (picker.value) watch({id: picker.value, title: picker.selectedOptions[0].textContent});
    });
    const takeover = button("Jeg tager over", "primary", () => control("takeover"));
    const stop = button("Stop", "arian-live-stop", () => control("stop"));
    const close = button("Luk visning", "subtle", closeView);
    const bar = node("header", "arian-live-header");
    const label = node("p", "arian-live-window-title");
    const seenJobs = new Set();
    let active = null;
    let target = null;
    let visible = !root.closest("[hidden]");
    let destroyed = false;
    let epoch = 0;
    let pending = null;
    let timer = null;
    let previousPicture = "";
    let previousSteps = "";
    let controlling = false;
    let lastStatus = null;

    root.classList.add("arian-live-panel");
    picker.setAttribute("aria-label", "Vindue til livevisning");
    label.hidden = true;
    details.setAttribute("role", "status");
    timeline.setAttribute("aria-label", "Udførte trin i vinduet");
    timeline.hidden = true;
    preview.alt = "";
    preview.hidden = true;
    windowRow.hidden = true;
    pickerRow.hidden = true;
    open.disabled = true;
    picker.addEventListener("change", () => { open.disabled = !picker.value; });
    bar.append(heading, status);
    frame.append(placeholder, preview);
    pickerRow.append(picker, open);
    windowRow.append(takeover, stop, close);
    root.replaceChildren(bar, label, frame, details, listWindows, pickerRow, timeline, windowRow);

    function text(element, value) {
      if (element.textContent !== value) element.textContent = value;
    }

    function badge(value, tone) {
      text(status, value);
      status.dataset.tone = tone;
    }

    function clearPicture(message) {
      previousPicture = "";
      preview.hidden = true;
      preview.removeAttribute("src");
      placeholder.hidden = false;
      text(placeholder, message);
    }

    function displayTitle(title) {
      const value = typeof title === "string" ? title.trim() : "";
      label.hidden = !value;
      text(label, value);
      preview.alt = value ? "Det valgte Windows-vindue: " + value : "Det valgte Windows-vindue";
    }

    function updateActions() {
      windowRow.hidden = !target;
      takeover.hidden = !(target && target.job);
      stop.hidden = !(target && target.job);
      takeover.disabled = controlling || !active;
      stop.disabled = controlling || !active || !lastStatus?.cancellable;
      close.disabled = controlling;
    }

    function display(row) {
      if (!row) return;
      lastStatus = row;
      if (row.title) displayTitle(row.title);
      const modes = {
        queued: ["Klargør", "waiting"], working: ["Arian arbejder", "active"],
        waiting: ["Venter på vindue", "waiting"], watching: ["Live", "active"],
        ready: ["Færdig", "active"], needsInput: ["Afventer dig", "waiting"],
        failed: ["Afbrudt", "error"], cancelled: ["Stoppet", "idle"],
        handedOver: ["Du styrer", "idle"], unavailable: ["Lukket", "error"],
      };
      badge(...(modes[row.state] || ["Klar", "idle"]));
      text(details, row.summary || "");
      if (row.state === "unavailable") {
        clearPicture("Vælg vinduet igen for at fortsætte.");
      } else if (typeof row.jpeg === "string" && row.jpeg && row.jpeg !== previousPicture) {
        previousPicture = row.jpeg;
        preview.src = "data:image/jpeg;base64," + row.jpeg;
        preview.hidden = false;
        placeholder.hidden = true;
      } else if (!previousPicture) {
        text(placeholder, "Venter på det første billede fra Windows…");
      }
      const steps = Array.isArray(row.steps) ? row.steps.filter(item => typeof item === "string").slice(-3) : [];
      const key = JSON.stringify(steps);
      if (key !== previousSteps) {
        previousSteps = key;
        timeline.replaceChildren(...steps.map(step => node("li", "", step)));
        timeline.hidden = steps.length === 0;
      }
      updateActions();
    }

    function suspend() {
      epoch++;
      clearTimeout(timer);
      timer = null;
      pending?.abort();
      pending = null;
    }

    function release() {
      suspend();
      if (active) {
        const key = active.id;
        active = null;
        request(base + "/" + key + "/close", {body: {}}).catch(() => {});
      }
    }

    function closeView() {
      release();
      target = null;
      lastStatus = null;
      previousSteps = "";
      timeline.replaceChildren();
      timeline.hidden = true;
      displayTitle("");
      clearPicture("Vælg det vindue, du vil følge.");
      text(details, "");
      badge("Klar", "idle");
      updateActions();
    }

    async function loadWindows() {
      if (controlling) return;
      listWindows.disabled = true;
      pickerRow.hidden = false;
      picker.replaceChildren(new Option("Henter åbne vinduer…", ""));
      open.disabled = true;
      try {
        const result = await request("/api/desktop/windows");
        const windows = Array.isArray(result?.windows) ? result.windows : [];
        const options = windows.filter(item => allowed.test(item?.id || "") && typeof item?.title === "string")
          .map(item => new Option(item.title, item.id));
        picker.replaceChildren(new Option(options.length ? "Vælg et vindue" : "Ingen vinduer fundet", ""), ...options);
        if (options.length && visible) picker.focus();
      } catch (error) {
        picker.replaceChildren(new Option("Kunne ikke hente vinduer", ""));
        text(details, error.message);
      } finally {
        listWindows.disabled = false;
      }
    }

    function select(selection) {
      if (destroyed || controlling) return;
      release();
      target = selection;
      lastStatus = null;
      previousSteps = "";
      timeline.hidden = true;
      timeline.replaceChildren();
      pickerRow.hidden = true;
      displayTitle(selection.title);
      clearPicture("Forbinder til det valgte vindue…");
      text(details, "");
      badge("Klargør", "waiting");
      updateActions();
      if (visible && !document.hidden) start();
    }

    function watch(item) {
      if (typeof item === "string") item = {id: item};
      if (allowed.test(item?.id || "")) select({window: item.id, title: item.title});
    }

    function follow(job) {
      if (job?.kind !== "window" || !allowed.test(job.id || "") || seenJobs.has(job.id)) return;
      if (seenJobs.size >= 24) seenJobs.delete(seenJobs.values().next().value);
      seenJobs.add(job.id);
      select({job: job.id, title: job.title});
    }

    async function start() {
      if (!target || !visible || document.hidden || pending || destroyed) return;
      if (active) {
        poll(epoch);
        return;
      }
      const current = epoch;
      const controller = new AbortController();
      pending = controller;
      try {
        const session = await request(base, {body: target, signal: controller.signal});
        if (!allowed.test(session?.id || "")) throw new Error("Windows gav ingen gyldig livevisning.");
        if (current !== epoch || !visible || document.hidden) {
          request(base + "/" + session.id + "/close", {body: {}}).catch(() => {});
          return;
        }
        active = session;
        displayTitle(session.title);
      } catch (error) {
        if (!controller.signal.aborted && current === epoch) {
          badge("Afbrudt", "error");
          text(details, error.message);
          clearPicture("Vælg vinduet igen for at prøve.");
        }
      } finally {
        if (pending === controller) pending = null;
        updateActions();
      }
      if (current === epoch && active) poll(current);
    }

    async function poll(current) {
      if (current !== epoch || !active || pending || !visible || document.hidden || destroyed || controlling) return;
      const controller = new AbortController();
      pending = controller;
      const key = active.id;
      try {
        const row = await request(base + "/" + key, {signal: controller.signal});
        if (current !== epoch) return;
        display(row);
        if (row.state === "unavailable") {
          active = null;
          updateActions();
        }
      } catch (error) {
        if (!controller.signal.aborted && current === epoch) {
          active = null;
          badge("Afbrudt", "error");
          clearPicture("Vælg vinduet igen for at prøve.");
          text(details, error.message);
          updateActions();
          request(base + "/" + key + "/close", {body: {}}).catch(() => {});
        }
      } finally {
        if (pending === controller) pending = null;
      }
      if (current === epoch && active && visible && !document.hidden) {
        const interval = Math.max(1000, Math.min(3000, Number(active.interval) || 1500));
        timer = setTimeout(() => poll(current), interval);
      }
    }

    async function control(action) {
      if (!active || controlling) return;
      controlling = true;
      suspend();
      updateActions();
      const current = epoch;
      text(details, "Stopper Arian i Windows…");
      try {
        const result = await request(base + "/" + active.id + "/" + action, {body: {}});
        if (current !== epoch) return;
        if (action === "takeover") {
          const note = result.summary;
          closeView();
          badge("Du styrer", "idle");
          text(details, note || "Du kan nu selv arbejde i vinduet på PC’en.");
        } else {
          display(result);
        }
      } catch (error) {
        if (current === epoch) text(details, error.message);
      } finally {
        controlling = false;
        updateActions();
      }
      if (current === epoch && active) poll(current);
    }

    function setVisible(value) {
      value = Boolean(value);
      if (destroyed || visible === value) return;
      visible = value;
      if (!visible) {
        if (!controlling) suspend();
        clearPicture("Visningen er sat på pause.");
      } else if (target) {
        start();
      }
    }

    function visibility() {
      if (document.hidden) {
        if (!controlling) suspend();
        clearPicture("Visningen er sat på pause.");
      } else if (visible && target) {
        start();
      }
    }

    function destroy() {
      destroyed = true;
      closeView();
      document.removeEventListener("visibilitychange", visibility);
      window.removeEventListener("pagehide", destroy);
    }

    document.addEventListener("visibilitychange", visibility);
    window.addEventListener("pagehide", destroy);
    return {follow, watch, setVisible, destroy};
  }

  window.FadedDesktopLive = {mount};
})();
