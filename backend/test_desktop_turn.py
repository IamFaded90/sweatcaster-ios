import os
from pathlib import Path
import sys
from threading import Thread
from types import SimpleNamespace

import pytest

from sweatcaster import desktop_turn


def test_turn_validation_and_available_offline_fallback(tmp_path, monkeypatch):
    monkeypatch.setattr(desktop_turn, "model_file", lambda: tmp_path / "missing.onnx")
    for invalid in [b"", b"x", bytes(2 * desktop_turn.MAX_SAMPLES + 2)]:
        with pytest.raises(ValueError):
            desktop_turn.predict(invalid)
    assert desktop_turn.predict(bytes(20)) == {"available": False}


def test_acoustic_model_receives_whisper_features(tmp_path, monkeypatch):
    np = pytest.importorskip("numpy")
    target = tmp_path / "model.onnx"
    target.touch()
    monkeypatch.setattr(desktop_turn, "model_file", lambda: target)

    class Model:
        def run(self, names, feed):
            features = feed["input_features"]
            assert features.shape == (1, 80, 800)
            assert features.dtype == np.float32
            assert np.isfinite(features).all()
            return [np.array([[0.7]])]

    monkeypatch.setattr(desktop_turn, "_session", lambda *_: Model())
    assert desktop_turn._infer(target, bytes(32000))


def test_install_selects_only_a_runtime_that_opens_the_real_model(tmp_path, monkeypatch):
    legacy, working = tmp_path / "old.exe", tmp_path / "new.exe"
    for path in [legacy, working]:
        path.touch()
    monkeypatch.setattr(desktop_turn, "_candidates", lambda directory: {"desktop": legacy, "paired": working})
    probes = []
    def run(args, **kw):
        assert "--probe" in args
        probes.append(Path(args[0]))
        return SimpleNamespace(returncode=0 if probes[-1] == working else 1)
    monkeypatch.setattr(desktop_turn.subprocess, "run", run)
    desktop_turn.configure(tmp_path / desktop_turn.MODEL)
    assert probes == [legacy, working]
    assert (tmp_path / "turn-runtime.txt").read_text() == "paired"


def test_worker_uses_an_isolated_process_and_can_handle_more_than_one_turn(tmp_path, monkeypatch):
    path = tmp_path / desktop_turn.MODEL
    (tmp_path / "turn-runtime.txt").write_text("paired")
    program = tmp_path / "model_fixture.py"
    program.write_text("import sys,struct\nr=sys.stdin.buffer\nwhile h:=r.read(4):\n"
                       " data=r.read(struct.unpack('<I',h)[0]);sys.stdout.buffer.write(b'1' if any(data) else b'0');"
                       "sys.stdout.buffer.flush()\n")
    monkeypatch.setattr(desktop_turn, "_candidates", lambda directory: {"paired": Path(sys.executable)})
    monkeypatch.setattr(desktop_turn, "_command", lambda python, mode, model: [str(python), "-I", "-B", str(program)])
    worker = desktop_turn._Worker(path)
    try:
        assert not worker.predict(bytes(32000))
        assert worker.predict(bytes([1]) * 256000)
    finally:
        worker.close()


@pytest.mark.skipif(os.environ.get("FADEDAI_LOCAL_BROWSER_SMOKE") != "1", reason="Uses a local headless browser")
def test_desktop_turn_worklet_with_actual_browser_and_loopback_route(monkeypatch, tmp_path):
    from playwright.sync_api import sync_playwright
    from sweatcaster.desktop_app import server
    target = tmp_path / "model"
    monkeypatch.setattr(desktop_turn, "model_file", lambda: target)
    browser_path = Path(os.environ["ProgramFiles(x86)"]) / "Microsoft/Edge/Application/msedge.exe"
    with server(object(), 0) as listener, sync_playwright() as pw:
        thread = Thread(target=listener.serve_forever)
        thread.start()
        try:
            browser = pw.chromium.launch(executable_path=str(browser_path), timeout=12000,
                                         args=["--autoplay-policy=no-user-gesture-required"])
            page = browser.new_page()
            page.set_default_timeout(10000)
            page.route("**/api/desktop/**", lambda route: route.continue_() if route.request.url.endswith("/voice/turn")
                       else route.fulfill(status=503, content_type="application/json", body='{"error":"Test"}'))
            page.goto(f"http://127.0.0.1:{listener.server_port}/")
            result = page.evaluate("""async () => {
              const context = new AudioContext({sampleRate:16000});
              const audio = context.createMediaStreamDestination();
              const source = context.createOscillator();
              source.connect(audio); source.start();
              let resolveFrame;
              const frame = new Promise(resolve => resolveFrame = resolve);
              try {
                await FadedCallTurn.connect(context, audio.stream, {feed: pcm => {
                  if (pcm instanceof Int16Array && pcm.some(v => v > 0)) resolveFrame(pcm);
                }});
                const pcm = await Promise.race([frame, new Promise((_, no) => setTimeout(() => no(Error('Lyd manglede')), 4000))]);
                return await request('/api/desktop/voice/turn', {body: new Blob([pcm])});
              } finally {source.stop(); await context.close();}
            }""")
            assert result == {"available": False}
            browser.close()
        finally:
            listener.shutdown()
            thread.join(3)
