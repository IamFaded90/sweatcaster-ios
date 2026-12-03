"""Use the actual desktop HTML, scripts and session-guarded endpoints with an isolated PC fixture."""

import os
from pathlib import Path
from threading import Thread
from types import SimpleNamespace
from urllib.parse import urlsplit

import pytest


@pytest.mark.skipif(os.environ.get("FADEDAI_LOCAL_BROWSER_SMOKE") != "1", reason="Uses a local headless browser")
def test_arian_everyday_tools_through_desktop(tmp_path, monkeypatch):
    from playwright.sync_api import expect, sync_playwright
    from sweatcaster import desktop_opencode, window_capture
    from sweatcaster.desktop_app import server
    from sweatcaster.desktop_cases import DesktopCases
    from sweatcaster.desktop_companion import DesktopCompanion
    from sweatcaster.desktop_helpers import DesktopHelpers
    from sweatcaster.desktop_performance import PerformanceCheck
    from test_desktop_companion import Model, NOTE, Programs, Widgets
    from test_desktop_performance import Plans

    programs = Programs()
    monkeypatch.setattr(window_capture, "list_windows", programs.list_windows)
    monkeypatch.setattr(desktop_opencode, "executable", lambda: "opencode")
    monkeypatch.setattr(desktop_opencode, "propose", lambda *_, **kw: {"steps": [{"op": "after", "value": "#"}]})
    companion = DesktopCompanion(tmp_path, Model(), windows=programs, controls=Widgets(),
                                 identify=lambda w: "C:/fixtures/" + w.kind + ".exe",
                                 hotkeys=SimpleNamespace(shortcut=True, mark_shortcut=True, close=lambda: None))
    app = SimpleNamespace(cases=DesktopCases(tmp_path, None), helpers=DesktopHelpers(tmp_path, object()),
                          supervisor=SimpleNamespace(status=lambda: {"state": "running"}), companion=companion,
                          performance=PerformanceCheck(
                              tmp_path, lambda: [], sample=lambda: {"cpu": 22.0}, plans=Plans(), count=2, pause=.02))
    assets = {"cases", "helpers", "companion", "performance"}
    browser_path = Path(os.environ["ProgramFiles(x86)"]) / "Microsoft/Edge/Application/msedge.exe"
    with server(app, 0) as listener, sync_playwright() as pw:
        thread = Thread(target=listener.serve_forever)
        thread.start()
        try:
            browser = pw.chromium.launch(executable_path=str(browser_path), timeout=12000)
            page = browser.new_page(viewport={"width": 1180, "height": 850})
            page.set_default_timeout(10000)
            errors = []
            page.on("pageerror", lambda exc: errors.append(str(exc)))
            def isolate(route):
                feature = urlsplit(route.request.url).path.split("/")[3]
                if feature in assets:
                    return route.continue_()
                return route.fulfill(status=503, content_type="application/json", body='{"error":"Testfixture"}')
            page.route("**/api/desktop/**", isolate)
            page.goto(f"http://127.0.0.1:{listener.server_port}/#repair")
            page.locator("#arian-tools > summary").click()

            cases = page.locator("#desktop-cases")
            cases.locator(":scope > summary").click()
            cases.get_by_text("Ny sag", exact=True).click()
            cases.get_by_placeholder("Fx tre tilbud på vinduer").fill("Test af skærmgaranti")
            cases.get_by_role("button", name="Opret sag", exact=True).click()
            expect(cases.get_by_role("heading", name="Test af skærmgaranti")).to_be_visible()
            cases.get_by_text("Noter og beslutninger · 0").click()
            cases.get_by_placeholder("Hvad skal sagen huske?").fill("Ring til leverandøren fredag.")
            cases.get_by_role("button", name="Gem i sagen").click()
            cases.get_by_text("Noter og beslutninger · 1").click()
            expect(cases.get_by_text("Ring til leverandøren fredag.", exact=True)).to_be_visible()

            helpers = page.locator("#desktop-helpers")
            helpers.locator(":scope > summary").click()
            helpers.get_by_label("Hvad skal værktøjet gøre med dine linjer?").fill("Find ordrenumrene efter #")
            for index, value in [(1, "123"), (2, "456")]:
                helpers.get_by_label("Prøvetekst " + str(index)).fill("Ordre #" + value)
                helpers.get_by_label("Ønsket resultat " + str(index)).fill(value)
            helpers.get_by_role("button", name="Lav og afprøv med OpenCode").click()
            helpers.get_by_label("Tekst at arbejde på").fill("Ordre #900")
            helpers.get_by_role("button", name="Kør på min tekst").click()
            expect(helpers.locator("pre")).to_have_text("900")

            perf = page.locator("#desktop-performance")
            perf.locator(":scope > summary").click()
            perf.get_by_label("Hvornår føles din PC langsom?").fill("Når jeg læser noter")
            perf.get_by_role("button", name="Mål mens jeg arbejder").click()
            expect(perf.get_by_role("cell", name="22 %")).to_be_visible()
            perf.get_by_role("button", name="Gentag med nuværende indstillinger").click()
            expect(perf.get_by_role("cell", name="22 %")).to_have_count(2)

            window = page.locator("#desktop-companion")
            window.locator("summary").first.click()
            window.get_by_role("button", name="Vælg vindue", exact=True).click()
            window.get_by_label("Tilgængelige Windows-vinduer").select_option(label=NOTE.title)
            window.get_by_role("button", name="Brug vindue").click()
            window.get_by_label("Hvad vil du gøre i vinduet?").fill("Klik på Læs kun")
            window.get_by_role("button", name="Vis mig trinnene").click()
            window.get_by_role("button", name="Arian tager over").click()
            expect(window.get_by_text("Arian aktiverede »Læs kun«.", exact=True)).to_have_count(1)
            assert companion.controls.rows[2]["value"] == "Markeret"
            assert not errors
            browser.close()
        finally:
            companion.close()
            listener.shutdown()
            thread.join(3)
