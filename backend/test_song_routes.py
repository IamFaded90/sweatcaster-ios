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
