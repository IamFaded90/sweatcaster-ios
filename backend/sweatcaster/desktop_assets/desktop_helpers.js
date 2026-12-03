"use strict";

window.FadedHelpers = {
  mount(root, request) {
    const make = (tag, text) => {
      const el = document.createElement(tag);
      if (text) el.textContent = text;
      return el;
    };
    const field = (parent, title, placeholder, tag = "textarea") => {
      const label = make("label", title);
      const el = make(tag);
      el.placeholder = placeholder;
      label.append(el);
      parent.append(label);
      return el;
    };
    const address = "/api/desktop/helpers";
    const saved = make("div");
    saved.hidden = true;
    const select = field(saved, "Gemt værktøj", "", "select");
    const input = field(saved, "Tekst at arbejde på", "Indsæt dine linjer");
    const output = make("pre");
    output.hidden = true;
    output.setAttribute("aria-label", "Resultat");
    const editor = make("details");
    editor.append(make("summary", "Lær Arian et nyt tekstværktøj"));
    const goal = field(editor, "Hvad skal værktøjet gøre med dine linjer?", "Fx find ordrenumrene efter # og fjern dubletter", "input");
    const examples = [1, 2].map(n => [field(editor, "Prøvetekst " + n, n === 1 ? "Ordre #123" : "Ordre #456"),
      field(editor, "Ønsket resultat " + n, n === 1 ? "123" : "456")]);
    const status = make("p");
    status.setAttribute("role", "status");
    function button(parent, title, run) {
      const b = make("button", title);
      b.className = "button secondary";
      b.type = "button";
      b.onclick = async () => {
        b.disabled = true;
        try { await run(); } catch (e) { status.textContent = e.message; }
        finally { b.disabled = false; }
      };
      parent.append(b);
      return b;
    }
    const example = button(editor, "Udfyld et eksempel", () => {
      goal.value = "Find numrene efter #. Fjern dubletter og behold rækkefølgen.";
      examples[0][0].value = "Ordre #125\nOrdre #100\nOrdre #125";
      examples[0][1].value = "125\n100";
      examples[1][0].value = "Bilag #84\nBilag #84\nBilag #22";
      examples[1][1].value = "84\n22";
      example.hidden = true;
      goal.focus();
    });
    const formFields = [goal, ...examples.flat()];
    formFields.forEach(el => el.addEventListener("input", () => {
      example.hidden = formFields.some(field => field.value.length > 0);
    }));
    function clearResult() {
      output.hidden = true;
      output.textContent = "";
    }
    select.addEventListener("change", clearResult);
    input.addEventListener("input", clearResult);
    async function refresh(id = select.value) {
      const data = await request(address);
      select.replaceChildren(...data.helpers.map(h => new Option(h.title, h.id)));
      saved.hidden = !data.helpers.length;
      if (data.helpers.some(h => h.id === id)) select.value = id;
      if (saved.hidden) editor.open = true;
    }
    button(editor, "Lav og afprøv med OpenCode", async () => {
      status.textContent = "Den lokale kodemodel laver en opskrift. Begge prøver skal bestå.";
      const h = await request(address, {body:{action:"create", goal:goal.value,
        examples:examples.map(([i,o]) => ({input:i.value, output:o.value}))}});
      await refresh(h.id);
      clearResult();
      editor.open = false;
      status.textContent = "Værktøjet bestod begge prøver og er gemt på PC’en.";
    });
    button(saved, "Kør på min tekst", async () => {
      const data = await request(address, {body:{action:"run", id:select.value, text:input.value}});
      output.textContent = data.result || "(tomt resultat)";
      output.hidden = false;
    });
    button(saved, "Fjern værktøj", async () => {
      if (!confirm("Fjern det valgte tekstværktøj fra denne PC?")) return;
      await request(address, {body:{action:"remove", id:select.value}});
      clearResult();
      await refresh();
    });
    saved.append(output);
    root.append(saved, editor, status);
    root.addEventListener("toggle", () => { if (root.open) refresh().catch(e => {status.textContent = e.message;}); });
  }
};
