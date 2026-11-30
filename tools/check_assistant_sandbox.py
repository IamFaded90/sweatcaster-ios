"""Runs the shipped JS worker/CSP in an isolated headless browser, no user session."""
import json
import pathlib
import re
from playwright.sync_api import sync_playwright

source = pathlib.Path("App/LocalCode.swift").read_text(encoding="utf-8")
worker = re.search(r'static let worker = #"""\s*\n(.*?)\n\s*"""#', source, re.S).group(1)
page = re.search(r'return #"""\s*\n(.*?)\n\s*"""#', source, re.S).group(1)
page = page.replace("__WORKER_JSON__", json.dumps(worker))
with sync_playwright() as p:
    print("Launching isolated browser", flush=True)
    browser = p.chromium.launch(channel="msedge", headless=True)
    tab = browser.new_page()
    tab.set_content(page)
    print("Loaded sandbox", flush=True)
    def run(code, text=""):
        print("Checking " + code[:35], flush=True)
        return json.loads(tab.evaluate("""([code,input]) => Promise.race([
            runCode(code,input), new Promise((_,reject)=>setTimeout(()=>reject(Error('harness timeout')),7000))
        ])""", [code, text]))
    result = run("return JSON.parse(input).reduce((a,b)=>a+b,0);", "[2,3,5]")
    assert result == {"ok": True, "text": "10"}, result
    result = run("return typeof document + ':' + typeof require;")
    assert result["text"] == "undefined:undefined", result
    requests = []
    tab.on("request", lambda r: requests.append(r.url))
    assert not run("return await fetch('https://example.invalid/leak')")["ok"]
    assert not any("example.invalid" in r for r in requests)
    assert run("while(true){}")["error"] == "timeout"
    assert run("return 'x'.repeat(80001)")["ok"] is False
    assert run("return 'works after timeout'")["text"] == "works after timeout"
    result = tab.evaluate("""async () => {
      const pending=runCode('while(true){}',''); setTimeout(cancelRun,30); return JSON.parse(await pending);
    }""")
    assert result["error"] == "cancelled", result
    browser.close()
print("PASS: actual worker calculation, isolation, blocked network, timeout, size limit, recovery, cancellation")
