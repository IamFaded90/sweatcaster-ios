import json
from pathlib import Path
import tempfile
from types import SimpleNamespace
import unittest
from uuid import uuid4

from fastapi import FastAPI, HTTPException
from fastapi.responses import JSONResponse
from fastapi.testclient import TestClient

from sweatcaster.dto import ApiError
from sweatcaster.song_routes import register_song_studio


class SongRoutesTest(unittest.TestCase):
    def test_analysis_requires_pairing_and_reads_completed_audio(self):
        import wave
        with tempfile.TemporaryDirectory() as root:
            app = FastAPI()
            def authorize(request, settings):
                if request.headers.get("authorization") != "Bearer test":
                    raise HTTPException(401)
            service = register_song_studio(app, SimpleNamespace(output_root=Path(root)), authorize)
            key = str(uuid4())
            folder = service.folder(key)
            folder.mkdir()
            service.save({"id": key, "state": "completed"})
            with wave.open(str(folder / "song.wav"), "wb") as stream:
                stream.setnchannels(1); stream.setsampwidth(2); stream.setframerate(22050)
                stream.writeframes(b"\0\0" * 22050 * 12)
            client = TestClient(app)
            path = "/api/modules/v1/song-studio/jobs/" + key + "/analysis"
            self.assertEqual(client.get(path).status_code, 401)
            result = client.get(path, headers={"Authorization": "Bearer test"})
            self.assertEqual(result.status_code, 200)
            self.assertEqual(result.json()["seconds"], 12)
            self.assertIsNone(result.json()["tempo"])
            self.assertEqual(result.json()["rmsDBFS"], -120)

    def test_pairing_request_identity_and_delete_are_enforced(self):
        with tempfile.TemporaryDirectory() as root:
            app = FastAPI()
            @app.exception_handler(ApiError)
            async def report(request, error):
                return JSONResponse({"error": error.code}, status_code=error.status_code)
            def authorize(request, settings):
                if request.headers.get("authorization") != "Bearer local-test":
                    raise HTTPException(401)
            service = register_song_studio(app, SimpleNamespace(output_root=Path(root)), authorize)
            service.engine.available = lambda: False
            client = TestClient(app)
            prefix = "/api/modules/v1/song-studio"
            headers = {"Authorization": "Bearer local-test"}
            path = prefix + "/jobs/" + str(uuid4())
            body = {"title": "Test", "prompt": "Instrumental jazz", "seconds": 20, "instrumental": True}
            self.assertEqual(client.put(path, json=body).status_code, 401)
            first = client.put(path, json=body, headers=headers)
            self.assertEqual(first.status_code, 200)
            self.assertEqual(first.headers["Cache-Control"], "no-store")
            self.assertEqual(client.get(path).status_code, 401)
            self.assertEqual(client.get(path, headers=headers).json(), first.json())
            missing = client.get(prefix + "/jobs/" + str(uuid4()), headers=headers)
            self.assertEqual((missing.status_code, missing.json()["error"]), (404, "SONG_JOB_MISSING"))
            self.assertEqual(client.put(path, json=body, headers=headers).json(), first.json())
            self.assertEqual(client.put(path, json={**body, "prompt": "changed"}, headers=headers).status_code, 422)
            self.assertEqual(client.get(path + "/audio", headers=headers).status_code, 422)
            self.assertEqual(client.get(prefix + "/jobs/not-a-uuid", headers=headers).status_code, 422)
            self.assertEqual(client.put(path + "/remove", json={}, headers=headers).json(),
                             {"removed": True, "engineMayContinue": False})
            self.assertEqual(client.put(path, json=body, headers=headers).status_code, 422)
            self.assertEqual(client.get(prefix, headers=headers).json()["jobs"], [])
            self.assertEqual(client.put(prefix + "/jobs/" + str(uuid4()), content=b"not json", headers=headers).status_code, 422)

class SongProfileControlsTests(unittest.TestCase):
    def test_native_options_and_prompt_only_flash_controls(self):
        from unittest.mock import patch, MagicMock
        from sweatcaster import song_routes as routes
        import os
        payload = dict(seconds="61", language="da", bpm="118", timeSignature="6/8",
                       musicalKey="G-dur", vocalStylePrompt="soft")
        with tempfile.TemporaryDirectory() as folder, patch.dict(os.environ, {
            "FADEDAI_WANGP": folder, "FADEDAI_WANGP_PYTHON": "python",
            "FADEDAI_AUDIOCPP": folder
        }), patch.object(routes.subprocess, "Popen") as start:
            proc = MagicMock()
            proc.wait.return_value = 0
            start.return_value.__enter__.return_value = proc
            step = "ace_step_v1_5_turbo_lm_1_7b"
            routes._render(step, "test", "test", Path(folder), options=routes._song_settings(payload, step))
            spec = json.loads((Path(folder) / "input.json").read_text())
            self.assertEqual(spec["duration_seconds"], 61)
            self.assertEqual(spec["custom_settings"], {"bpm": 118, "keyscale": "G major",
                                                        "timesignature": 6, "language": "da"})
            routes._render(routes._flash, "test", "test", Path(folder),
                           options=routes._song_settings(payload, routes._flash))
            command = start.call_args.args[0]
            self.assertIn("duration_sec=61", command)
            self.assertIn("Danish vocals", command[command.index("--text") + 1])
            self.assertIn("118 BPM", command[command.index("--text") + 1])
            self.assertIn("mem_saver=true", command)
            routes._render(step, "test", "", Path(folder),
                           options=routes._song_settings(dict(instrumental="true", seconds="70"), step))
            self.assertEqual(json.loads((Path(folder) / "input.json").read_text())["prompt"], "[Instrumental]")

    def test_reject_unsupported_options(self):
        from sweatcaster import song_routes as routes
        for bad in [dict(seconds=9), dict(seconds=True), dict(seconds="181"), dict(language="xx"),
                    dict(timeSignature="7/4"), dict(musicalKey="x"), dict(bpm=241),
                    dict(bpm=39), dict(voice="unhandled"), dict(instrumental=1)]:
            with self.subTest(bad=bad), self.assertRaises(ApiError):
                routes._song_settings(bad, routes._flash)

    def test_wrong_duration_does_not_report_success(self):
        import wave
        from unittest.mock import patch
        from sweatcaster import song_routes as routes
        def fake(name, prompt, lyrics, out, frames, **kwargs):
            with wave.open(str(out / "test.wav"), "wb") as stream:
                stream.setnchannels(1)
                stream.setsampwidth(2)
                stream.setframerate(8000)
                stream.writeframes(bytes(10 * 8000 * 2))
        with patch.object(routes, "available_profiles", return_value=[routes._flash]), patch.object(routes, "_render", fake):
            body = dict(model=routes._flash, prompt="test", instrumental=True, seconds=10)
            self.assertEqual(routes.render_profile(str(uuid4()), body)["seconds"], 10)
            with self.assertRaises(ApiError) as error:
                routes.render_profile(str(uuid4()), dict(body, seconds=20))
            self.assertEqual(error.exception.code, "WRONG_LENGTH")

    def test_cancel_only_active_job(self):
        import threading
        from concurrent.futures import ThreadPoolExecutor
        from unittest.mock import patch
        from sweatcaster import song_routes as routes
        ready = threading.Event()
        key = str(uuid4())
        def fake(name, prompt, lyrics, out, frames, *, stop, options):
            ready.set()
            stop.wait(3)
        with patch.object(routes, "available_profiles", return_value=[routes._flash]), patch.object(routes, "_render", fake), ThreadPoolExecutor(max_workers=1) as pool:
            body = dict(model=routes._flash, prompt="test", instrumental=True, seconds=10)
            result = pool.submit(routes.render_profile, key, body)
            self.assertTrue(ready.wait(2))
            with self.assertRaises(ApiError):
                routes.cancel_profile(str(uuid4()))
            self.assertEqual(routes.cancel_profile(key), {"cancelled": True})
            with self.assertRaises(ApiError) as error:
                result.result(2)
            self.assertEqual(error.exception.code, "CANCELLED")
            with self.assertRaises(ApiError):
                routes.cancel_profile(key)
