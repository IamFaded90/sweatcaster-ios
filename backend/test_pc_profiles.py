import json
import subprocess
from pathlib import Path
from uuid import uuid4
from types import SimpleNamespace
from unittest.mock import MagicMock
import shutil

import pytest
from fastapi import FastAPI, HTTPException
from fastapi.testclient import TestClient
from sweatcaster import song_routes as routes


@pytest.fixture
def configured(tmp_path, monkeypatch):
    for file in ("audiocpp_cli.exe", "ace-q4.gguf", "wgp.py", "python.exe"):
        (tmp_path / file).touch()
    monkeypatch.setenv("FADEDAI_WANGP", str(tmp_path))
    monkeypatch.setenv("FADEDAI_WANGP_PYTHON", str(tmp_path / "python.exe"))
    monkeypatch.setenv("FADEDAI_AUDIOCPP", str(tmp_path))
    monkeypatch.setenv("FADEDAI_PC_PROFILES", ",".join([*routes._profiles, routes._flash]))


@pytest.mark.parametrize("model", [*routes._profiles, routes._flash])
def test_profiles(configured, monkeypatch, model):
    paths = []
    def run(cmd, **opts):
        if model == routes._flash:
            assert "mem_saver=true" in cmd and "ace-q4.gguf" in cmd
            file = Path(cmd[-1])
        else:
            spec = json.loads(Path(cmd[3]).read_text())
            assert spec["model_type"] == model
            file = Path(cmd[-1]) / ("sample.wav" if model.startswith("ace") else "sample.mp4" if model.startswith(("t2v", "ti2v")) else "sample.png")
        paths.append(file)
        file.write_bytes(bytes(60))
        proc = MagicMock()
        proc.__enter__.return_value = proc
        proc.wait.return_value = 0
        return proc
    monkeypatch.setattr(routes.subprocess, "Popen", run)
    monkeypatch.setattr(routes, "_playable_video", lambda path, frames: path)
    key = str(uuid4())
    body = dict(model=model, prompt="test", lyrics="test" if model.startswith("ace") else "")
    assert routes.render_profile(key, body)["data"]
    assert not paths[0].exists()
    with pytest.raises(routes.ApiError):
        routes.render_profile(key, body)
    assert len(paths) == 1


def test_pairing(configured, tmp_path):
    def authorize(request, settings):
        if not request.headers.get("authorization"):
            raise HTTPException(401)
    app = FastAPI()
    routes.register_song_studio(app, SimpleNamespace(output_root=tmp_path), authorize)
    client = TestClient(app)
    path = "/api/modules/v1/song-studio/pc-models"
    assert client.get(path).status_code == 401
    assert client.put(path + "/" + str(uuid4()), json={}).status_code == 401
    assert len(client.get(path, headers={"Authorization": "test"}).json()["models"]) == 8


def test_timeout_and_unknown(configured, monkeypatch):
    def timeout(*args, **kwargs):
        raise subprocess.TimeoutExpired("test", 300)
    monkeypatch.setattr(routes, "_render", timeout)
    for model, expected in [("unknown", 422), ("flux3_klein", 504)]:
        with pytest.raises(routes.ApiError) as err:
            routes.render_profile(str(uuid4()), dict(model=model, prompt="test"))
        assert err.value.status_code == expected


@pytest.mark.parametrize("model, frames", [("flux3_klein", "17"), ("t2v_1.3B", "4097"), ("ti2v_2_2", 33)])
def test_invalid_duration(configured, model, frames):
    with pytest.raises(routes.ApiError) as err:
        routes.render_profile(str(uuid4()), dict(model=model, prompt="test", frames=frames))
    assert err.value.status_code == 422


@pytest.mark.skipif(not shutil.which("ffmpeg"), reason="ffmpeg required")
@pytest.mark.parametrize("frames", [17, 33])
def test_video_stream_and_incomplete_file(tmp_path, frames):
    sample = tmp_path / "test.mp4"
    subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=320x240",
                    "-frames:v", str(frames), "-c:v", "libx264", str(sample)], check=True)
    original = sample.read_bytes()
    assert original.index(b"mdat") < original.index(b"moov")
    data = routes._playable_video(sample, frames).read_bytes()
    assert data.index(b"moov") < data.index(b"mdat")
    with pytest.raises(routes.ApiError):
        routes._playable_video(sample, frames + 1)
    sample.write_bytes(original[:len(original)//2])
    with pytest.raises(subprocess.CalledProcessError):
        routes._playable_video(sample, frames)
