import os
from pathlib import Path
from threading import Thread
from types import SimpleNamespace
from urllib.parse import urlsplit

import pytest


@pytest.mark.skipif(os.environ.get("FADEDAI_LOCAL_BROWSER_SMOKE") != "1", reason="Uses local Edge")
def test_real_work_ui_resume_memory_and_followups(tmp_path):
    from playwright.sync_api import sync_playwright, expect
    from sweatcaster.desktop_app import server
    from sweatcaster.desktop_followups import FollowUps
    from test_desktop_agent import Model, runner
    model = Model({"tool": "document", "text": "En kontrolleret guide."}, {"tool": "finish", "text": "Guiden er klar."})
    agent = runner(tmp_path, model, lambda *args: {"document": "En kontrolleret guide."})
    cases = SimpleNamespace(get=lambda key: {"criteria": []})
    app = SimpleNamespace(agent=agent, memory=agent.memory, followups=FollowUps(tmp_path,cases),
                          supervisor=SimpleNamespace(status=lambda: {"state": "running"}), repair_action=agent.route)
    path = Path(os.environ["ProgramFiles(x86)"]) / "Microsoft/Edge/Application/msedge.exe"
    with server(app, 0) as listener, sync_playwright() as pw:
        thread = Thread(target=listener.serve_forever); thread.start()
        try:
            browser = pw.chromium.launch(executable_path=str(path))
            page = browser.new_page(viewport={"width": 1440, "height": 1080}); errors=[]
            page.on("pageerror", lambda e: errors.append(str(e)))
            def isolate(route):
                feature = urlsplit(route.request.url).path.split("/")[3]
                if feature in {"work", "memory", "followups", "repair"}: return route.continue_()
                return route.fulfill(status=503, content_type="application/json", body='{"error":"Fixture"}')
            page.route("**/api/desktop/**", isolate)
            page.goto(f"http://127.0.0.1:{listener.server_port}/#repair")
            page.locator("#repair-input").fill("Undersøg og skriv en guide")
            page.locator("#repair-form button").click()
            expect(page.locator("#desktop-work").get_by_role("heading", name="Undersøg og skriv en guide")).to_be_visible(timeout=12000)
            key=agent.list()["tasks"][0]["id"]
            page.locator("#desktop-work").get_by_role("button", name="Vent", exact=True).click()
            expect(page.locator("#desktop-work .status-pill")).to_have_text("På pause")
            page.locator("#desktop-work").get_by_role("button", name="Fortsæt", exact=True).click()
            expect(page.locator("#desktop-work .status-pill")).to_have_text("Næste trin")
            agent.step(key); agent.step(key)
            expect(page.locator("#desktop-work .work-document")).to_have_text("En kontrolleret guide.",timeout=12000)
            page.reload()
            expect(page.locator("#desktop-work .work-document")).to_have_text("En kontrolleret guide.",timeout=12000)
            expect(page.locator("#repair-thread").get_by_text("Guiden er klar.",exact=True)).to_be_visible()
            page.locator("#arian-tools > summary").click()
            memory=page.locator("#desktop-memory"); memory.locator("summary").click()
            memory.get_by_label("Noget Arian skal huske").fill("Svar kort på dansk")
            memory.get_by_role("button",name="Husk dette").click()
            memory.get_by_label("Præference 1").fill("Svar grundigt på dansk")
            memory.get_by_role("button", name="Gem rettelse").click()
            expect(memory.get_by_text("Tidligere værdi", exact=True)).to_be_visible()
            expect(memory.get_by_label("Præference 1")).to_have_value("Svar grundigt på dansk")
            assert agent.memory.context()==["Svar grundigt på dansk"]
            watches=page.locator("#desktop-followups")
            watches.locator("summary").click()
            query=watches.get_by_label("Gmail-søgning til den valgte sag")
            query.fill("from:test@example.dk")
            watches.locator("summary").click(); watches.locator("summary").click()
            expect(query).to_have_value("from:test@example.dk")
            page.screenshot(path=str(Path(__file__).parent.parent/'.build/arian-workspace-ui.png'),full_page=True)
            assert errors==[]
            browser.close()
        finally:
            listener.shutdown(); thread.join()


@pytest.mark.skipif(os.environ.get("FADEDAI_LOCAL_BROWSER_SMOKE") != "1", reason="Uses local Edge")
def test_compare_scope_and_evidence_in_browser():
    """Only fictitious data. No service, live account, model or original user files."""
    from playwright.sync_api import sync_playwright, expect
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=str(Path(os.environ["ProgramFiles(x86)"])
                                                       / "Microsoft/Edge/Application/msedge.exe"))
        try:
            page = browser.new_page()
            page.set_default_timeout(5000)
            errors = []
            page.on("pageerror", lambda e: errors.append(str(e)))
            page.route("**/*", lambda route: route.abort())
            page.set_content('<div id="work"></div><details id="memory"></details><details id="follow"></details>')
            page.add_script_tag(path=str(Path(__file__).parent / "sweatcaster/desktop_assets/desktop_work.js"))
            page.evaluate("""() => {
              const data = {id:"test", title:"Tilbud", state:"completed", method:"compare", seq:1,
                events:[], updated:1, document:"🚗 Kort. Kort.", draft:"🚗 Kort. Kort.", evidence:{caseTitle:"Prøve", sourceCount:7,
                  sources:[{title:"A", partial:true, excerpt:"Fragt 25 kr."}]}};
              window.sent = [];
              const request = async (path,options) => {
                if (options?.body) { window.sent.push(options.body); return {agentTask:"test"}; }
                if (path.endsWith("skills")) return {model:"Test", methods:[
                  {id:"compare",title:"Tilbud",scope:"case"}, {id:"draft",title:"Kladde",scope:"case"}]};
                if (path.endsWith("cases")) return {cases:[{id:"c",title:"Prøve"}]};
                if (path.endsWith("scope/c")) return {count:7,generation:2,criteria:0,
                  sources:Array.from("ABCDEF",name=>({name,role:"offer"}))};
                if (path.endsWith("followups")) return {watches:[]};
                return {tasks:window.sent.length?[data]:[]};
              };
              FadedWork.mount({root:document.querySelector("#work"), memoryRoot:document.querySelector("#memory"),
                followupRoot:document.querySelector("#follow"), request,render:()=>{}});
            }""")
            methods = page.locator("#work .work-methods")
            methods.locator("summary").click()
            expect(methods).to_contain_text("priser, fragt")
            methods.locator("select").nth(1).select_option("c")
            expect(methods).to_contain_text("1 er udeladt")
            methods.locator("textarea").fill("Billigst med fragt?")
            methods.get_by_role("button", name="Lav dokument på PC").click()
            expect(page.locator(".work-detail")).to_contain_text("Forkortet bilag")
            assert page.evaluate("sent[0]") == {"caseId": "c", "generation": 2, "message": "Billigst med fragt?",
                                                "method": "compare", "excerptMode": "prices-v1"}
            methods.locator("summary").click()
            methods.locator("select").first.select_option("draft")
            expect(methods).to_contain_text("de første 1.100 tegn")
            methods.locator("textarea").fill("Lav en kladde")
            methods.get_by_role("button", name="Lav dokument på PC").click()
            assert "excerptMode" not in page.evaluate("sent[1]")
            editor = page.locator(".work-selection")
            editor.locator("summary").click()
            editor.locator("textarea").first.evaluate("n=>n.setSelectionRange(9,13)")
            expect(editor).to_contain_text("Markeret · Kort")
            editor.locator("textarea").last.fill("Præcist")
            page.once("dialog", lambda dialog: dialog.accept())
            editor.get_by_role("button", name="Gem kun markeringen").click()
            assert page.evaluate("sent[2]") == {"id":"test", "seq":1, "version":1, "confirmed":True, "start":8,
                                                "end":12, "selected":"Kort", "replacement":"Præcist"}
            assert not errors
        finally:
            browser.close()


def test_headquarters_projection_has_no_prompts_or_private_data():
    import shutil
    import subprocess
    node = shutil.which("node")
    if not node:
        pytest.skip("Node not installed")
    subprocess.run([node, "-e", """
      const assert = require("node:assert/strict");
      global.window = {};
      require("./sweatcaster/desktop_assets/desktop_work.js");
      const summary = window.FadedWork.activity([
        {id:"1",state:"completed",title:"secret",version:2,document:"secret"},
        {id:"2",state:"queued",method:"draft",goal:"secret"},
        {id:"3",state:"paused",updated:123},
        {id:"4",state:"approval",ui:{text:"secret"}},
        {id:"4",state:"approval"},
        {id:"5",state:"working",steps:2,method:"secret"},
        {id:"6",state:"waiting",events:[{text:"secret"}]},
        {id:"7",state:"cancelled"},
        {id:"secret",state:"working",private:true}
      ]);
      assert.deepEqual(summary.attention.map(item=>item.id), ["4","3"]);
      assert.deepEqual(summary.working.map(item=>item.id), ["5","6"]);
      assert.deepEqual(summary.queued.map(item=>item.id), ["2"]);
      assert.equal(summary.done[0].progress, "Version 2");
      assert.equal(summary.working[0].progress, "2 registrerede trin");
      assert.equal(JSON.stringify(summary).includes("secret"), false);
    """], cwd=Path(__file__).parent, check=True)


def test_headquarters_jobs_distinguish_queued_and_working_without_excerpts():
    from threading import Lock
    from sweatcaster.desktop_app import Desktop
    states = ["approval", "queued", "working", "waiting", "paused", "cancelled", "completed"]
    tasks = [{"id":str(i), "created":1, "state":state, "title":"secret", "events":[{"text":"secret"}]}
             for i, state in enumerate(states)]
    app = SimpleNamespace(side_lock=Lock(), repair_jobs={}, model_jobs={}, models=None, repair=None,
                          studios=SimpleNamespace(views=lambda: []), agent=SimpleNamespace(list=lambda: {"tasks": tasks}))
    jobs = Desktop.jobs(app)["jobs"]
    assert [job["state"] for job in jobs] == states[:-1] + ["ready"]
    assert [job["cancellable"] for job in jobs] == [False, True, True, True, False, False, False]
    assert "secret" not in str(jobs)
