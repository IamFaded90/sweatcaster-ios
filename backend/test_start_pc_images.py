from contextlib import contextmanager
from types import SimpleNamespace

import pytest

import start_pc_images as startup
from install_fadedai_pc import stage_image_launcher


def fail(*_args, **_kwargs):
    raise AssertionError("Unexpected attempt to start a new process")


@contextmanager
def acquire(_seconds):
    yield True


def test_health_check_can_run_safely_after_a_failed_start(monkeypatch, tmp_path):
    monkeypatch.setattr(startup, "engine_ready", lambda: False)
    monkeypatch.setattr(startup, "startup_lock", fail)
    monkeypatch.setattr(startup, "spawn_engine", fail)
    assert startup.main(tmp_path, check=True) == 1
    assert list(tmp_path.iterdir()) == []


def test_health_probe_never_follows_a_redirect_from_the_listener(monkeypatch):
    calls = []

    @contextmanager
    def redirect():
        yield SimpleNamespace(status=302, read=fail)

    def connect(host, port, **_):
        assert (host, port) == ("127.0.0.1", 8188)
        return SimpleNamespace(request=lambda *args: calls.append(args), getresponse=redirect, close=lambda: None)

    monkeypatch.setattr(startup, "HTTPConnection", connect)
    with pytest.raises(ValueError):
        startup.get_json("/system_stats")
    assert calls == [("GET", "/system_stats")]


def test_unrecognized_listener_is_left_running(monkeypatch, tmp_path, capsys):
    monkeypatch.setattr(startup, "engine_ready", lambda: False)
    monkeypatch.setattr(startup, "startup_lock", acquire)
    monkeypatch.setattr(startup, "wait_for_port", lambda *_: "unavailable")
    monkeypatch.setattr(startup, "spawn_engine", fail)
    assert startup.main(tmp_path) == 1
    assert "bliver urørt" in capsys.readouterr().out


def test_second_click_never_duplicates_the_previous_owned_process(monkeypatch, tmp_path):
    monkeypatch.setattr(startup, "engine_ready", lambda: False)
    monkeypatch.setattr(startup, "startup_lock", acquire)
    monkeypatch.setattr(startup, "starting_pid", lambda _: 123)
    monkeypatch.setattr(startup, "wait_ready", lambda *_: False)
    monkeypatch.setattr(startup, "spawn_engine", fail)
    assert startup.main(tmp_path) == 3


def test_owned_process_retries_only_after_first_child_exits(monkeypatch, tmp_path):
    failed = SimpleNamespace(pid=123, poll=lambda: 1)
    running = SimpleNamespace(pid=456, poll=lambda: None)
    launches = iter([failed, running])
    receipts = []
    monkeypatch.setattr(startup, "engine_ready", lambda: False)
    monkeypatch.setattr(startup, "startup_lock", acquire)
    monkeypatch.setattr(startup, "wait_for_port", lambda *_: "available")
    monkeypatch.setattr(startup, "spawn_engine", lambda _: next(launches))
    monkeypatch.setattr(startup, "record_start", lambda _, child: receipts.append(child.pid))
    monkeypatch.setattr(startup, "wait_ready", lambda _, process_active: process_active())
    monkeypatch.setattr(startup, "report_ready", lambda: 0)
    assert startup.main(tmp_path) == 0
    assert receipts == [123, 456]


def test_shutdown_transition_requires_exclusive_port_availability(monkeypatch):
    transitions = iter((TimeoutError(), PermissionError(startup.errno.EACCES, "socket closing"), None))
    binds = []

    def bind(address):
        binds.append(address)
        failure = next(transitions)
        if failure is not None:
            raise failure

    @contextmanager
    def socket(*_):
        yield SimpleNamespace(bind=bind, setsockopt=lambda *_: None)

    monkeypatch.setattr(startup.socket, "socket", socket)
    monkeypatch.setattr(startup, "engine_ready", lambda: False)
    monkeypatch.setattr(startup.time, "sleep", lambda _: None)
    assert startup.wait_for_port(3) == "available"
    assert binds == [("127.0.0.1", 8188)] * 3


def test_port_change_can_reveal_healthy_existing_engine(monkeypatch):
    messages = iter((False, True))
    monkeypatch.setattr(startup, "port_available", lambda: False)
    monkeypatch.setattr(startup, "engine_ready", lambda: next(messages))
    monkeypatch.setattr(startup.time, "sleep", lambda _: None)
    assert startup.wait_for_port(3) == "ready"


def test_receipt_requires_same_process_creation_time(monkeypatch, tmp_path):
    child = SimpleNamespace(pid=123)
    monkeypatch.setattr(startup, "process_stamp", lambda _: 123_456)
    startup.record_start(tmp_path, child)
    assert startup.starting_pid(tmp_path) == 123
    monkeypatch.setattr(startup, "process_stamp", lambda _: 123_457)
    assert startup.starting_pid(tmp_path) is None


def test_video_model_status_requires_real_nodes_and_installed_weights(monkeypatch):
    models = {
        "CheckpointLoaderSimple": {"ckpt_name": [["ltxv-2b-0.9.8-distilled-fp8.safetensors"]]},
        "CLIPLoader": {"clip_name": ["COMBO", {"options": ["t5xxl_fp8_e4m3fn_scaled.safetensors"]}]},
    }
    missing = {"Wan22ImageToVideoLatent"}

    def schema(path):
        name = path.split("/")[-1]
        return {} if name in missing else {name: {"input": {"required": models.get(name, {})}}}

    monkeypatch.setattr(startup, "get_json", schema)
    assert startup.video_modes() == (True, False)
    missing.add("SaveVideo")
    assert startup.video_modes() == (False, False)


def test_installer_preserves_batch_and_stages_only_its_existing_hook(tmp_path):
    scripts = tmp_path / "scripts"
    scripts.mkdir()
    launcher = scripts / "start_pc_images.py"
    launcher.write_bytes(b"old launcher")
    batch = tmp_path / "Start-FadedAI.bat"
    batch.write_bytes(b'rem "%~dp0scripts\\start_pc_images.py"\r\n')
    assert not stage_image_launcher(tmp_path)
    batch_contents = b'"%PY%" "%~dp0scripts\\start_pc_images.py" "F:\\FadedAI\\ComfyUI"\r\n'
    batch.write_bytes(batch_contents)
    plan = stage_image_launcher(tmp_path)
    assert list(plan) == [launcher, launcher.with_name("start_animatediff.ps1")]
    assert b"8190" in plan[launcher.with_name("start_animatediff.ps1")][1]
    assert plan[launcher][0] == b"old launcher" and b"--check" in plan[launcher][1]
    assert launcher.read_bytes() == b"old launcher"
    assert batch.read_bytes() == batch_contents


def test_animation_check_does_not_launch(tmp_path, monkeypatch):
    (tmp_path / "FadedBot-media").mkdir()
    monkeypatch.setattr(startup.subprocess, "Popen", fail)
    startup.start_animation(tmp_path / "ComfyUI", check=True)
    startup.start_animation(tmp_path / "other" / "ComfyUI")
