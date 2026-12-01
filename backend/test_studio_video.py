import base64
import json
from contextlib import contextmanager
from io import BytesIO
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


class ComfyFixture:
    def __init__(self):
        self.submitted = {}
        self.completed = {}
        self.requests = []
        self.decline = False
        self.animation_server = False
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
                fields["format"] = ["COMFY_DYNAMICCOMBO_V3"]
            return Response({node: {"input": {"required": fields}}})
        if method == "POST" and path == "/prompt":
            if self.decline:
                return Response({"error": "invalid"}, status=400)
            job = kwargs["json"]["prompt_id"]
            self.submitted[job] = kwargs["json"]["prompt"]
            return Response({"prompt_id": job})
        if path == "/upload/image":
            return Response({"name": kwargs["files"]["image"][0], "type": "temp", "subfolder": studio_video.FOLDER})
        if path.startswith("/history/"):
            job = path.split("/")[-1]
            if animation:
                assert self.animation_server
            return Response({job: self.completed[job]} if job in self.completed else {})
        raise AssertionError(path)

    def get(self, url, **kwargs):
        base = studio_video.ANIMATION_COMFY if self.animation_server else studio_video.COMFY
        assert url == base + "/view"
        assert kwargs["params"]["type"] == "output"
        assert kwargs["params"]["subfolder"] == studio_video.FOLDER
        return Response(b"\x00\x00\x00\x18ftypmp42")


def app_client(tmp_path, monkeypatch, fixture):
    monkeypatch.setattr(studio_video, "_comfy", fixture.connect)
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
