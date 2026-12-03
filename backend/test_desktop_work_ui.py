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
