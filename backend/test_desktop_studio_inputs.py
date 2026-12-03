import base64
from io import BytesIO
import wave

import pytest
from PIL import Image

from sweatcaster.desktop_runtime import DesktopError
from sweatcaster.desktop_studio_inputs import StudioInputs
from sweatcaster.desktop_studios import LUMI_IMAGE, SONG, VIDEO, Studios


def photo(color):
    buffer = BytesIO()
    Image.new("RGB", (160, 96), color).save(buffer, "PNG")
    return buffer.getvalue()


def clip(seconds=12):
    buffer = BytesIO()
    with wave.open(buffer, "wb") as file:
        file.setparams((1, 2, 8_000, 0, "NONE", "not compressed"))
        file.writeframes(b"\x00\x01" * (seconds * 8_000))
    return buffer.getvalue()


def test_local_source_is_copied_cleaned_and_available_after_restart(tmp_path):
    imports = StudioInputs(tmp_path)
    original = tmp_path / "fotografi.png"
    original.write_bytes(photo("navy"))
    item = imports.add("image", original.name, original.read_bytes())
    assert item["name"] == original.name and item["mime"] == "image/jpeg"
    assert item["previewUrl"].endswith(item["id"])
    data, mime = StudioInputs(tmp_path).media(item["id"])
    assert mime == "image/jpeg" and Image.open(BytesIO(data)).size == (160, 96)
    assert original.read_bytes() == photo("navy")
    with pytest.raises(DesktopError, match="findes ikke"):
        imports.media("../fotografi.png")
    with pytest.raises(DesktopError, match="PNG"):
        imports.add("image", "test.png", b"<svg></svg>")
    with pytest.raises(DesktopError, match="forskellige"):
        imports.references([item["id"], item["id"]], "image")


class FixtureBackend:
    def __init__(self):
        self.sent = []

    def request(self, route, **options):
        if route == VIDEO and not options.get("method"):
            return {"modes": [{"id": "text", "photos": 0, "ready": True}, {"id": "pair", "photos": 2, "ready": True, "quickPreview": True}]}
        if route == SONG:
            return {"recordedVocalRemix": True}
        if "body" in options:
            self.sent.append((route, options["body"]))
            if route.startswith(LUMI_IMAGE):
                return photo("silver"), "image/png"
            return {"state": "working"}
        if route.endswith("/file"):
            return b"\x00\x00\x00\x20ftyp" + b"\x00" * 64 + b"moov", "video/mp4"
        if route.endswith("/audio"):
            return {"audio": base64.b64encode(clip()).decode("ascii")}
        return {"state": "ready"}


def test_two_image_and_video_references_reach_actual_paired_routes(tmp_path):
    backend = FixtureBackend()
    studio = Studios(backend, None, tmp_path, launch=lambda work: work())
    inputs = [studio.inputs.add("image", f"{name}.png", photo(name)) for name in ("red", "blue")]
    refs = [file["id"] for file in inputs]
    image = studio.submit({"kind": "image", "prompt": "Kombinér de to farver.", "references": refs})
    route, params = backend.sent[-1]
    assert route == LUMI_IMAGE + "/private-image-pair"
    assert params["engine"] == "flux2" and params["pairMode"] == "references"
    assert params["reference"] != params["secondReference"]
    assert image["state"] == "ready" and [item["id"] for item in image["result"]["references"]] == refs
    result = studio.submit({"kind": "video", "prompt": "Langsom overgang.", "references": refs, "preview": True})
    route, params = backend.sent[-1]
    assert route == VIDEO and params["mode"] == "pair" and params["preview"] is True
    assert len(params["photos"]) == 2 and result["state"] == "ready"


def test_remix_supports_original_and_style_reference_and_retains_original(tmp_path):
    backend = FixtureBackend()
    studio = Studios(backend, None, tmp_path, launch=lambda work: work())
    original = studio.inputs.add("audio", "omkvæd.wav", clip(17))
    style = studio.inputs.add("audio", "sang-b.wav", clip(13))
    refs = [original["id"], style["id"]]
    body = {"kind": "song", "prompt": "Lav en house-version.", "references": refs, "songMode": "remix",
            "preserveRecordedVocal": True}
    out = studio.submit(body)
    _, payload = backend.sent[-1]
    assert payload["seconds"] == 17 and payload["preserveRecordedVocal"] is True
    assert payload["source"] != payload["styleReference"]
    assert out["state"] == "ready"
    assert out["result"]["references"] == [original, style]
    assert studio.inputs.media(original["id"]) == (clip(17), "audio/wav")
    prior = list(backend.sent)
    rejected = studio.submit({**body, "seconds": 50})
    assert rejected["state"] == "failed" and "længe som originalen" in rejected["detail"]
    assert backend.sent == prior
