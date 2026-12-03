"""Local browser regression using the shipped agenda UI and a disconnected delivery fixture."""

import os
from pathlib import Path
import shutil
import subprocess

import pytest


@pytest.mark.skipif(os.environ.get("FADEDAI_LOCAL_BROWSER_SMOKE") != "1", reason="Uses a local headless browser")
def test_desktop_agenda_draft_delivery_and_spoken_choice(tmp_path):
    browser = (shutil.which("chromium") or shutil.which("google-chrome") or
               str(Path(os.environ.get("ProgramFiles(x86)", "")) / "Microsoft/Edge/Application/msedge.exe"))
    assert Path(browser).is_file()
    script = Path(__file__).parent / "sweatcaster/desktop_assets/desktop_agenda.js"
    page = tmp_path / "agenda.html"
    page.write_text("""<!doctype html><meta charset="utf-8"><details id="root"><summary>Kalender</summary></details>
<div id="chat"></div><output id="result">RUNNING</output><script>"""
                    + script.read_text(encoding="utf-8") + """</script><script>
(async () => {
  const root = document.querySelector('#root'), chat = document.querySelector('#chat');
  const receipt = {title:'Tandlæge',state:'pending'};
  const requests = [];
  let delivery = [];
  const agenda = FadedAgenda.mount({root, request: async path => {
    if (path !== '/api/desktop/agenda') throw Error('unexpected path');
    return {receiverReady:true,items:delivery};
  }, send: body => {
    requests.push(body);
    if (body.action === 'agenda-draft') agenda.render({agendaDraft:body.agenda},chat);
    if (body.action === 'agenda-submit') {
      delivery = [receipt];
      agenda.render({agendaReceipt:receipt},chat);
    }
  }});
  const check = (v, msg) => {if (!v) throw Error(msg);};
  const click = (node,label) => {
    const b = [...node.querySelectorAll('button')].find(x => x.textContent === label && !x.closest(':disabled'));
    check(b,'button '+label); b.click();
  };
  const edit = (name,val) => {
    const i = [...chat.querySelectorAll('fieldset:not(:disabled) label')].find(x => x.firstChild.textContent === name)?.querySelector('input');
    check(i,'field '+name); i.value=val; i.dispatchEvent(new Event('input',{bubbles:true}));
  };
  root.open=true;
  click(root,'Ny aftale');
  check(agenda.current().kind==='event' && !!agenda.current().id,'new event with ID');
  edit('Titel','Tandlæge');edit('Starter','2026-12-10T12:15');edit('Slutter','2026-12-10T13:00');
  edit('Sted (valgfrit)','Klinikken');
  click(chat,'Send til iPhone');
  const body=requests.at(-1);
  check(body.action==='agenda-submit' && body.agenda.location==='Klinikken' && body.agenda.end==='2026-12-10T13:00','edited body');
  await Promise.resolve();
  check(root.textContent.includes('Venter på iPhone')&&!root.textContent.includes('Gemt på iPhone'),'no premature saved state');
  receipt.state='saved';click(root,'Tjek levering');await Promise.resolve();
  check(root.textContent.includes('Gemt på iPhone')&&!root.textContent.includes('Venter på iPhone'),'acknowledged');
  check(!agenda.current()&&chat.querySelector('fieldset').disabled,'old form locked');
  click(root,'Ny påmindelse');edit('Titel','Husk madpakke');
  const draft=agenda.current();
  check(draft.kind==='reminder' && draft.start==='','untimed reminder');
  agenda.render({retainAgenda:true},chat);
  check(agenda.current().id===draft.id,'voice clarification preserves draft');
  click(chat,'Læg udkastet væk');check(!agenda.current(),'discard');
  const picked={...draft,title:'Ring til Bo',start:'2026-12-11T09:00'};
  agenda.render({agendaChoices:[draft,picked]},chat);
  const voice=agenda.choose('vælg nummer to');
  check(voice.title===picked.title && !agenda.choose('nummer seks'),'numbered spoken choice');
  agenda.render({agendaDraft:voice},chat);
  edit('Tidspunkt (valgfrit)','2026-12-11T11:00');
  click(chat,'Send til iPhone');
  check(requests.at(-1).agenda.title==='Ring til Bo' && requests.at(-1).agenda.start==='2026-12-11T11:00','spoken reminder edited and queued');
  result.textContent='PASS';
})().catch(err=>result.textContent='FAIL '+err.message);
</script>""", encoding="utf-8")
    # Edge's launcher may return before its --dump-dom subprocess writes stdout.
    # Use the same explicit browser connection as the other desktop UI checks.
    from playwright.sync_api import sync_playwright, expect
    with sync_playwright() as pw:
        instance = pw.chromium.launch(executable_path=browser)
        tab = instance.new_page()
        tab.goto(page.as_uri())
        expect(tab.locator("#result")).to_have_text("PASS", timeout=10000)
        instance.close()
