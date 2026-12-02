import importlib.util
from pathlib import Path

import pytest
import requests


spec = importlib.util.spec_from_file_location("image_test_engine", Path(__file__).parent / "sweatcaster/comfy.py")
comfy = importlib.util.module_from_spec(spec)
spec.loader.exec_module(comfy)
PNG = b"\x89PNG\r\n\x1a\n" + b"test-image"


class Response:
    def __init__(self, value=None, content=b"", content_type="application/json"):
        self.value, self.content = value, content
        self.headers = {"Content-Type": content_type}

    def raise_for_status(self):
        pass

    def json(self):
        return self.value


class Session:
    def __init__(self, history, *, queue=None, files=None):
        self.history = iter(history)
        self.queue = queue if queue is not None else {"queue_running": [], "queue_pending": []}
        self.files = iter(files) if files is not None else None
        self.posts = []

    def get(self, url, **kwargs):
        if "/object_info/" in url:
            return Response({"CheckpointLoaderSimple": {"input": {"required": {"ckpt_name": [[comfy.CHECKPOINT]]}}}})
        if "/history/" in url:
            item = next(self.history)
            if isinstance(item, Exception):
                raise item
            return Response({"job": item})
        if url.endswith("/view"):
            if self.files is not None:
                item = next(self.files)
                if isinstance(item, Exception):
                    raise item
                return item
            return Response(content=PNG, content_type="image/png")
        assert url.endswith("/queue")
        return Response(self.queue)

    def post(self, url, **kwargs):
        self.posts.append((url, kwargs.get("json")))
        return Response({"prompt_id": "job"})


def finished():
    return {"status": {"status_str": "success"}, "outputs": {"7": {"images": [{"filename": "FadedAI_00001_.png"}]}}}


def test_slow_initialization_polls_same_job_then_returns_image(monkeypatch):
    monkeypatch.setattr(comfy.time, "sleep", lambda _: None)
    session = Session([requests.ReadTimeout(), {}, finished()])
    assert comfy.generate_png("A red apple", session) == PNG
    assert sum(url.endswith("/prompt") for url, _ in session.posts) == 1
    assert session.posts[-1][0].endswith("/free")


def test_another_queued_job_keeps_its_models_loaded():
    session = Session([finished()], queue={"queue_running": [], "queue_pending": [["other-job"]]})
    assert comfy.generate_png("A blue vase", session) == PNG
    assert not any(url.endswith("/free") for url, _ in session.posts)


def test_result_download_timeout_retries_the_same_completed_job(monkeypatch):
    monkeypatch.setattr(comfy.time, "sleep", lambda _: None)
    session = Session([finished(), finished()], files=[
        requests.ReadTimeout(),
        Response(content=PNG, content_type="Image/PNG; charset=binary"),
    ])
    assert comfy.generate_png("A blue vase", session) == PNG
    assert sum(url.endswith("/prompt") for url, _ in session.posts) == 1


def test_completed_job_without_output_reports_the_problem_immediately():
    session = Session([{"status": {"status_str": "success"}, "outputs": {}}])
    with pytest.raises(ConnectionError, match="uden at levere et billede"):
        comfy.generate_png("A blue vase", session)


def test_timeout_does_not_cancel_or_unload_running_job(monkeypatch):
    ticks = iter([0, 0, 2])
    monkeypatch.setattr(comfy.time, "monotonic", lambda: next(ticks))
    monkeypatch.setattr(comfy.time, "sleep", lambda _: None)
    session = Session([requests.ReadTimeout()], queue={"queue_running": [["job"]], "queue_pending": []})
    with pytest.raises(ConnectionError, match="lang tid"):
        comfy.generate_png("An apple", session, timeout=1)
    assert len(session.posts) == 1


@pytest.mark.parametrize("kind,message", [
    ("torch.OutOfMemoryError", "private prompt"),
    ("torch.AcceleratorError", "CUDA error: out of memory\nprivate path"),
])
def test_oom_explains_memory_without_exposing_diagnostics(kind, message):
    failed = {"status": {"status_str": "error", "messages": [["execution_error", {
        "exception_type": kind, "exception_message": message,
    }]]}}
    with pytest.raises(ConnectionError, match="GPU-hukommelse") as error:
        comfy.generate_png("An apple", Session([failed]))
    assert "private" not in str(error.value)


def test_unknown_failure_is_not_mislabeled_as_memory():
    message = comfy.generation_failure({"status": {"messages": [["execution_error", {"exception_type": "ValueError"}]]}})
    assert "GPU-hukommelse" not in message
    assert "Fejlfinding" in message


def test_pc_updater_includes_image_fix_and_remix_dependencies():
    from install_module_tabs import collect_modules
    source = Path(__file__).parent / "sweatcaster/module_tabs.py"
    modules = collect_modules(source)
    for name in ("comfy.py", "song_remix.py", "song_stem_worker.py"):
        assert modules[name] == (source.parent / name).read_text(encoding="utf-8")
