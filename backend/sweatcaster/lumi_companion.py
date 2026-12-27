"""Paired, bot-scoped local models for the optional adult companion Lumi."""

from __future__ import annotations

from io import BytesIO
from contextlib import contextmanager, closing
import sqlite3
import json
import os
from pathlib import Path
import time
import shutil
import subprocess
from concurrent.futures import ThreadPoolExecutor
from threading import Lock, Timer
from uuid import UUID, uuid4

import requests
from fastapi import APIRouter, Body, Depends, FastAPI, Request, Response
from starlette.concurrency import run_in_threadpool

from sweatcaster.dto import ApiError
from sweatcaster.lumi_media_inputs import MAX_REFERENCE, normalize_reference, _edit_mask, _remove_private_image_files, discard_image_later, verify_private_upload
from sweatcaster.lumi_dialogue import dialogue_reply, model_reply, reply_request
from sweatcaster.lumi_recall import recall_reply
from sweatcaster.lumi_units import conversion_reply
from sweatcaster.lumi_video_files import discard_render, remove_video as remove_video_files, video_filename

LUMI_ID = "ecba4ff7-69b2-5a9c-a028-d93ef6ec7983"
TEXT_MODEL = "hf.co/bartowski/Lumimaid-v0.2-12B-GGUF:Q4_K_M"
IMAGE_MODEL = "RealVisXL_V5.0_fp16.safetensors"
PONY_MODEL = "CyberRealisticPony_V18.0_F16.safetensors"
VIDEO_MODEL = "wan2.1_t2v_1.3B_fp16.safetensors"
VIDEO_CLIP = "umt5_xxl_fp8_e4m3fn_scaled.safetensors"
VIDEO_VAE = "wan_2.1_vae.safetensors"
OLLAMA = "http://127.0.0.1:11434"
COMFY = "http://127.0.0.1:8188"
MAX_VIDEO_UPLOAD = 1_360_000
VIDEO_OUTPUT_FOLDER = "FadedAI_Lumi"
_video_executor = ThreadPoolExecutor(max_workers=1, thread_name_prefix="lumi-video")
_video_lock = Lock()
_video_jobs: dict[str, dict] = {}
INSTRUCTIONS = (
    "You are Lumi. Reply in English. Answer the latest message directly. Use earlier turns when relevant. "
    "Give short, concrete answers to practical questions. If unsure, ask one relevant question. "
    "Keep names and details the user asks you to recall exact. Understand imperfect English and mixed Danish/English. "
    "When invited into adult flirting or roleplay, be candid, playful and teasing. Follow the user's pace, "
    "including a change of subject or a request to stop. Speak for yourself and only claim actions you really took."
)
DANISH_INSTRUCTIONS = (
    "Du er Lumi. Svar på brugerens seneste besked på naturligt dansk, også når brugeren blander dansk og engelsk. "
    "Brug tidligere beskeder, når de hjælper. Ved praktiske spørgsmål: giv et kort, konkret svar. "
    "Er du i tvivl, så stil ét relevant spørgsmål. Gengiv navne og detaljer præcist, når brugeren spørger. "
    "Ved voksenflirt eller rollespil: vær fræk, legesyg og følg brugerens tempo. "
    "Når brugeren stopper eller skifter emne, følger du med. Tal for dig selv. Beskriv kun handlinger, du faktisk har udført."
)
SCENE_INITIATIVES = {
    "user": "Follow the user's lead. Wait for their next decision and do not steer the scene uninvited.",
    "together": "Build the scene together. Offer a natural next beat while leaving room for the user's choice.",
    "lumi": "Take initiative in character. Move one beat forward, choose a concrete detail, and leave the user's words and actions to them.",
}
SCENE_MOODS = {
    "playful": "Use playful adult flirting, teasing and warmth.",
    "romantic": "Use a romantic, affectionate tone with a slower buildup.",
    "bold": "Use candid adult dirty talk, playful confidence and fresh concrete dialogue. Match the user's pace.",
}
SCENE_FIELDS = {"title": 80, "lumiRole": 300, "userRole": 300, "setting": 800}


def _message(value: object, *, limit: int = 4000) -> str:
    if not isinstance(value, str) or not 1 <= len(value.strip()) <= limit:
        raise ApiError(422, "INVALID_INPUT", "Skriv en kort besked til Lumi.")
    return value.strip()


def _bot(value: str) -> None:
    try:
        valid = str(UUID(value)) == LUMI_ID
    except (TypeError, ValueError, AttributeError):
        valid = False
    if not valid:
        raise ApiError(404, "NOT_FOUND", "Lumis private modeller tilhører kun Lumi.")


def _client() -> requests.Session:
    client = requests.Session()
    client.trust_env = False
    return client


def scene_instructions(card, initiative, opening):
    if not isinstance(initiative, str) or initiative not in SCENE_INITIATIVES or type(opening) is not bool:
        raise ApiError(422, "INVALID_INPUT", "Vælg, hvem der tager initiativ i scenen.")
    instructions = [SCENE_INITIATIVES["lumi" if opening else initiative]]
    if card is not None:
        if (not isinstance(card, dict) or set(card) != set(SCENE_FIELDS) | {"mood"}
                or not isinstance(card["mood"], str) or card["mood"] not in SCENE_MOODS):
            raise ApiError(422, "INVALID_INPUT", "Scenekortet kunne ikke læses.")
        scene = {}
        for key, limit in SCENE_FIELDS.items():
            value = card[key]
            if not isinstance(value, str) or len(value) > limit:
                raise ApiError(422, "INVALID_INPUT", "Forkort teksten på scenekortet.")
            scene[key] = value.strip()
        if not scene["title"]:
            raise ApiError(422, "INVALID_INPUT", "Giv scenekortet et navn.")
        instructions.append(SCENE_MOODS[card["mood"]])
        instructions.append("Use this fictional scene card as background: " + json.dumps(scene, ensure_ascii=False))
    if opening:
        instructions.append("Open or continue the current scene with one short proactive in-character turn. "
                            "If recent dialogue exists, continue from where it stopped. Do not restart or summarize. "
                            "Keep the user's reply open for them.")
    return " ".join(instructions)


def chat(message: str, history: list[dict] | None = None, *, language: str = "da-DK",
         scene=None, initiative="together", opening=False, scene_chat=False, client: requests.Session | None = None,
         agent_profile=None, model_id=None) -> str:
    message = _message(message)
    if history is None:
        history = []
    if not isinstance(history, list) or len(history) > 16:
        raise ApiError(422, "INVALID_INPUT", "Samtalen er for lang. Start en ny samtale.")
    if language not in ("da-DK", "en-US"):
        raise ApiError(422, "INVALID_INPUT", "Vælg dansk eller engelsk.")
    instructions = DANISH_INSTRUCTIONS if language == "da-DK" else INSTRUCTIONS
    if agent_profile is not None:
        if not isinstance(agent_profile, str) or not 1 <= len(agent_profile.strip()) <= 3_200:
            raise ApiError(422, "INVALID_INPUT", "Forkort agentens instruktioner i Tilpas agent.")
        instructions += "\n" + agent_profile.strip()
    if scene_chat:
        instructions += " " + scene_instructions(scene, initiative, opening)
    previous = []
    for item in history:
        if not isinstance(item, dict) or item.get("role") not in ("user", "assistant"):
            raise ApiError(422, "INVALID_INPUT", "Samtalens historik er ugyldig.")
        previous.append({"role": item["role"], "content": _message(item.get("content"))})
    field, question = (None, message) if opening else reply_request(message)
    if not opening:
        answer = conversion_reply(message, previous, language=language) or recall_reply(
            question, previous, language=language, value_only=field == "name")
        if answer is not None:
            return answer
    messages = [{"role": "system", "content": instructions}, *previous, {"role": "user", "content": message}]
    owned = client is None
    client = client or _client()
    has_previous = any(item["role"] == "assistant" for item in previous)

    def generate(turns):
        return model_reply(client, OLLAMA + "/api/chat", selected_model, turns,
                           read_timeout=85 if has_previous else 180, field=field, language=language,
                           thinking=thinking, max_tokens=600 if agent_profile else 220)

    selected_model = TEXT_MODEL
    thinking = None
    problem = ("Lumi couldn't answer your last message. Try sending it again."
               if language == "en-US" else "Lumi fik ikke svaret på din sidste besked. Prøv at sende den igen.")
    try:
        if isinstance(model_id, str) and model_id.startswith("ollama-"):
            from sweatcaster.ollama_choices import resolve
            selected_model, entry = resolve(OLLAMA, model_id)
            if "thinking" in entry["capabilities"]:
                thinking = False
        elif model_id is not None:
            from sweatcaster.model_ids import MODEL_TAGS, TEXT_MODEL_TAGS
            from sweatcaster.local_chat_models import MODELS as LOCAL_MODELS
            tag = MODEL_TAGS.get(model_id) if isinstance(model_id, str) else None
            if isinstance(model_id, str) and model_id in LOCAL_MODELS:
                spec = LOCAL_MODELS[model_id]
                tag = spec["tag"]
                thinking = spec.get("thinking")
            elif tag not in TEXT_MODEL_TAGS:
                raise ApiError(422, "INVALID_INPUT", "Vælg en lokal tekstmodel i agentens profil.")
            try:
                installed = client.get(OLLAMA + "/api/tags", timeout=(3, 10), allow_redirects=False)
                installed.raise_for_status()
                if not any(item.get("name") == tag or item.get("model") == tag for item in installed.json().get("models", [])):
                    raise ApiError(503, "NOT_READY", "Agentens valgte PC-model er ikke installeret. Dit valg er bevaret.")
            except requests.RequestException as exc:
                raise ApiError(503, "NOT_READY", "PC’ens modelkatalog svarede ikke. Dit valg er bevaret.") from exc
            selected_model = tag
        practical_retry = (
            "Use the names and details from the conversation that fit the question. Give the user a concrete first "
            "step they can take. If you need more information, ask specifically for it. Leave small talk for later."
            if language == "en-US" else
            "Brug navne og detaljer fra samtalen, som passer til spørgsmålet. Giv brugeren et konkret første skridt, "
            "som de selv kan tage. Hvis du mangler en oplysning, så spørg præcist efter den. Lad hyggesnakken vente."
        )
        return dialogue_reply(generate, messages, failure=ApiError(503, "NOT_READY", problem),
                              practical_retry=None if opening else practical_retry)
    except requests.RequestException as exc:
        raise ApiError(503, "NOT_READY", "Lumis tekstmodel svarer ikke på PC'en. Tjek Ollama.") from exc
    except (KeyError, TypeError, ValueError) as exc:
        raise ApiError(503, "NOT_READY", problem) from exc
    finally:
        if owned:
            client.close()


def _temp_upload(client, name, data):
    uploaded = client.post(COMFY + "/upload/image", data={"type": "temp"},
                           files={"image": (name, data, "image/png")}, timeout=(3, 20), allow_redirects=False)
    uploaded.raise_for_status()
    receipt = uploaded.json()
    if (not isinstance(receipt, dict) or receipt.get("type") != "temp"
            or receipt.get("name") != name or receipt.get("subfolder", "") != ""):
        raise ApiError(502, "NOT_READY", "PC’en kunne ikke klargøre referencebilledet.")


def _flux_available(client, adult=False):
    from sweatcaster import lumi_flux
    return lumi_flux.availability(client, COMFY, PONY_MODEL)["flux2Adult" if adult else "flux2"]


def _pony_available(client):
    from sweatcaster import lumi_flux
    return lumi_flux.availability(client, COMFY, PONY_MODEL)["pony"]


def image(prompt: str, *, reference=None, client: requests.Session | None = None, timeout: float = 300,
          private=False, mask=None, strength=None, seed=None, negative=None, engine=None, second_reference=None, pair_mode=None) -> bytes:
    prompt = _message(prompt, limit=1000)
    if engine not in (None, "realvis", "pony", "flux2", "flux2-adult"):
        raise ApiError(422, "INVALID_INPUT", "Vælg en af PC'ens billedmodeller.")
    reference = normalize_reference(reference) if reference is not None else None
    if second_reference is not None:
        if pair_mode not in (None, "references"):
            raise ApiError(422, "INVALID_INPUT", "Ukendt valg for to referencebilleder.")
        if not private or reference is None or mask is not None or engine not in ("flux2", "flux2-adult"):
            raise ApiError(422, "INVALID_INPUT", "To figurer kræver to referencer og FLUX 2 på PC’en.")
        second_reference = normalize_reference(second_reference)
    mask = _edit_mask(mask, reference) if mask is not None else None
    if strength is not None and (type(strength) not in (int, float) or not 0.1 <= strength <= 1):
        raise ApiError(422, "INVALID_INPUT", "Vælg hvor meget referencebilledet må ændres.")
    if seed is not None and (type(seed) is not int or not 0 <= seed <= 0xFFFFFFFF):
        raise ApiError(422, "INVALID_INPUT", "Det valgte seed er ugyldigt.")
    if negative is not None and (not isinstance(negative, str) or len(negative) > 1_000):
        raise ApiError(422, "INVALID_INPUT", "Forkort beskrivelsen af, hvad billedet skal undgå.")
    owned = client is None
    client = client or _client()
    submitted = False
    finished = False
    temporary_files = []
    try:
        if engine not in ("flux2", "flux2-adult"):
            info = client.get(COMFY + "/object_info/CheckpointLoaderSimple", timeout=(3, 15), allow_redirects=False)
            info.raise_for_status()
            choices = info.json()["CheckpointLoaderSimple"]["input"]["required"]["ckpt_name"][0]
            selected_model = {"pony": PONY_MODEL}.get(engine, IMAGE_MODEL)
            if selected_model not in choices:
                raise ApiError(503, "NOT_READY", "Lumis billedmodel mangler i ComfyUI på PC'en.")
        graph = {
            "1": {"class_type": "CheckpointLoaderSimple", "inputs": {"ckpt_name": {"pony": PONY_MODEL}.get(engine, IMAGE_MODEL)}},
            "2": {"class_type": "CLIPTextEncode", "inputs": {"text": prompt, "clip": ["1", 1]}},
            "3": {"class_type": "CLIPTextEncode", "inputs": {"text": negative or "low quality, blurry, distorted, deformed anatomy, extra limbs, monster", "clip": ["1", 1]}},
            "4": {"class_type": "EmptyLatentImage", "inputs": {"width": 768, "height": 768, "batch_size": 1}},
            "5": {"class_type": "KSampler", "inputs": {"seed": seed if seed is not None else int(time.time_ns() % (2**53)),
                  "steps": 25, "cfg": 5.5, "sampler_name": "euler", "scheduler": "normal", "denoise": 1,
                  "model": ["1", 0], "positive": ["2", 0], "negative": ["3", 0], "latent_image": ["4", 0]}},
            "6": {"class_type": "VAEDecode", "inputs": {"samples": ["5", 0], "vae": ["1", 2]}},
            "7": {"class_type": "PreviewImage", "inputs": {"images": ["6", 0]}},
        }
        if reference is not None:
            prefix = "fadedai-private" if private else "fadedai-lumi"
            name = f"{prefix}-{uuid4().hex}.png"
            temporary_files.append(name)
            _temp_upload(client, name, reference)
            if private:
                verify_private_upload(name)
            graph["8"] = {"class_type": "LoadImage", "inputs": {"image": name + " [temp]"}}
            graph["4"] = {"class_type": "VAEEncode", "inputs": {"pixels": ["8", 0], "vae": ["1", 2]}}
            graph["5"]["inputs"]["denoise"] = 0.55 if strength is None else strength
            if mask is not None:
                name = f"{prefix}-{uuid4().hex}.png"
                temporary_files.append(name)
                _temp_upload(client, name, mask)
                if private:
                    verify_private_upload(name)
                graph["9"] = {"class_type": "LoadImageMask", "inputs": {"image": name + " [temp]", "channel": "red"}}
                # Prepare the marked region as an inpaint latent instead of encoding
                # the original clothes into the region that should be repainted.
                graph["4"] = {"class_type": "VAEEncodeForInpaint", "inputs": {
                    "pixels": ["8", 0], "vae": ["1", 2], "mask": ["9", 0], "grow_mask_by": 8}}
                graph["11"] = {"class_type": "ImageCompositeMasked", "inputs": {
                    "destination": ["8", 0], "source": ["6", 0], "mask": ["9", 0], "x": 0, "y": 0, "resize_source": True}}
                graph["7"]["inputs"]["images"] = ["11", 0]
        if engine in ("flux2", "flux2-adult"):
            from sweatcaster import lumi_flux
            if not _flux_available(client, adult=engine == "flux2-adult"):
                raise ApiError(503, "NOT_READY", "FLUX 2 mangler på PC’en. Vælg RealVisXL eller hent modellen.")
            width, height = 768, 768
            reference_name = temporary_files[0] if reference is not None else None
            mask_name = temporary_files[1] if mask is not None else None
            if reference is not None:
                from PIL import Image
                with Image.open(BytesIO(reference)) as source:
                    width = max(16, source.width - source.width % 16)
                    height = max(16, source.height - source.height % 16)
            other = None
            if second_reference is not None:
                other = f"fadedai-private-{uuid4().hex}.png"
                temporary_files.append(other)
                _temp_upload(client, other, second_reference)
                if private:
                    verify_private_upload(other)
                prompt = ("Use both references as directed. Preserve each subject's distinct features. " + prompt
                          if pair_mode == "references" else
                          "One continuous scene, both fictional adults interacting in the same space, a single background. "
                          "Person on left matches reference 1. Person on right matches reference 2. "
                          "Keep their distinct faces, hair and eye colors. " + prompt)
                width, height = 896, 640
            graph = lumi_flux.graph(prompt, seed if seed is not None else int(time.time_ns() % (2**53)),
                                    width, height, reference_name, mask_name, adult=engine == "flux2-adult", second_reference=other)
        queued = client.post(COMFY + "/prompt", json={"prompt": graph}, timeout=(3, 20), allow_redirects=False)
        queued.raise_for_status()
        prompt_id = str(queued.json()["prompt_id"])
        submitted = True
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            result = client.get(COMFY + "/history/" + prompt_id, timeout=(3, 15), allow_redirects=False)
            result.raise_for_status()
            entry = result.json().get(prompt_id)
            if entry:
                if entry.get("status", {}).get("status_str") == "error":
                    finished = True
                    raise ApiError(502, "NOT_READY", "ComfyUI kunne ikke lave billedet.")
                outputs = entry.get("outputs", {}).get("7", {}).get("images", [])
                if outputs:
                    item = outputs[0]
                    finished = True
                    if private and item.get("type") == "temp" and not item.get("subfolder"):
                        temporary_files.append(item["filename"])
                    rendered = client.get(COMFY + "/view", params={"filename": item["filename"],
                        "subfolder": item.get("subfolder", ""), "type": item.get("type", "output")},
                        timeout=(3, 30), allow_redirects=False)
                    rendered.raise_for_status()
                    data = rendered.content
                    if len(data) > 15_000_000 or not data.startswith(b"\x89PNG\r\n\x1a\n"):
                        raise ApiError(502, "NOT_READY", "ComfyUI sendte ikke et gyldigt billede.")
                    if private:
                        from PIL import Image

                        with Image.open(BytesIO(data), formats=("PNG",)) as preview:
                            clean = preview.convert("RGB")
                            clean.info.clear()
                            plain = BytesIO()
                            clean.save(plain, "PNG")
                            return plain.getvalue()
                    return data
            time.sleep(1)
        raise ApiError(504, "NOT_READY", "Billedet tog for lang tid. Prøv igen.")
    except (requests.RequestException, KeyError, TypeError, ValueError) as exc:
        raise ApiError(503, "NOT_READY", "ComfyUI svarer ikke på PC'en.") from exc
    finally:
        cleanup_error = None
        if private and (finished or not submitted):
            try:
                _remove_private_image_files(temporary_files)
                if finished:
                    receipt = client.post(COMFY + "/history", json={"delete": [prompt_id]}, timeout=(2, 3), allow_redirects=False)
                    receipt.raise_for_status()
            except (ApiError, requests.RequestException) as exc:
                from sweatcaster.lumi_video_files import discard_prompt
                cleanup_error = exc
                discard_prompt(client, _client, COMFY, prompt_id if finished else None, True,
                               lambda _: _remove_private_image_files(temporary_files))
        elif private and submitted:
            discard_image_later(client, _client, COMFY, prompt_id, temporary_files, _remove_private_image_files)
        if submitted:
            try:
                client.post(COMFY + "/free", json={"unload_models": True, "free_memory": True},
                            timeout=(2, 3), allow_redirects=False)
            except requests.RequestException:
                pass
        if owned:
            client.close()
        if cleanup_error is not None:
            raise ApiError(503, "NOT_READY", "Oprydning af private billeder på PC’en kunne ikke bekræftes. Kontrollér ComfyUI-mappen.") from cleanup_error


def video(prompt: str, *, client: requests.Session | None = None, timeout: float = 1200,
          output_id: str | None = None, reference: bytes | None = None, private: bool = False, engine=None) -> bytes:
    """Render a Wan 2.1 clip, then convert ComfyUI's WebM for iPhone playback."""
    from sweatcaster.studio_video_workflows import (
        MODES, LTX_DISTILLED, lumi_distilled_workflow, lumi_reference_workflow, lumi_text_workflow,
    )

    prompt = _message(prompt, limit=1000)
    if engine not in (None, "fast", "quality"):
        raise ApiError(422, "INVALID_INPUT", "Vælg hurtig video eller detaljer.")
    ffmpeg = shutil.which("ffmpeg")
    if ffmpeg is None:
        raise ApiError(503, "NOT_READY", "PC'en mangler FFmpeg til iPhone-video.")
    owned = client is None
    client = client or _client()
    reference_name = None if reference is None else f"fadedai-private-{uuid4().hex}.png"
    discard = private or reference is not None
    if discard and output_id is None:
        output_id = str(uuid4())
    prompt_id = None
    finished = False
    try:
        seed = time.time_ns() % (2**53)
        fast = engine != "quality"
        for node, field, filename in LTX_DISTILLED if fast else ():
            info = client.get(COMFY + "/object_info/" + node, timeout=(3, 15), allow_redirects=False)
            info.raise_for_status()
            choices = info.json().get(node, {}).get("input", {}).get("required", {}).get(field, [[]])[0]
            if not isinstance(choices, list) or filename not in choices:
                fast = False
                break
        if fast or engine == "quality":
            size = None
            if reference is not None:
                from PIL import Image
                with Image.open(BytesIO(reference)) as photo:
                    size = photo.size
            family = "wan22" if engine == "quality" else "ltx"
            mode = next(mode for mode in MODES if mode.id == family + ("-image" if reference_name else "-text"))
            prefix = f"{VIDEO_OUTPUT_FOLDER}/{output_id}" if output_id else VIDEO_OUTPUT_FOLDER
            graph, models = lumi_distilled_workflow(mode, prompt, reference_name, prefix, seed, reference_size=size)
        elif reference_name is not None:
            from PIL import Image
            with Image.open(BytesIO(reference)) as photo:
                graph, models = lumi_reference_workflow(prompt, reference_name, f"{VIDEO_OUTPUT_FOLDER}/{output_id}", seed,
                                                        reference_size=photo.size)
        else:
            prefix = f"{VIDEO_OUTPUT_FOLDER}/{output_id}" if output_id else VIDEO_OUTPUT_FOLDER
            graph, models = lumi_text_workflow(prompt, prefix, seed, VIDEO_MODEL, VIDEO_CLIP, VIDEO_VAE)
        for node, field, filename in models:
            info = client.get(COMFY + "/object_info/" + node, timeout=(3, 15), allow_redirects=False)
            info.raise_for_status()
            choices = info.json()[node]["input"]["required"][field][0]
            if filename not in choices:
                message = ("Wan 2.2 5B eller dens VAE mangler på PC’en. Vælg Hurtig, eller hent kvalitetsmodellen."
                           if engine == "quality" else "Wan VACE 1,3B eller en af dens modelfiler mangler på PC’en."
                           if reference_name else "Lumis videomodel mangler i ComfyUI på PC'en.")
                raise ApiError(503, "NOT_READY", message)
        if reference_name is not None:
            _temp_upload(client, reference_name, reference)
        queued = client.post(COMFY + "/prompt", json={"prompt": graph}, timeout=(3, 20), allow_redirects=False)
        queued.raise_for_status()
        prompt_id = str(queued.json()["prompt_id"])
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            result = client.get(COMFY + "/history/" + prompt_id, timeout=(3, 15), allow_redirects=False)
            result.raise_for_status()
            entry = result.json().get(prompt_id)
            if entry:
                state = entry.get("status", {}).get("status_str")
                finished = state in {"success", "error"}
                if state == "error":
                    raise ApiError(502, "NOT_READY", "ComfyUI kunne ikke lave videoen.")
                output = entry.get("outputs", {}).get("10", {})
                files = output.get("images", []) or output.get("gifs", []) or output.get("videos", [])
                if files:
                    item = files[0]
                    if output_id and (item.get("type") != "output" or item.get("subfolder") != VIDEO_OUTPUT_FOLDER
                                      or not video_filename(output_id).fullmatch(item.get("filename", ""))):
                        raise ApiError(502, "NOT_READY", "Videomotoren sendte en uventet fil.")
                    rendered = client.get(COMFY + "/view", params={"filename": item["filename"],
                        "subfolder": item.get("subfolder", ""), "type": item.get("type", "output")},
                        timeout=(3, 60), allow_redirects=False)
                    rendered.raise_for_status()
                    if len(rendered.content) > 35_000_000 or not rendered.content.startswith(b"\x1a\x45\xdf\xa3"):
                        raise ApiError(502, "NOT_READY", "ComfyUI sendte ikke en gyldig video.")
                    converted = subprocess.run([ffmpeg, "-hide_banner", "-loglevel", "error", "-i", "pipe:0",
                        "-an", "-c:v", "libx264", "-pix_fmt", "yuv420p", "-movflags",
                        "frag_keyframe+empty_moov", "-f", "mp4", "pipe:1"], input=rendered.content,
                        capture_output=True, timeout=120, check=True)
                    if converted.stdout[4:8] != b"ftyp" or len(converted.stdout) > 40_000_000:
                        raise ApiError(502, "NOT_READY", "PC'en kunne ikke gøre videoen klar til iPhone.")
                    return converted.stdout
            time.sleep(3)
        raise ApiError(504, "NOT_READY", "Videoen tog for lang tid. Prøv en kortere idé.")
    except (requests.RequestException, KeyError, TypeError, ValueError, subprocess.SubprocessError) as exc:
        raise ApiError(503, "NOT_READY", "Lumis videomotor svarer ikke på PC'en.") from exc
    finally:
        if reference_name is not None:
            _remove_private_image_files([reference_name], strict=False)
        if discard:
            discard_render(client, _client, COMFY, VIDEO_OUTPUT_FOLDER, output_id, prompt_id, finished)
        try:
            client.post(COMFY + "/free", json={"unload_models": True, "free_memory": True},
                        timeout=(2, 3), allow_redirects=False)
        except requests.RequestException:
            pass
        if owned:
            client.close()


def _remove_owned_video(job_id: str) -> None:
    remove_video_files(VIDEO_OUTPUT_FOLDER, job_id)


def _expire_private_video(job_id: str) -> None:
    with _video_lock:
        _video_jobs.pop(job_id, None)


def _render_video(job_id: str, prompt: str, reference: bytes | None = None, private: bool = False, previous=None, engine=None) -> None:
    try:
        options = {"reference": reference, "private": private} if reference is not None or private else {}
        if engine is not None:
            options["engine"] = engine
        if previous is None:
            payload = video(prompt, output_id=job_id, **options)
        else:
            from sweatcaster.lumi_continuation import continue_clip
            payload = continue_clip(previous, lambda frame: video(prompt, output_id=job_id, reference=frame, private=True,
                **({"engine": engine} if engine is not None else {})))
        result = {"status": "ready", "data": payload, "removable": True}
        if not private:
            result["story_prompt"] = prompt
    except Exception as exc:
        message = str(exc) if isinstance(exc, ApiError) else "Videoen fejlede på PC'en."
        result = {"status": "failed", "message": message}
    with _video_lock:
        if _video_jobs.get(job_id, {}).get("discard"):
            _video_jobs.pop(job_id, None)
            return
        _video_jobs[job_id] = result | {"private": private} | ({"engine": engine} if engine is not None else {})
    if private:
        expiry = Timer(300, _expire_private_video, args=(job_id,))
        expiry.daemon = True
        expiry.start()


def _start_video(prompt: str, reference: bytes | None = None, *, private: bool = False, continue_id=None, engine=None):
    if engine not in (None, "fast", "quality"):
        raise ApiError(422, "INVALID_INPUT", "Vælg hurtig video eller detaljer.")
    with _video_lock:
        if any(job["status"] == "working" for job in _video_jobs.values()):
            raise ApiError(409, "CONFLICT", "Lumi laver allerede en video.")
        source = None
        if continue_id is not None:
            parent = _video_jobs.get(continue_id)
            if not parent or parent.get("private") is not private or parent.get("status") != "ready" or parent.get("discard"):
                raise ApiError(404, "NOT_FOUND", "Videoen er udløbet eller ikke klar. Start en ny fra billedet.")
            source = parent["data"]
            if engine is None:
                engine = parent.get("engine")
        for previous_id, job in tuple(_video_jobs.items()):
            if job.get("private", False) == private and previous_id != continue_id:
                del _video_jobs[previous_id]
        job_id = str(uuid4())
        _video_jobs[job_id] = {"status": "working", "private": private}
    _video_executor.submit(_render_video, job_id, prompt, reference, private, source, **({"engine": engine} if engine is not None else {}))
    return {"id": job_id, "status": "working"}


def _start_reference_video(raw, private):
    try:
        body = json.loads(raw)
    except (ValueError, RecursionError):
        body = None
    if not isinstance(body, dict):
        raise ApiError(422, "INVALID_INPUT", "Videoopgaven kunne ikke læses.")
    prompt = _message(body.get("prompt"), limit=1000)
    reference = normalize_reference(body.get("reference")) if not private or "reference" in body else None
    return _start_video(prompt, reference, private=private, engine=body.get("engine"))


@contextmanager
def _story_db(settings):
    # The paired bridge owns one public Lumi library. Never use a request-provided path.
    root = Path(settings.output_root)
    path = root / "lumi-storyboard.sqlite3"
    if path.is_symlink():
        raise ApiError(409, "NOT_READY", "Ugyldigt storyboardlager.")
    try:
        with closing(sqlite3.connect(path, timeout=5)) as db, db:
            db.execute("PRAGMA secure_delete=ON")
            db.execute("CREATE TABLE IF NOT EXISTS clips (position INTEGER PRIMARY KEY AUTOINCREMENT, "
                       "id TEXT NOT NULL UNIQUE, prompt TEXT NOT NULL, payload BLOB NOT NULL)")
            yield db
    except sqlite3.Error as exc:
        raise ApiError(503, "NOT_READY", "Storyboardet kunne ikke åbnes eller gemmes på PC’en.") from exc


def register_lumi(app: FastAPI, settings, authorize) -> None:
    def paired(request: Request, response: Response):
        authorize(request, settings)
        response.headers["Cache-Control"] = "no-store"

    router = APIRouter(prefix="/api/modules/v1/lumi/{bot_id}",
                       dependencies=[Depends(paired)], include_in_schema=False)

    @router.post("/chat")
    def chat_route(bot_id: str, body: dict = Body(...)):
        _bot(bot_id)
        overrides = {target: body[key] for key, target in (("agentProfile", "agent_profile"), ("modelID", "model_id")) if key in body}
        return {"reply": chat(body.get("message"), body.get("history"), language=body.get("language", "da-DK"), **overrides)}

    @router.post("/scene-chat")
    def scene_chat_route(bot_id: str, body: dict = Body(...)):
        _bot(bot_id)
        overrides = {target: body[key] for key, target in (("agentProfile", "agent_profile"), ("modelID", "model_id")) if key in body}
        return {"reply": chat(body.get("message"), body.get("history"), language=body.get("language", "da-DK"),
                              scene=body.get("scene"), initiative=body.get("initiative", "together"),
                              opening=body.get("opening", False), scene_chat=True, **overrides)}

    @router.post("/image")
    def image_route(bot_id: str, body: dict = Body(...)):
        _bot(bot_id)
        return Response(image(body.get("prompt"), reference=body.get("reference")), media_type="image/png",
                        headers={"Cache-Control": "no-store"})

    @router.post("/private-image")
    @router.post("/private-image-pair")
    def private_image_route(bot_id: str, request: Request, body: dict = Body(...)):
        _bot(bot_id)
        pair = request.url.path.endswith("/private-image-pair")
        if pair != (body.get("secondReference") is not None):
            raise ApiError(422, "INVALID_INPUT", "Vælg to referencebilleder til figurerne.")
        data = image(body.get("prompt"), reference=body.get("reference"), private=True, mask=body.get("mask"),
                     seed=body.get("seed"), strength=body.get("strength"), negative=body.get("negative"),
                     engine=body.get("engine"), second_reference=body.get("secondReference"), pair_mode=body.get("pairMode"))
        return Response(data, media_type="image/png", headers={"Cache-Control": "no-store"})

    @router.post("/private-image-models")
    def private_image_models(bot_id: str):
        _bot(bot_id)
        client = _client()
        try:
            from sweatcaster import lumi_flux
            return lumi_flux.availability(client, COMFY, PONY_MODEL)
        finally:
            client.close()

    @router.post("/video")
    def video_route(bot_id: str, body: dict = Body(...)):
        _bot(bot_id)
        return _start_video(_message(body.get("prompt"), limit=1000), engine=body.get("engine"))

    @router.post("/video-from-image")
    @router.post("/private-video")
    async def reference_video_route(bot_id: str, request: Request):
        _bot(bot_id)
        raw = bytearray()
        async for chunk in request.stream():
            if len(raw) + len(chunk) > MAX_VIDEO_UPLOAD:
                raise ApiError(413, "INVALID_INPUT", "Vælg et referencebillede på højst 1 MB.")
            raw.extend(chunk)
        return await run_in_threadpool(_start_reference_video, raw, request.url.path.endswith("/private-video"))

    @router.post("/video-continue")
    @router.post("/private-video-continue")
    def continue_route(bot_id: str, request: Request, body: dict = Body(...)):
        _bot(bot_id)
        try:
            parent = str(UUID(str(body.get("previous"))))
        except ValueError as exc:
            raise ApiError(422, "INVALID_INPUT", "Vælg den video, der skal fortsætte.") from exc
        return _start_video(_message(body.get("prompt"), limit=1000), private=request.url.path.endswith("/private-video-continue"),
                            continue_id=parent, engine=body.get("engine"))

    @router.put("/storyboard/{job_id}")
    def save_story_clip(bot_id: str, job_id: str):
        _bot(bot_id)
        # Promote a finished public PC job only. No outbound copies or arbitrary uploads.
        with _video_lock:
            job = _video_jobs.get(job_id)
            if (not job or job.get("private") is not False or job.get("status") != "ready"
                    or job.get("discard") or not job.get("story_prompt")):
                raise ApiError(404, "NOT_FOUND", "PC-klippet findes ikke længere.")
            payload, prompt = job["data"], job["story_prompt"]
        if len(payload) > 40_000_000 or payload[4:8] != b"ftyp":
            raise ApiError(422, "INVALID_INPUT", "PC-klippet kunne ikke kontrolleres.")
        with _story_db(settings) as db:
            db.execute("BEGIN IMMEDIATE")
            if not db.execute("SELECT 1 FROM clips WHERE id = ?", (job_id,)).fetchone():
                count, used = db.execute("SELECT count(*), coalesce(sum(length(payload)),0) FROM clips").fetchone()
                if count >= 200 or used + len(payload) > 2_000_000_000:
                    raise ApiError(409, "NOT_READY", "Frigør plads i PC-storyboardet.")
                db.execute("INSERT INTO clips(id,prompt,payload) VALUES(?,?,?)", (job_id, prompt, payload))
        return {"ok": True}

    @router.get("/storyboard")
    def list_story_clips(bot_id: str):
        _bot(bot_id)
        with _story_db(settings) as db:
            return {"clips": [{"id": uid, "prompt": prompt} for uid, prompt in
                              db.execute("SELECT id,prompt FROM clips ORDER BY position")]}

    @router.get("/storyboard/{job_id}/file")
    def story_file(bot_id: str, job_id: str):
        _bot(bot_id)
        with _story_db(settings) as db:
            row = db.execute("SELECT payload FROM clips WHERE id = ?", (job_id,)).fetchone()
        if not row:
            raise ApiError(404, "NOT_FOUND", "PC-klippet findes ikke længere.")
        return Response(row[0], media_type="video/mp4", headers={"Cache-Control": "no-store"})

    @router.put("/storyboard/{job_id}/remove")
    def remove_story_clip(bot_id: str, job_id: str):
        _bot(bot_id)
        with _story_db(settings) as db:
            db.execute("DELETE FROM clips WHERE id = ?", (job_id,))
        return {"ok": True}

    @router.get("/video/{job_id}")
    def video_status(bot_id: str, job_id: str):
        _bot(bot_id)
        with _video_lock:
            job = _video_jobs.get(job_id)
            if job is None or job.get("discard"):
                raise ApiError(404, "NOT_FOUND", "Videojobbet findes ikke.")
            return {key: value for key, value in job.items() if key not in {"data", "private", "story_prompt"}} | {"id": job_id}

    @router.get("/video/{job_id}/file")
    def video_file(bot_id: str, job_id: str):
        _bot(bot_id)
        with _video_lock:
            job = _video_jobs.get(job_id)
            if job is None or job["status"] != "ready":
                raise ApiError(404, "NOT_FOUND", "Videoen er ikke klar.")
            payload = job["data"]
        return Response(payload, media_type="video/mp4", headers={"Cache-Control": "no-store"})

    @router.put("/video/{job_id}/remove")
    def remove_video(bot_id: str, job_id: str):
        _bot(bot_id)
        try:
            valid = str(UUID(job_id)) == job_id
        except (ValueError, TypeError):
            valid = False
        if not valid:
            raise ApiError(422, "INVALID_INPUT", "Ugyldigt videojob.")
        with _video_lock:
            job = _video_jobs.get(job_id)
            if job is not None and job["status"] == "working":
                if job.get("private"):
                    job["discard"] = True
                    return {"ok": True}
                raise ApiError(409, "NOT_READY", "Vent til videojobbet er afsluttet.")
            _remove_owned_video(job_id)
            _video_jobs.pop(job_id, None)
        return {"ok": True}

    app.include_router(router)
