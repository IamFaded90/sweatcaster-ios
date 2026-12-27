import base64
import json
from contextlib import contextmanager
from io import BytesIO
from struct import pack
from types import SimpleNamespace
from uuid import uuid4

from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse
from fastapi.testclient import TestClient
from PIL import Image
from requests import ConnectionError
import pytest

from sweatcaster import studio_video
from sweatcaster.dto import ApiError
from sweatcaster.lumi_companion import VIDEO_MODEL
from sweatcaster.studio_video_workflows import (
    MODES, WAN_FALLBACKS, lumi_reference_workflow, lumi_text_workflow, workflow,
)


class Response:
    def __init__(self, body, status=200):
        self.body = json.dumps(body).encode() if not isinstance(body, bytes) else body
        self.status_code = status

    def iter_content(self, size):
        yield self.body

    def __enter__(self):
        return self

    def __exit__(self, *_args):
        pass


def test_motion_check_ignores_a_still_segment_if_the_clip_resumes():
    log = b"lavfi.freezedetect.freeze_start: 0.5\nlavfi.freezedetect.freeze_end: 1.5\n"
    assert studio_video._trailing_freeze(log, 4) is None
    assert studio_video._trailing_freeze(log + b"lavfi.freezedetect.freeze_start: 2.7\n", 4) == pytest.approx(1.3)
    assert studio_video._trailing_freeze(log + b"lavfi.freezedetect.freeze_start: 3.8\n", 4) is None


def video_bytes(*, handler=b"vide", extended_duration=False):
    def box(kind, data):
        return pack(">I4s", len(data) + 8, kind) + data

    if extended_duration:
        media_header = b"\x01" + bytes(19) + pack(">IQ", 24, 97)
    else:
        media_header = bytes(12) + pack(">II", 24, 97)
    media = box(b"mdhd", media_header) + box(b"hdlr", bytes(8) + handler)
    return box(b"ftyp", b"mp42\x00\x00\x00\x00") + box(b"mdat", b"encoded sample") + (
        box(b"moov", box(b"trak", box(b"mdia", media)))
    )


class ComfyFixture:
    def __init__(self):
        self.submitted = {}
        self.submission_payloads = []
        self.completed = {}
        self.requests = []
        self.decline = False
        self.animation_server = False
        self.video = video_bytes()
        self.pending = []
        self.running = []
        self.queue_available = True
        self.quality_export = False
        self.timeout_after_acceptance = False
        self.models = {("CheckpointLoaderSimple", "ckpt_name"): ["ltx-video-2b-v0.9.5.safetensors"],
                       ("CLIPLoader", "clip_name"): ["t5xxl_fp16.safetensors"]}

    @contextmanager
    def connect(self):
        yield self

    def request(self, method, url, **kwargs):
        animation = url.startswith(studio_video.ANIMATION_COMFY + "/")
        if animation and not self.animation_server:
            raise ConnectionError()
        path = url.removeprefix(studio_video.ANIMATION_COMFY if animation else studio_video.COMFY)
        self.requests.append((method, path))
        if path.startswith("/object_info/"):
            node = path.split("/")[-1]
            if node == "ADE_AnimateDiffLoaderGen1" and not animation:
                return Response({})
            fields = {field: [models] for (kind, field), models in self.models.items() if kind == node}
            if animation and node == "CheckpointLoaderSimple":
                fields["ckpt_name"] = [["v1-5-pruned-emaonly.safetensors"]]
            if animation and node == "ADE_AnimateDiffLoaderGen1":
                fields["model_name"] = ["COMBO", {"options": ["mm_sd_v15_v2.fp16.safetensors"]}]
            if node == "SaveVideo":
                fields["format"] = dynamic_format_schema() if self.quality_export else ["COMFY_DYNAMICCOMBO_V3"]
            return Response({node: {"input": {"required": fields}}})
        if method == "POST" and path == "/prompt":
            if self.decline:
                return Response({"error": "invalid"}, status=400)
            self.submission_payloads.append(kwargs["json"])
            job = kwargs["json"]["prompt_id"] if not self.timeout_after_acceptance else str(uuid4())
            graph = kwargs["json"]["prompt"]
            self.submitted[job] = graph
            self.pending.append([0, job, graph, {}, ["save"]])
            if self.timeout_after_acceptance:
                raise ConnectionError("Fixture lost submit response")
            return Response({"prompt_id": job})
        if path == "/upload/image":
            return Response({"name": kwargs["files"]["image"][0], "type": "temp", "subfolder": studio_video.FOLDER})
        if path.startswith("/history/"):
            job = path.split("/")[-1]
            if animation:
                assert self.animation_server
            return Response({job: self.completed[job]} if job in self.completed else {})
        if path == "/queue":
            if self.queue_available:
                return Response({"queue_running": self.running, "queue_pending": self.pending})
            return Response({}, status=503)
        raise AssertionError(path)

    def get(self, url, **kwargs):
        base = studio_video.ANIMATION_COMFY if self.animation_server else studio_video.COMFY
        assert url == base + "/view"
        assert kwargs["params"]["type"] == "output"
        assert kwargs["params"]["subfolder"] == studio_video.FOLDER
        return Response(self.video)


def dynamic_format_schema():
    encoding = ["COMFY_DYNAMICCOMBO_V3", {"options": [
        {"key": "re-encode", "inputs": {"required": {"crf": ["FLOAT"]}}},
    ]}]
    codec = ["COMFY_DYNAMICCOMBO_V3", {"options": [
        {"key": "h264", "inputs": {"optional": {"encoding": encoding}}},
    ]}]
    return ["COMFY_DYNAMICCOMBO_V3", {"options": [
        {"key": "mp4", "inputs": {"required": {"codec": codec}}},
    ]}]


def app_client(tmp_path, monkeypatch, fixture):
    monkeypatch.setattr(studio_video, "_comfy", fixture.connect)
    monkeypatch.setattr(studio_video, "_read_live_progress", lambda *_: None)
    app = FastAPI()

    @app.exception_handler(ApiError)
    def errors(_request: Request, error: ApiError):
        return JSONResponse({"message": str(error)}, status_code=error.status_code)

    def authorize(request, _settings):
        if request.headers.get("Authorization") != "Bearer fixture":
            raise ApiError(401, "UNAUTHORIZED", "Par først.")

    studio_video.register_studio_video(app, SimpleNamespace(output_root=tmp_path), authorize)
    return TestClient(app)


def test_studio_gate_idempotency_and_video_access(tmp_path, monkeypatch):
    fixture = ComfyFixture()
    client = app_client(tmp_path, monkeypatch, fixture)
    path = "/api/modules/v1/studio-video"
    assert client.get(path).status_code == 401
    assert fixture.requests == []
    client.headers["Authorization"] = "Bearer fixture"
    catalogue = client.get(path).json()
    modes = {mode["id"]: mode for mode in catalogue["modes"]}
    assert modes["ltx-text"]["ready"]
    assert "ADE_AnimateDiffLoaderGen1" in modes["animatediff"]["missing"]
    assert not modes["wan-text"]["ready"]
    job = str(uuid4())
    input = {"id": job, "mode": "ltx-text", "prompt": "Stille hav.", "photos": []}
    assert client.put(path, json=input).json()["state"] == "working"
    assert client.put(path, json=input).json()["id"] == job
    assert fixture.requests.count(("POST", "/prompt")) == 1
    assert client.put(path, json=input | {"prompt": "En anden film"}).status_code == 409
    assert client.put(path, json=input | {"id": str(uuid4())}).status_code == 409
    fixture.completed[job] = {"status": {"status_str": "success"}, "outputs": {
        "save": {"images": [{"type": "output", "filename": "../andet.mp4", "subfolder": ""}]}}}
    assert client.get(f"{path}/{job}/file").status_code == 404
    fixture.completed[job]["outputs"]["save"]["images"] = [
        {"type": "output", "filename": f"{job}_00001_.mp4", "subfolder": studio_video.FOLDER}]
    reopened = app_client(tmp_path, monkeypatch, fixture)
    reopened.headers["Authorization"] = "Bearer fixture"
    assert reopened.get(path).json()["lastJob"] == job
    assert reopened.get(f"{path}/{job}").json()["state"] == "ready"
    download = reopened.get(f"{path}/{job}/file")
    assert download.headers["content-type"] == "video/mp4"
    assert download.content[4:8] == b"ftyp"


def test_slet_studio_video_preserves_other_files_and_hides_the_job(tmp_path, monkeypatch):
    fixture = ComfyFixture()
    client = app_client(tmp_path, monkeypatch, fixture)
    path = "/api/modules/v1/studio-video"
    job = str(uuid4())
    request = {"id": job, "mode": "ltx-text", "prompt": "Stille hav.", "photos": []}
    remove = f"{path}/{job}/remove"
    assert client.put(remove).status_code == 401
    client.headers["Authorization"] = "Bearer fixture"
    assert client.put(path, json=request).status_code == 200
    assert client.put(remove).status_code == 409
    root = tmp_path / "comfy-output"
    folder = root / studio_video.FOLDER
    folder.mkdir(parents=True)
    monkeypatch.setenv("FADEDAI_COMFY_OUTPUT_DIR", str(root))
    output = folder / f"{job}_00001_.mp4"
    untouched = (folder / f"{job}-0.png", folder / f"{uuid4()}_00001_.mp4")
    for file in (output, *untouched):
        file.write_bytes(b"sample")
    fixture.completed[job] = {"status": {"status_str": "success"}, "outputs": {
        "save": {"images": [{"type": "output", "filename": output.name, "subfolder": studio_video.FOLDER}]}}}
    assert client.put(remove).json() == {"ok": True}
    assert client.put(remove).json() == {"ok": True}
    assert not output.exists() and all(file.read_bytes() == b"sample" for file in untouched)
    assert client.get(path).json()["lastJob"] is None
    assert client.get(f"{path}/{job}/file").status_code == 404
    assert client.put(path, json=request).status_code == 404


def test_declined_recipe_can_retry_with_new_id(tmp_path, monkeypatch):
    fixture = ComfyFixture()
    client = app_client(tmp_path, monkeypatch, fixture)
    client.headers["Authorization"] = "Bearer fixture"
    path = "/api/modules/v1/studio-video"
    job = str(uuid4())
    request = {"id": job, "mode": "ltx-text", "prompt": "Stille hav.", "photos": []}
    fixture.decline = True
    assert client.put(path, json=request).status_code == 502
    assert client.get(f"{path}/{job}").json()["state"] == "failed"
    fixture.decline = False
    assert client.put(path, json=request | {"id": str(uuid4())}).status_code == 200


def test_studio_reports_real_queue_and_recovers_lost_response_without_resubmitting(tmp_path, monkeypatch):
    fixture = ComfyFixture()
    fixture.timeout_after_acceptance = True

    @contextmanager
    def failed_connection():
        try:
            yield fixture
        except ConnectionError as error:
            raise studio_video._unavailable(str(error)) from error

    client = app_client(tmp_path, monkeypatch, fixture)
    monkeypatch.setattr(studio_video, "_comfy", failed_connection)
    client.headers["Authorization"] = "Bearer fixture"
    path = "/api/modules/v1/studio-video"
    job = str(uuid4())
    request = {"id": job, "mode": "ltx-text", "prompt": "Båd på havet", "photos": []}
    assert client.put(path, json=request).status_code == 503
    assert ("GET", "/object_info/Wan22ImageToVideoLatent") not in fixture.requests
    assert ("GET", "/object_info/ADE_AnimateDiffLoaderGen1") not in fixture.requests
    recovered = client.put(path, json=request).json()
    assert recovered["phase"] == "queued"
    actual_job = next(iter(fixture.submitted))
    assert actual_job != job
    fixture.running.append(fixture.pending.pop())
    monkeypatch.setattr(studio_video, "time", SimpleNamespace(time=lambda: recovered["createdAt"] + 2_800))
    assert client.get(f"{path}/{job}").json()["phase"] == "rendering"
    assert client.put(path, json=request | {"id": str(uuid4())}).status_code == 409
    assert fixture.requests.count(("POST", "/prompt")) == 1
    fixture.running.clear()
    fixture.completed[actual_job] = {"status": {"status_str": "error", "messages": [
        ["execution_error", {"exception_type": "OutOfMemoryError", "exception_message": "C:/secret/data"}],
    ]}}
    failure = client.get(f"{path}/{job}").json()
    assert failure["state"] == failure["phase"] == "failed"
    assert "hukommelse" in failure["message"] and "secret" not in failure["message"]
    assert failure["createdAt"] == recovered["createdAt"]


def test_studio_waits_for_queue_confirmation_before_expiring_lost_jobs(tmp_path, monkeypatch):
    fixture = ComfyFixture()
    client = app_client(tmp_path, monkeypatch, fixture)
    client.headers["Authorization"] = "Bearer fixture"
    path = "/api/modules/v1/studio-video"
    job = str(uuid4())
    request = {"id": job, "mode": "ltx-text", "prompt": "Båd på havet", "photos": []}
    created = client.put(path, json=request).json()["createdAt"]
    monkeypatch.setattr(studio_video, "time", SimpleNamespace(time=lambda: created + studio_video.JOB_TIMEOUT + 1))
    fixture.pending.clear()
    fixture.queue_available = False
    assert client.get(f"{path}/{job}").json()["state"] == "working"
    assert client.put(path, json=request | {"id": str(uuid4())}).status_code == 409
    fixture.queue_available = True
    assert client.get(f"{path}/{job}").json()["state"] == "failed"
    assert client.put(path, json=request | {"id": str(uuid4())}).status_code == 200


def test_studio_adds_only_real_stage_for_the_running_job(tmp_path, monkeypatch):
    fixture = ComfyFixture()
    client = app_client(tmp_path, monkeypatch, fixture)
    client.headers["Authorization"] = "Bearer fixture"
    path = "/api/modules/v1/studio-video"
    job = str(uuid4())
    assert client.put(path, json={"id": job, "mode": "ltx-text", "prompt": "Båd på havet", "photos": []}).status_code == 200
    assert fixture.submission_payloads[0]["client_id"] == job
    assert fixture.submission_payloads[0]["extra_data"]["preview_method"] == "none"
    seen = []

    def progress(base, provider, client_id):
        seen.append((base, provider, client_id))
        return studio_video.LiveProgress("sampling", 3, 8)

    monkeypatch.setattr(studio_video, "_read_live_progress", progress)
    assert "stage" not in client.get(f"{path}/{job}").json()
    assert not seen
    fixture.running.append(fixture.pending.pop())
    current = client.get(f"{path}/{job}").json()
    assert (current["state"], current["phase"], current["stage"]) == ("working", "rendering", "sampling")
    assert current["step"] == 3 and current["steps"] == 8
    assert seen == [(studio_video.COMFY, job, job)]
    monkeypatch.setattr(studio_video, "_read_live_progress", lambda *_: None)
    fallback = client.get(f"{path}/{job}").json()
    assert fallback["phase"] == "rendering" and "stage" not in fallback


def test_comfy_progress_decoder_skips_mismatched_prompts_and_previews():
    provider = str(uuid4())
    decoding = {"type": "executing", "data": {"prompt_id": provider, "node": "decode"}}
    assert studio_video._progress_message(json.dumps(decoding), provider) == studio_video.LiveProgress("decoding")
    reconnect = {"type": "executing", "data": {"node": "CLIPLoader"}}
    assert studio_video._progress_message(json.dumps(reconnect), provider) == studio_video.LiveProgress("loading")
    sampling = {"type": "progress", "data": {"prompt_id": provider, "node": "sample", "value": 4, "max": 8}}
    assert studio_video._progress_message(json.dumps(sampling), provider) == studio_video.LiveProgress("sampling", 4, 8)
    assert studio_video._progress_message(json.dumps(sampling), str(uuid4())) is None
    sampling["data"]["value"] = 9
    assert studio_video._progress_message(json.dumps(sampling), provider) is None
    assert studio_video._progress_message(b"binary preview", provider) is None
    assert studio_video._progress_message("malformed", provider) is None


def test_studio_preserves_portrait_reference_and_negotiates_detail_export(tmp_path, monkeypatch):
    fixture = ComfyFixture()
    fixture.quality_export = True
    mode = next(mode for mode in MODES if mode.id == "wan22-image")
    for node, field, name in mode.models:
        fixture.models.setdefault((node, field), []).append(name)
    client = app_client(tmp_path, monkeypatch, fixture)
    client.headers["Authorization"] = "Bearer fixture"
    image = BytesIO()
    Image.new("RGB", (270, 480), "blue").save(image, "PNG")
    job = str(uuid4())
    prompt = "To både sejler langsomt forbi kameraet i klare, mættede farver."
    data = {"id": job, "mode": mode.id, "prompt": prompt, "photos": [base64.b64encode(image.getvalue()).decode()]}
    assert client.put("/api/modules/v1/studio-video", json=data).json()["phase"] == "queued"
    graph = fixture.submitted[job]
    assert graph["positive"]["inputs"]["text"] == prompt
    assert "oversaturated" not in graph["negative"]["inputs"]["text"]
    assert graph["reference"]["inputs"]["start_image"] == ["fit-0", 0]
    canvas = graph["fit-0"]["inputs"]
    assert canvas["width"] < canvas["height"]
    assert canvas["width"] == graph["reference"]["inputs"]["width"]
    assert canvas["height"] == graph["reference"]["inputs"]["height"]
    assert graph["save"]["inputs"]["format.codec.encoding.crf"] == 15


def test_studio_rejects_bad_video_and_reads_duration_from_local_output(tmp_path, monkeypatch):
    fixture = ComfyFixture()
    client = app_client(tmp_path, monkeypatch, fixture)
    client.headers["Authorization"] = "Bearer fixture"
    path = "/api/modules/v1/studio-video"
    job = str(uuid4())
    assert client.put(path, json={"id": job, "mode": "ltx-text", "prompt": "Båd på havet", "photos": []}).status_code == 200
    name = f"{job}_00001_.mp4"
    fixture.completed[job] = {"status": {"status_str": "success"}, "outputs": {
        "save": {"images": [{"type": "output", "filename": name, "subfolder": studio_video.FOLDER}]}}}
    fixture.video = b"\x00\x00\x00\x18ftypmp42"
    assert client.get(f"{path}/{job}/file").status_code == 502
    fixture.video = video_bytes(handler=b"soun")
    assert client.get(f"{path}/{job}/file").status_code == 502
    folder = tmp_path / studio_video.FOLDER
    folder.mkdir()
    monkeypatch.setenv("FADEDAI_COMFY_OUTPUT_DIR", str(tmp_path))
    (folder / name).write_bytes(video_bytes(extended_duration=True))
    status = client.get(f"{path}/{job}").json()
    assert status["phase"] == "complete" and status["seconds"] == 4.042


def test_animatediff_can_use_the_secondary_comfy_engine(tmp_path, monkeypatch):
    fixture = ComfyFixture()
    fixture.animation_server = True
    client = app_client(tmp_path, monkeypatch, fixture)
    client.headers["Authorization"] = "Bearer fixture"
    path = "/api/modules/v1/studio-video"
    job = str(uuid4())
    image = BytesIO()
    Image.new("RGB", (32, 32)).save(image, "PNG")
    photo = base64.b64encode(image.getvalue()).decode()
    assert next(row for row in client.get(path).json()["modes"] if row["id"] == "animatediff")["ready"]
    response = client.put(path, json={"id": job, "mode": "animatediff", "prompt": "En blå lampe", "photos": [photo]})
    assert response.json()["state"] == "working"
    assert fixture.submitted[job]["ADE_AnimateDiffLoaderGen1"]["inputs"]["model_name"].endswith(".fp16.safetensors")
    fixture.completed[job] = {"status": {"status_str": "success"}, "outputs": {
        "save": {"images": [{"type": "output", "filename": f"{job}_00001_.mp4", "subfolder": studio_video.FOLDER}]}}}
    reopened = app_client(tmp_path, monkeypatch, fixture)
    reopened.headers["Authorization"] = "Bearer fixture"
    assert reopened.get(f"{path}/{job}/file").headers["content-type"] == "video/mp4"


def test_video_modes_use_only_their_supported_input():
    for mode in MODES:
        photos = [f"reference-{index}.png" for index in range(mode.photos)]
        graph = workflow(mode, "Mit motiv", photos, "output-id", 7)
        assert graph["positive"]["inputs"]["text"] == "Mit motiv"
        assert graph["save"]["inputs"]["filename_prefix"] == "FadedAI_Studio/output-id"
        assert VIDEO_MODEL not in json.dumps(graph)
        assert [node["inputs"]["image"] for node in graph.values() if node["class_type"] == "LoadImage"] == photos
        if mode.id == "wan-frames":
            assert graph["reference"]["inputs"]["end_image"] == ["photo-1", 0]


def test_distilled_video_is_selected_only_when_all_new_files_are_installed():
    from sweatcaster.studio_video_workflows import LTX_DISTILLED
    comfy = ComfyFixture()
    _, _, selected = studio_video._capabilities(comfy)
    assert not selected["ltx-text"].distilled
    for node, field, name in LTX_DISTILLED:
        comfy.models.setdefault((node, field), []).append(name)
    available, _, selected = studio_video._capabilities(comfy)
    assert available["ltx-text"] == []
    assert selected["ltx-text"].distilled
    assert "0.9.8" in selected["ltx-text"].title


def test_studio_preview_uses_shorter_distilled_graph_and_keeps_default_digest(tmp_path, monkeypatch):
    fixture = ComfyFixture()
    client = app_client(tmp_path, monkeypatch, fixture)
    client.headers["Authorization"] = "Bearer fixture"
    path = "/api/modules/v1/studio-video"
    modes = {mode["id"]: mode for mode in client.get(path).json()["modes"]}
    assert modes["ltx-text"]["ready"] and not modes["ltx-text"]["quickPreview"]
    job = str(uuid4())
    request = {"id": job, "mode": "ltx-text", "prompt": "Båd på havet", "photos": []}
    assert client.put(path, json=request | {"preview": True}).status_code == 503
    assert not fixture.submitted

    for node, field, name in MODES[0].models:
        fixture.models.setdefault((node, field), []).append(name)
    modes = {mode["id"]: mode for mode in client.get(path).json()["modes"]}
    assert modes["ltx-text"]["quickPreview"] and modes["ltx-image"]["quickPreview"]
    assert not modes["wan22-text"]["quickPreview"]
    assert client.put(path, json=request | {"preview": "true"}).status_code == 422
    assert client.put(path, json=request | {"preview": True, "mode": "wan22-text"}).status_code == 422
    assert client.put(path, json=request).status_code == 200
    assert fixture.submitted[job]["latent"]["inputs"]["length"] == 97
    assert client.put(path, json=request | {"preview": False}).json()["id"] == job
    assert client.put(path, json=request | {"preview": True}).status_code == 409

    fixture.completed[job] = {"status": {"status_str": "error"}}
    preview_job = str(uuid4())
    preview_request = request | {"id": preview_job, "preview": True}
    assert client.put(path, json=preview_request).status_code == 200
    graph = fixture.submitted[preview_job]
    assert graph["latent"]["inputs"]["length"] == 49
    assert graph["video"]["inputs"]["fps"] == 24
    assert client.put(path, json=preview_request).json()["id"] == preview_job
    assert fixture.requests.count(("POST", "/prompt")) == 2


def test_distilled_graph_keeps_the_request_and_uses_its_own_sampling_schedule():
    mode = next(mode for mode in MODES if mode.id == "ltx-image")
    prompt = "The blue toy boat turns slowly. Locked camera."
    graph = workflow(mode, prompt, ["boat.png"], "output-id", 7)
    assert graph["positive"]["inputs"]["text"] == prompt
    assert graph["sample"]["inputs"]["cfg"] == 1
    assert graph["sampler"]["inputs"]["sampler_name"] == "euler"
    assert graph["sigmas"]["class_type"] == "ManualSigmas"
    assert graph["reference"]["inputs"]["length"] == 97
    assert graph["decode"]["class_type"] == "VAEDecodeTiled"
    assert graph["CLIPLoader"]["inputs"]["device"] == "default"


def test_lumi_distilled_reference_preserves_format_and_eight_second_duration():
    from sweatcaster.studio_video_workflows import lumi_distilled_workflow
    mode = next(mode for mode in MODES if mode.id == "ltx-image")
    graph, _ = lumi_distilled_workflow(mode, "The boat turns", "boat.png", "video/example", 7, reference_size=(540, 960))
    assert graph["reference"]["inputs"]["length"] == 193
    assert (graph["reference"]["inputs"]["width"], graph["reference"]["inputs"]["height"]) == (288, 512)
    assert graph["photo-0"]["inputs"]["image"] == "boat.png [temp]"
    assert graph["10"]["inputs"]["fps"] == 24
    assert "save" not in graph


@pytest.mark.parametrize("mode_id,photos", [("wan22-text", []), ("wan22-image", ["boat.png"])])
def test_wan22_uses_its_own_vae_and_latent_with_the_optional_image(mode_id, photos):
    mode = next(mode for mode in MODES if mode.id == mode_id)
    graph = workflow(mode, "The boat turns", photos, "output-id", 7)
    latent = graph["reference" if photos else "latent"]
    assert latent["class_type"] == "Wan22ImageToVideoLatent"
    assert ("start_image" in latent["inputs"]) == bool(photos)
    assert latent["inputs"]["length"] == 97
    assert graph["VAELoader"]["inputs"]["vae_name"] == "wan2.2_vae.safetensors"
    assert graph["sample"]["inputs"]["steps"] == 20
    assert graph["sample"]["inputs"]["cfg"] == 5
    assert graph["decode"]["inputs"]["tile_size"] == 512
    assert graph["decode"]["inputs"]["temporal_size"] == 32
    assert graph["video"]["inputs"]["fps"] == 24
    assert (latent["inputs"]["width"], latent["inputs"]["height"]) == (832, 480)


@pytest.mark.parametrize("size", [(1920, 1080), (1080, 1920), (1024, 1024), (800, 600)])
def test_quality_canvas_stays_out_of_the_low_resolution_artifact_range(size):
    from sweatcaster.studio_video_workflows import quality_dimensions
    width, height = quality_dimensions(*size)
    assert all(480 <= side <= 832 and side % 32 == 0 for side in (width, height))
    assert (width >= height) == (size[0] >= size[1])


def test_quality_model_refuses_the_artifact_prone_preview_canvas():
    mode = next(mode for mode in MODES if mode.id == "wan22-text")
    with pytest.raises(ValueError):
        workflow(mode, "boat", [], "output-id", 7, dimensions=(512, 320))


@pytest.mark.parametrize("frames", [0, 25 + 1, 200])
def test_ltx_rejects_an_invalid_temporal_shape(frames):
    with pytest.raises(ValueError):
        workflow(MODES[0], "boat", [], "output-id", 7, frame_count=frames)


@pytest.mark.parametrize("source,expected", [
    ((960, 540), (512, 288)),
    ((540, 960), (288, 512)),
    ((768, 768), (512, 512)),
])
def test_lumi_reference_keeps_photo_format_and_generates_eight_seconds(source, expected):
    graph, _ = lumi_reference_workflow("Et roligt værksted", "photo.png", "video/example", 7,
                                        reference_size=source)
    reference = graph["reference"]["inputs"]
    assert (reference["width"], reference["height"]) == expected
    assert 8 <= reference["length"] / graph["10"]["inputs"]["fps"] < 9
    assert reference["reference_image"] == ["anchor-0", 0]
    assert graph["trim"]["inputs"] == {"samples": ["sample", 0], "trim_amount": ["reference", 3]}
    assert graph["decode"]["inputs"]["samples"] == ["trim", 0]
    assert graph["10"]["inputs"]["images"] == ["decode", 0]


def test_unknown_video_frames_use_neutral_images_and_separate_generation_masks():
    graph, _ = lumi_reference_workflow("Et roligt værksted", "photo.png", "video/example", 7)
    assert graph["control-frames"]["inputs"]["image2"] == ["unknown", 0]
    assert graph["unknown"]["inputs"]["color"] == 0x808080
    assert graph["free"]["inputs"]["color"] == 0xFFFFFF
    assert graph["control-coverage"]["inputs"]["image2"] == ["free", 0]
    assert graph["unknown"]["inputs"]["batch_size"] + 1 == graph["reference"]["inputs"]["length"]


def test_lumi_text_video_has_the_same_eight_second_length():
    graph, _ = lumi_text_workflow("Havets bølger", "video/example", 7, "model", "clip", "vae")
    assert 8 <= graph["7"]["inputs"]["length"] / graph["10"]["inputs"]["fps"] < 9


def test_wan_uses_lighter_fallback_when_the_preferred_model_is_missing(tmp_path, monkeypatch):
    fixture = ComfyFixture()
    for node, field, name in WAN_FALLBACKS["wan-text"].models:
        fixture.models.setdefault((node, field), []).append(name)
    preferred = next(mode for mode in MODES if mode.id == "wan-text")
    for node, field, name in preferred.models:
        names = fixture.models.setdefault((node, field), [])
        if name not in names:
            names.append(name)
    client = app_client(tmp_path, monkeypatch, fixture)
    client.headers["Authorization"] = "Bearer fixture"
    path = "/api/modules/v1/studio-video"
    modes = {mode["id"]: mode for mode in client.get(path).json()["modes"]}
    assert modes["wan-text"]["ready"] and "1,3B" not in modes["wan-text"]["title"]
    assert modes["wan-frames"]["ready"] and "1,3B" in modes["wan-frames"]["title"]
    image = BytesIO()
    Image.new("RGB", (32, 32)).save(image, "PNG")
    photo = base64.b64encode(image.getvalue()).decode()
    job = str(uuid4())
    request = {"id": job, "mode": "wan-frames", "prompt": "Et løb hen ad gaden.", "photos": [photo, photo]}
    assert client.put(path, json=request).json()["state"] == "working"
    graph = fixture.submitted[job]
    assert graph["reference"]["class_type"] == "WanVaceToVideo"
    assert graph["reference"]["inputs"]["control_video"] == ["control-end", 0]
    assert graph["anchor-1"]["inputs"]["image"] == ["photo-1", 0]
    assert graph["decode"]["class_type"] == "VAEDecodeTiled"
    assert VIDEO_MODEL not in json.dumps(graph)
    assert [node["inputs"]["image"] for node in graph.values() if node["class_type"] == "LoadImage"] == [
        f"{studio_video.FOLDER}/{job}-{index}.png [temp]" for index in range(2)]


def test_job_specific_video_cancel_and_aspect(tmp_path, monkeypatch):
    fixture = ComfyFixture()
    client = app_client(tmp_path, monkeypatch, fixture)
    path = "/api/modules/v1/studio-video"
    key = str(uuid4())
    assert client.get(path + "/history").status_code == 401
    assert client.put(path + "/" + key + "/cancel").status_code == 401
    client.headers["Authorization"] = "Bearer fixture"
    payload = {"id": key, "mode": "ltx-text", "prompt": "Sol", "photos": [], "aspect": "portrait"}
    assert client.put(path, json=payload).status_code == 200
    assert client.put(path, json=dict(payload, aspect="square")).status_code == 409
    assert client.put(path, json=dict(payload, aspect="bad")).status_code == 422
    assert any(n["inputs"].get("height", 0) > n["inputs"].get("width", 0) > 0
               for n in fixture.submitted[key].values())
    assert client.get(path + "/history").json()["jobs"][0]["id"] == key
    original = fixture.request
    dispatched = []
    def cancel(method, url, **kwargs):
        if method == "POST":
            assert url.endswith("/api/jobs/" + key + "/cancel")
            dispatched.append(url)
            fixture.pending.clear()
            return Response({"cancelled": True})
        return original(method, url, **kwargs)
    fixture.request = cancel
    for _ in range(2):
        assert client.put(path + "/" + key + "/cancel").json()["phase"] == "cancelled"
    assert len(dispatched) == 1


def test_wan_job_library_and_restart(tmp_path, monkeypatch):
    from sweatcaster import song_routes
    import time
    fixture = ComfyFixture()
    client = app_client(tmp_path, monkeypatch, fixture)
    path = "/api/modules/v1/studio-video"
    client.headers["Authorization"] = "Bearer fixture"
    key = str(uuid4())
    calls = []
    def render(job_id, payload):
        calls.append(job_id)
        return {"ext": "mp4", "data": base64.b64encode(video_bytes()).decode()}
    monkeypatch.setattr(song_routes, "render_profile", render)
    monkeypatch.setattr(song_routes, "available_profiles", lambda: ["t2v_1.3B"])
    body = {"model": "t2v_1.3B", "prompt": "Hav"}
    assert client.put(path + "/wan/" + key, json=body).status_code == 200
    assert client.put(path + "/wan/" + key, json=body).status_code == 200
    assert client.put(path + "/wan/" + key, json=dict(body, prompt="Ny")).status_code == 409
    for _ in range(100):
        if client.get(path + "/" + key).json()["state"] == "ready":
            break
        time.sleep(0.01)
    assert calls == [key]
    client = app_client(tmp_path, monkeypatch, fixture)
    client.headers["Authorization"] = "Bearer fixture"
    assert client.get(path + "/history").json()["jobs"][0]["state"] == "ready"
    assert client.get(path + "/" + key + "/file").content == video_bytes()
    assert client.put(path + "/" + key + "/remove").status_code == 200
    assert client.get(path + "/history").json()["jobs"] == []


def test_sampler_settings_are_bounded_and_replay_safe(tmp_path, monkeypatch):
    fixture = ComfyFixture()
    client = app_client(tmp_path, monkeypatch, fixture)
    client.headers["Authorization"] = "Bearer fixture"
    path = "/api/modules/v1/studio-video"
    key = str(uuid4())
    body = {"id": key, "photos": [], "mode": "ltx-text", "prompt": "Sol", "steps": 11, "cfg": 4.5, "seed": 0}
    for bad in [{"seed": -1}, {"seed": 2**53}, {"cfg": True}, {"cfg": 13}, {"steps": 0}, {"steps": 41}, {"steps": 3.2}]:
        assert client.put(path, json=body | bad).status_code == 422
    assert client.put(path, json=body).status_code == 200
    assert client.put(path, json=body).status_code == 200
    assert len(fixture.submission_payloads) == 1
    graph = fixture.submitted[key]
    assert graph["sample"]["inputs"]["noise_seed"] == 0
    assert graph["sample"]["inputs"]["cfg"] == 4.5
    assert graph["sigmas"]["inputs"]["steps"] == 11
    job = client.get(path + "/" + key).json()
    assert (job["seed"], job["renderSteps"], job["cfg"]) == (0, 11, 4.5)
    for change in [{"cfg": 2}, {"steps": 3}, {"seed": 8}]:
        assert client.put(path, json=body | change).status_code == 409


def test_distilled_sampler_keeps_fixed_schedule(tmp_path, monkeypatch):
    fixture = ComfyFixture()
    for node, field, name in MODES[0].models:
        fixture.models[(node, field)] = [name]
    client = app_client(tmp_path, monkeypatch, fixture)
    client.headers["Authorization"] = "Bearer fixture"
    path = "/api/modules/v1/studio-video"
    modes = {mode["id"]: mode for mode in client.get(path).json()["modes"]}
    assert modes["ltx-text"]["sampling"] == {"steps": 8, "cfg": 1.0, "adjustable": False}
    key = str(uuid4())
    body = {"id": key, "photos": [], "mode": "ltx-text", "prompt": "Sol", "seed": 42}
    assert client.put(path, json=body | {"cfg": 5}).status_code == 422
    assert client.put(path, json=body | {"steps": 12}).status_code == 422
    assert client.put(path, json=body).status_code == 200
    graph = fixture.submitted[key]
    assert graph["sample"]["inputs"]["noise_seed"] == 42
    assert graph["sample"]["inputs"]["cfg"] == 1.0
    assert graph["sigmas"]["class_type"] == "ManualSigmas"
