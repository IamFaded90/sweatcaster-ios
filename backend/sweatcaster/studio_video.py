"""Paired PC API for short Creative Studio videos from installed ComfyUI models."""

from __future__ import annotations

import json
import os
import re
import shutil
import sqlite3
import stat
import subprocess
import time
from contextlib import closing, contextmanager
from dataclasses import dataclass, replace
from functools import lru_cache
from hashlib import sha256
from io import BytesIO
from pathlib import Path
from struct import unpack_from
from threading import Lock, Thread
import base64
from uuid import UUID

import requests
from fastapi import APIRouter, Depends, Request, Response
from starlette.concurrency import run_in_threadpool

from sweatcaster.dto import ApiError
from sweatcaster.lumi_companion import normalize_reference
from sweatcaster.studio_video_workflows import MODES, MODE_FALLBACKS, sampler_profile, studio_dimensions, workflow

COMFY = "http://127.0.0.1:8188"
ANIMATION_COMFY = "http://127.0.0.1:8190"
ANIMATION_PREFIX = "8190:"
ANIMATION_MODE = next(mode for mode in MODES if mode.id == "animatediff")
ANIMATION_FP16 = replace(ANIMATION_MODE, models=ANIMATION_MODE.models[:-1] + (
    ("ADE_AnimateDiffLoaderGen1", "model_name", "mm_sd_v15_v2.fp16.safetensors"),
))
FOLDER = "FadedAI_Studio"
MAX_BODY = 2_680_000
MAX_VIDEO = 40_000_000
JOB_TIMEOUT = 2_700
JOB_RECEIPT_GRACE = 120
LTX_PREVIEW_FRAMES = 49
LIVE_NODE_STAGES = {
    **dict.fromkeys(("CheckpointLoaderSimple", "CLIPLoader", "UNETLoader", "VAELoader", "CLIPVisionLoader",
                     "ADE_AnimateDiffLoaderGen1"), "loading"),
    **dict.fromkeys(("positive", "negative", "reference", "frames", "encode", "resize", "latent", "photo-0",
                     "photo-1", "fit-0", "fit-1", "anchor-0", "anchor-1", "clip-vision-0", "clip-vision-1"),
                    "conditioning"),
    "sample": "sampling", "decode": "decoding", "video": "encoding", "save": "encoding",
}
LIVE_STAGE_MESSAGES = {
    "loading": "PC’en indlæser videomodellen. Første gang kan tage ekstra tid.",
    "conditioning": "PC’en gør beskrivelsen og eventuelle referencebilleder klar.",
    "sampling": "PC’en skaber videobillederne. Første trin kan tage længere tid.",
    "decoding": "PC’en gør de genererede billeder klar til afspilning.",
    "encoding": "PC’en gemmer resultatet som MP4.",
}


@dataclass(frozen=True)
class LiveProgress:
    stage: str
    step: int | None = None
    steps: int | None = None


@dataclass(frozen=True)
class JobResult:
    state: str
    phase: str
    message: str | None = None
    name: str | None = None
    seconds: float | None = None
    progress: LiveProgress | None = None

    def payload(self, job):
        value = {"id": job["id"], "mode": job["mode"], "createdAt": job["created"], "state": self.state,
                 "phase": self.phase, "message": self.message, "seconds": self.seconds}
        if self.progress:
            value.update(stage=self.progress.stage, step=self.progress.step, steps=self.progress.steps)
        return value


def _unavailable(message):
    return ApiError(503, "NOT_READY", message)


def _id(value):
    try:
        if str(UUID(value)) == value:
            return value
    except (ValueError, AttributeError, TypeError):
        pass
    raise ApiError(422, "INVALID_INPUT", "Ugyldigt videojob.")


@contextmanager
def _comfy():
    with requests.Session() as session:
        session.trust_env = False
        try:
            yield session
        except (requests.RequestException, ValueError, TypeError, KeyError, AttributeError) as exc:
            raise _unavailable("ComfyUI kunne ikke svare på PC’en. Kontrollér, at det kører.") from exc


def _json(session, method, path, *, base=None, limit=400_000, **kwargs):
    with session.request(method, (base or COMFY) + path, timeout=(2, 10), allow_redirects=False,
                         stream=True, **kwargs) as response:
        if response.status_code != 200:
            if response.status_code == 400 and path == "/prompt":
                raise ApiError(502, "STUDIO_RECIPE_REJECTED", "ComfyUI afviste opskriften. Opdatér modellerne på PC’en.")
            raise _unavailable("Videomotoren på PC’en svarede ikke som forventet.")
        payload = json.loads(_read(response, limit))
        if not isinstance(payload, dict):
            raise _unavailable("Videomotoren på PC’en gav et svar, FadedAI ikke kunne læse.")
        return payload


def _read(response, limit):
    data = bytearray()
    for chunk in response.iter_content(65_536):
        data.extend(chunk)
        if len(data) > limit:
            raise ApiError(502, "NOT_READY", "ComfyUI sendte en fil, der er for stor.")
    return data


def _choices(field):
    if not isinstance(field, list) or not field:
        return ()
    if isinstance(field[0], list):
        return field[0]
    if len(field) > 1 and isinstance(field[1], dict):
        options = field[1].get("options")
        if isinstance(options, list):
            return options
    return ()


def _capabilities(session, *, base=None, modes=MODES):
    schemas = {}

    def schema(node):
        if node not in schemas:
            schemas[node] = _json(session, "GET", f"/object_info/{node}", base=base).get(node, {})
        return schemas[node]

    def requirements(mode):
        missing = []
        graph = workflow(mode, "Prøve", ["example.png"] * mode.photos, "probe", 1, studio=True)
        for kind in sorted({entry["class_type"] for entry in graph.values()}):
            if not schema(kind):
                missing.append(kind)
        for node, field, filename in mode.models:
            required = schema(node).get("input", {}).get("required", {})
            if schema(node) and filename not in _choices(required.get(field)):
                missing.append(filename)
        return missing

    if not schema("SaveVideo"):
        return {}, "", {}
    export = _export_kind(schema("SaveVideo").get("input", {}).get("required", {}).get("format", []))
    available, selected = {}, {}
    for mode in modes:
        missing = requirements(mode)
        fallback = MODE_FALLBACKS.get(mode.id)
        if missing and fallback is not None:
            fallback_missing = requirements(fallback)
            if len(fallback_missing) <= len(missing):
                mode, missing = fallback, fallback_missing
        available[mode.id] = missing
        selected[mode.id] = mode
    return available, export, selected


def _export_kind(format_field):
    if not format_field or not isinstance(format_field[0], str) or "DYNAMIC" not in format_field[0]:
        return "legacy"
    field = format_field
    for key, child in (("mp4", "codec"), ("h264", "encoding"), ("re-encode", "crf")):
        options = field[1].get("options", []) if len(field) > 1 and isinstance(field[1], dict) else []
        option = next((item for item in options if isinstance(item, dict) and item.get("key") == key), {})
        inputs = option.get("inputs", {})
        field = inputs.get("required", {}).get(child) or inputs.get("optional", {}).get(child)
        if not field:
            return "dynamic"
    return "quality"


def _animation_backend(session):
    try:
        for mode in (ANIMATION_FP16, ANIMATION_MODE):
            available, modern, _ = _capabilities(session, base=ANIMATION_COMFY, modes=(mode,))
            if available.get(mode.id) == []:
                return mode, modern
    except (ApiError, requests.RequestException):
        pass
    return None, ""


def _provider_target(provider):
    if provider.startswith(ANIMATION_PREFIX):
        return ANIMATION_COMFY, _id(provider.removeprefix(ANIMATION_PREFIX))
    return COMFY, _id(provider)


def _failure_message(status):
    # Classify provider errors without showing its private paths, prompt, or stack trace.
    for event in status.get("messages") or []:
        if not isinstance(event, list) or len(event) != 2 or not isinstance(event[1], dict):
            continue
        name, detail = event
        if name == "execution_interrupted":
            return "Videomotoren stoppede jobbet på PC’en. Du kan starte en ny video."
        if name == "execution_error":
            description = " ".join(str(detail.get(key, ""))[:512] for key in ("exception_type", "exception_message")).lower()
            if any(reason in description for reason in ("out of memory", "outofmemory", "not enough memory", "not enough vram")):
                return "Videomotoren løb tør for hukommelse på PC’en. Vælg Hurtig video, eller frigør GPU-hukommelse."
            if detail.get("node_id") in ("save", "video"):
                return "PC’en lavede billederne, men kunne ikke gemme MP4-filen. Tjek diskplads og ComfyUI."
    return "Videomotoren stoppede med en fejl. Se ComfyUI på PC’en for detaljer."


def _queue_status(session, base, provider, job_id):
    try:
        queue = _json(session, "GET", "/queue", base=base, limit=500_000)
    except (ApiError, requests.RequestException, ValueError):
        return None, None
    if not all(isinstance(queue.get(key), list) for key in ("queue_running", "queue_pending")):
        return None, None
    prefix = f"{FOLDER}/{job_id}"
    for key, phase in (("queue_running", "rendering"), ("queue_pending", "queued")):
        for item in queue.get(key) or []:
            if not isinstance(item, list) or len(item) < 2:
                continue
            if item[1] == provider:
                return phase, provider
            if len(item) > 2 and isinstance(item[2], dict):
                save = item[2].get("save")
                inputs = save.get("inputs") if isinstance(save, dict) else None
                if (isinstance(inputs, dict) and save.get("class_type") == "SaveVideo"
                        and inputs.get("filename_prefix") == prefix):
                    try:
                        return phase, _id(item[1])
                    except ApiError:
                        continue
    return "missing", None


def _progress_message(message, provider):
    if not isinstance(message, str):
        return None  # The Studio never displays latent preview images.
    try:
        event = json.loads(message)
    except ValueError:
        return None
    data = event.get("data") if isinstance(event, dict) else None
    if not isinstance(data, dict):
        return None
    kind, prompt_id, node = event.get("type"), data.get("prompt_id"), data.get("node")
    stage = LIVE_NODE_STAGES.get(node) if isinstance(node, str) else None
    if not stage:
        return None
    # Older ComfyUI versions send the current node without a prompt ID on a
    # reconnect. This event is scoped by ComfyUI to the matching client ID.
    if kind == "executing" and (prompt_id is None or prompt_id == provider):
        return LiveProgress(stage)
    if kind == "progress" and prompt_id == provider and stage == "sampling":
        step, steps = data.get("value"), data.get("max")
        if type(step) is int and type(steps) is int and 0 <= step <= steps <= 200 and steps > 0:
            return LiveProgress(stage, step, steps)
    return None


def _read_live_progress(base, provider, job_id):
    try:
        from websockets.exceptions import WebSocketException
        from websockets.sync.client import connect
    except ImportError:
        return None  # Queue and history status still support older PC installations.
    latest = None
    try:
        url = f"{base.replace('http://', 'ws://', 1)}/ws?clientId={job_id}"
        with connect(url, open_timeout=0.4, close_timeout=0.05, max_size=65_536,
                     proxy=None, compression=None) as socket:
            deadline = time.monotonic() + 0.3
            while (remaining := deadline - time.monotonic()) > 0:
                result = _progress_message(socket.recv(timeout=remaining), provider)
                if result:
                    latest = result
                    if latest.stage != "sampling" or latest.step is not None:
                        break
    except (OSError, WebSocketException, TypeError):
        # A timed-out/missing optional socket doesn't change the REST job state.
        pass
    return latest


def _output_name(entry, job_id):
    outputs = entry.get("outputs") or {}
    export = outputs.get("save") or {}
    for item in export.get("images") or []:
        if not isinstance(item, dict):
            continue
        name = item.get("filename")
        if (item.get("type") == "output" and item.get("subfolder") == FOLDER
                and isinstance(name, str) and re.fullmatch(re.escape(job_id) + r"_[0-9]{5}_[.]mp4", name)):
            return name
    return None


def _mp4_boxes(data, start, end):
    while start + 8 <= end:
        size, kind = unpack_from(">I4s", data, start)
        header = 8
        if size == 1 and start + 16 <= end:
            size, = unpack_from(">Q", data, start + 8)
            header = 16
        elif size == 0:
            size = end - start
        if size < header or start + size > end:
            return
        yield kind, start + header, start + size
        start += size


def _mp4_duration(data):
    top = {kind: (start, end) for kind, start, end in _mp4_boxes(data, 0, len(data))}
    media_start, media_end = top.get(b"mdat", (0, 0))
    if b"ftyp" not in top or b"moov" not in top or media_start >= media_end:
        return None
    for kind, start, end in _mp4_boxes(data, *top[b"moov"]):
        if kind != b"trak":
            continue
        for kind, start, end in _mp4_boxes(data, start, end):
            if kind != b"mdia":
                continue
            fields = {kind: (start, end) for kind, start, end in _mp4_boxes(data, start, end)}
            handler_start, handler_end = fields.get(b"hdlr", (0, 0))
            if handler_end - handler_start < 12 or data[handler_start + 8:handler_start + 12] != b"vide":
                continue
            start, end = fields.get(b"mdhd", (0, 0))
            if end - start >= 32 and data[start] == 1:
                timescale, duration = unpack_from(">IQ", data, start + 20)
            elif end - start >= 20 and data[start] == 0:
                timescale, duration = unpack_from(">II", data, start + 12)
            else:
                continue
            if timescale and 0 < duration / timescale <= 60:
                return round(duration / timescale, 3)
    return None


def _trailing_freeze(log, seconds):
    start = None
    for event, timestamp in re.findall(rb"lavfi\.freezedetect\.freeze_(start|end):\s+(-?\d+(?:\.\d+)?)", log):
        start = max(0.0, float(timestamp)) if event == b"start" else None
    if start is not None and seconds - start >= 0.6:
        return seconds - start
    return None


@lru_cache(maxsize=32)
def _video_motion_note(path, seconds, file_version):
    # The file version invalidates the cached check if the clip is replaced.
    ffmpeg = shutil.which("ffmpeg")
    if ffmpeg is None or not 0.6 < seconds <= 12:
        return None
    try:
        result = subprocess.run(
            [ffmpeg, "-v", "info", "-hide_banner", "-nostdin", "-threads", "1", "-filter_threads", "1",
             "-protocol_whitelist", "file,pipe", "-i", str(path), "-t", "12", "-an", "-sn", "-dn",
             "-vf", "freezedetect=n=-55dB:d=0.6", "-f", "null", "-"],
            stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, timeout=5,
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
        )
    except (OSError, subprocess.TimeoutExpired):
        return None
    if result.returncode == 0:
        still_seconds = _trailing_freeze(result.stderr, seconds)
        if still_seconds is not None:
            duration = f"{still_seconds:.1f}".replace(".", ",")
            return f"Der er meget lidt bevægelse i klippets sidste {duration} sek. Se slutningen i forhåndsvisningen."
    return None


class StudioVideos:
    def __init__(self, path):
        self.path = path
        self.lock = Lock()
        self.live_lock = Lock()
        self.wan_dir = path.parent / "studio-wan"
        with self.database() as db:
            db.execute("UPDATE studio_jobs SET state='failed' WHERE provider='wangp' AND state='submitted'")

    @contextmanager
    def database(self):
        with closing(sqlite3.connect(self.path)) as db, db:
            db.row_factory = sqlite3.Row
            db.execute("""CREATE TABLE IF NOT EXISTS studio_jobs (
                id TEXT PRIMARY KEY, mode TEXT NOT NULL, digest TEXT NOT NULL, provider TEXT NOT NULL,
                state TEXT NOT NULL, created REAL NOT NULL
            )""")
            db.execute("""CREATE TABLE IF NOT EXISTS studio_sampling (
                id TEXT PRIMARY KEY, seed INTEGER NOT NULL, steps INTEGER NOT NULL, cfg REAL NOT NULL
            )""")
            yield db

    def catalog(self):
        selected = {}
        try:
            with _comfy() as session:
                available, _, selected = _capabilities(session)
                if available.get(ANIMATION_MODE.id) and _animation_backend(session)[0] is not None:
                    available[ANIMATION_MODE.id] = []
            if not available:
                message = "Opdatér ComfyUI med videostøtte på PC’en."
            elif all(available.values()):
                message = "PC’en svarer. Se under den valgte model, hvad der mangler, før du kan lave video."
            else:
                message = None
        except ApiError as exc:
            available, message = {}, str(exc)
        with self.database() as db:
            previous = db.execute("SELECT id FROM studio_jobs WHERE state != 'deleted' AND provider != 'wangp' ORDER BY created DESC LIMIT 1").fetchone()
        return {
            "customAspect": True,
            "modes": [self._mode_summary(mode, available, selected) for mode in MODES],
            "lastJob": previous["id"] if previous else None,
            "message": message,
        }

    @staticmethod
    def _mode_summary(mode, available, selected):
        resolved = selected.get(mode.id, mode)
        ready = mode.id in available and not available[mode.id]
        return {"id": mode.id, "title": resolved.title, "photos": mode.photos, "ready": ready,
                "missing": available.get(mode.id, []), "quickPreview": ready and resolved.distilled,
                "sampling": sampler_profile(resolved) if ready else None}

    def _job(self, job_id):
        with self.database() as db:
            job = db.execute("SELECT * FROM studio_jobs WHERE id = ?", (_id(job_id),)).fetchone()
        if job is None or job["state"] == "deleted":
            raise ApiError(404, "NOT_FOUND", "Videojobbet blev ikke fundet på PC’en.")
        return job

    def _set_state(self, job_id, state, provider=None):
        with self.database() as db:
            db.execute("UPDATE studio_jobs SET state = ?, provider = COALESCE(?, provider) WHERE id = ? AND state != 'deleted'",
                       (state, provider, job_id))

    def cancel(self, job_id):
        # Never use /interrupt: on a shared installation it can stop someone else's work.
        with self.lock:
            job = self._job(job_id)
            if job["state"] == "cancelled":
                return self.status(job_id)
            if job["provider"] == "wangp":
                from sweatcaster.song_routes import cancel_profile
                cancel_profile(job_id)
                self._set_state(job_id, "cancelled")
                return self.status(job_id)
            base, provider = _provider_target(job["provider"])
            with _comfy() as session:
                phase, actual = _queue_status(session, base, provider, job_id)
                if phase not in ("queued", "rendering") or not actual:
                    raise ApiError(409, "NOT_RUNNING", "Jobbet kører ikke længere, eller køen svarer ikke.")
                result = _json(session, "POST", "/api/jobs/" + _id(actual) + "/cancel", base=base, json={})
                if result.get("cancelled") is not True:
                    raise ApiError(409, "NOT_RUNNING", "PC’en bekræftede ikke stop.")
                self._set_state(job_id, "stopping", (ANIMATION_PREFIX if base == ANIMATION_COMFY else "") + actual)
            return self.status(job_id)

    def history(self):
        with self.database() as db:
            rows = db.execute("SELECT * FROM studio_jobs WHERE state != 'deleted' ORDER BY created DESC LIMIT 100").fetchall()
        jobs = []
        # Older Comfy jobs can only have finished: submit permits one active job at a time.
        newest_comfy = True
        for row in rows:
            if row["provider"] == "wangp":
                jobs.append(self.status(row["id"]))
                continue
            if newest_comfy:
                newest_comfy = False
                try:
                    jobs.append(self.status(row["id"]))
                    continue
                except (ApiError, requests.RequestException):
                    pass
            if row["state"] in ("failed", "cancelled"):
                continue
            if self._local_result(row):
                jobs.append(JobResult("ready", "complete").payload(row))
        return {"jobs": jobs}

    def _local_result(self, job):
        try:
            if job["provider"] == "wangp":
                directory = self.wan_dir
                file = directory / (_id(job["id"]) + ".mp4")
            else:
                directory = _output_directory(_provider_target(job["provider"])[0])
                file = next(item for item in directory.glob(_id(job["id"]) + "_*.mp4")
                            if re.fullmatch(re.escape(job["id"]) + r"_[0-9]{5}_[.]mp4", item.name))
            if file.resolve() == file.absolute() and file.is_file() and 32 < file.stat().st_size <= MAX_VIDEO:
                return file
        except (ApiError, OSError, StopIteration):
            pass
        return None

    def submit_wan(self, job_id, body):
        from sweatcaster.song_routes import available_profiles
        job_id = _id(job_id)
        name = body.get("model")
        prompt = body.get("prompt")
        if (not isinstance(name, str) or not name.startswith(("t2v_", "ti2v_")) or
                not isinstance(prompt, str) or not 1 <= len(prompt.strip()) <= 1500 or "\x00" in prompt
                or body.get("frames", "33") not in ("17", "33")):
            raise ApiError(422, "INVALID_INPUT", "Kontrollér model, længde og beskrivelse.")
        payload = {"model": name, "prompt": prompt, "frames": body.get("frames", "33")}
        digest = sha256(json.dumps(payload).encode()).hexdigest()
        with self.lock:
            with self.database() as db:
                known = db.execute("SELECT * FROM studio_jobs WHERE id=?", (job_id,)).fetchone()
                if known:
                    if known["provider"] != "wangp" or known["digest"] != digest:
                        raise ApiError(409, "REQUEST_REUSED", "Jobnummeret er i brug.")
                    return self.status(job_id)
                if name not in available_profiles():
                    raise _unavailable("WanGP-modellen er ikke klar.")
                if db.execute("SELECT 1 FROM studio_jobs WHERE provider='wangp' AND state='submitted'").fetchone():
                    raise ApiError(409, "BUSY", "WanGP arbejder allerede.")
                db.execute("INSERT INTO studio_jobs VALUES (?,?,?,'wangp','submitted',?)", (job_id, name, digest, time.time()))
            Thread(target=self._run_wan, args=(job_id, payload), daemon=True).start()
        return self.status(job_id)

    def _run_wan(self, job_id, payload):
        from sweatcaster.song_routes import render_profile
        tmp = self.wan_dir / (job_id + ".tmp")
        try:
            result = render_profile(job_id, payload)
            data = base64.b64decode(result["data"], validate=True)
            if result["ext"] != "mp4" or len(data) > MAX_VIDEO or not _mp4_duration(data):
                raise ValueError("Invalid WanGP video")
            self.wan_dir.mkdir(exist_ok=True)
            if self.wan_dir.resolve() != self.wan_dir.absolute():
                raise OSError("Unexpected WanGP folder")
            with tmp.open("xb") as stream:
                stream.write(data)
            tmp.replace(tmp.with_suffix(".mp4"))
            self._set_state(job_id, "ready")
        except Exception as exc:
            self._set_state(job_id, "cancelled" if getattr(exc, "code", None) == "CANCELLED" else "failed")
        finally:
            if self.wan_dir.resolve() == self.wan_dir.absolute():
                tmp.unlink(missing_ok=True)

    def _result(self, session, job, *, inspect_output=False):
        if job["state"] == "cancelled":
            return JobResult("failed", "cancelled", "Videoen er annulleret.")
        if job["provider"] == "wangp":
            if job["state"] == "submitted":
                return JobResult("working", "rendering", "WanGP laver videoen på PC’en.")
            if job["state"] == "ready" and self._local_result(job):
                return JobResult("ready", "complete")
            return JobResult("failed", "failed", "WanGP leverede ikke et tilgængeligt videoklip.")
        if job["state"] == "failed":
            return JobResult("failed", "failed", "ComfyUI afviste opskriften. Tjek den valgte model på PC’en.")
        base, provider = _provider_target(job["provider"])
        payload = _json(session, "GET", "/history/" + provider, base=base, limit=500_000)
        entry = payload.get(provider) or {}
        status = entry.get("status") or {}
        state = status.get("status_str")
        if state == "error" and job["state"] == "stopping" and any(
                isinstance(event, list) and event and event[0] == "execution_interrupted" for event in status.get("messages") or []):
            self._set_state(job["id"], "cancelled")
            return JobResult("failed", "cancelled", "Videoen er annulleret.")
        if state == "error":
            return JobResult("failed", "failed", _failure_message(status))
        name = _output_name(entry, job["id"])
        if name and inspect_output:
            try:
                path = _output_directory(base) / name
                if path.resolve() == path and path.is_file():
                    with path.open("rb") as video:
                        file_info = os.fstat(video.fileno())
                        data = video.read(MAX_VIDEO + 1)
                    if len(data) > MAX_VIDEO:
                        return JobResult("failed", "failed", "Den gemte video overskrider grænsen for overførsel til iPhone.")
                    seconds = _mp4_duration(data)
                    if seconds is None:
                        return JobResult("failed", "failed", "Den gemte MP4-fil mangler et læsbart videospor. Prøv igen på PC’en.")
                    message = _video_motion_note(path, seconds, (file_info.st_mtime_ns, file_info.st_size))
                    return JobResult("ready", "complete", message, name=name, seconds=seconds)
            except (OSError, ApiError):
                pass  # Some installations can serve only through ComfyUI's view endpoint.
        if name:
            return JobResult("ready", "complete", name=name)
        if state == "success":
            return JobResult("failed", "failed", "ComfyUI afsluttede jobbet uden at gemme en åbnebar MP4-fil.")
        phase, actual_provider = _queue_status(session, base, provider, job["id"])
        if job["state"] == "stopping":
            if phase == "missing":
                self._set_state(job["id"], "cancelled")
                return JobResult("failed", "cancelled", "Videoen er annulleret.")
            return JobResult("working", "stopping", "Venter på, at PC’en stopper videoen.")
        if actual_provider:
            if actual_provider != provider:
                prefix = ANIMATION_PREFIX if base == ANIMATION_COMFY else ""
                self._set_state(job["id"], "submitted", prefix + actual_provider)
            if phase == "rendering" and inspect_output and self.live_lock.acquire(blocking=False):
                try:
                    progress = _read_live_progress(base, actual_provider, job["id"])
                finally:
                    self.live_lock.release()
                if progress:
                    return JobResult("working", phase, LIVE_STAGE_MESSAGES[progress.stage], progress=progress)
            return JobResult("working", phase)
        elapsed = time.time() - job["created"]
        if phase == "missing" and (
            (job["state"] == "submitting" and elapsed > JOB_RECEIPT_GRACE) or elapsed > JOB_TIMEOUT
        ):
            return JobResult("failed", "failed", "ComfyUI kunne ikke længere finde dette job. Du kan starte en ny video.")
        return JobResult("working", "preparing", "Venter på status fra ComfyUI på PC’en.")

    def status(self, job_id):
        job = self._job(job_id)
        with _comfy() as session:
            result = self._result(session, job, inspect_output=True)
        payload = result.payload(job)
        with self.database() as db:
            sampling = db.execute("SELECT seed, steps AS renderSteps, cfg FROM studio_sampling WHERE id=?", (job_id,)).fetchone()
        if sampling:
            payload.update(dict(sampling))
        return payload

    def submit(self, body):
        if not isinstance(body, dict):
            raise ApiError(422, "INVALID_INPUT", "Vælg en beskrivelse og en videomodel.")
        job_id = _id(body.get("id"))
        prompt = body.get("prompt")
        mode = next((mode for mode in MODES if mode.id == body.get("mode")), None)
        photos = body.get("photos")
        preview = body.get("preview", False)
        if (mode is None or not isinstance(prompt, str) or not 1 <= len(prompt.strip()) <= 1_000
                or not isinstance(photos, list) or len(photos) != mode.photos or not isinstance(preview, bool)):
            raise ApiError(422, "INVALID_INPUT", "Skriv op til 1.000 tegn, og vælg billeder til den valgte model.")
        seed, steps, cfg = (body.get(key) for key in ("seed", "steps", "cfg"))
        if ((seed is not None and (type(seed) is not int or not 0 <= seed < 2**53))
                or (steps is not None and (type(steps) is not int or not 1 <= steps <= 40))
                or (cfg is not None and (type(cfg) not in (int, float) or not 1 <= cfg <= 12))):
            raise ApiError(422, "INVALID_INPUT", "Tjek seed, antal trin (1–40) og CFG (1–12).")
        if cfg is not None:
            cfg = float(cfg)
        aspect = body.get("aspect", "auto")
        if aspect not in ("auto", "portrait", "square", "wide"):
            raise ApiError(422, "INVALID_INPUT", "Ukendt billedformat.")
        if preview and not mode.distilled:
            raise ApiError(422, "INVALID_INPUT", "Den valgte videomodel tilbyder ikke hurtig prøve.")
        photos = [normalize_reference(photo) for photo in photos]
        request = [mode.id, prompt.strip(), [sha256(photo).hexdigest() for photo in photos]]
        if preview:
            request.append("preview")
        if aspect != "auto":
            request.append(aspect)
        if any(value is not None for value in (seed, steps, cfg)):
            request.append([seed, steps, cfg])
        digest = sha256(json.dumps(request).encode()).hexdigest()
        with self.lock, _comfy() as session:
            with self.database() as db:
                existing = db.execute("SELECT * FROM studio_jobs WHERE id = ?", (job_id,)).fetchone()
                latest = db.execute("SELECT * FROM studio_jobs WHERE state != 'deleted' AND provider != 'wangp' ORDER BY created DESC LIMIT 1").fetchone()
            if existing is not None:
                if existing["state"] == "deleted":
                    raise ApiError(404, "NOT_FOUND", "Videojobbet er slettet.")
                if existing["digest"] != digest:
                    raise ApiError(409, "REQUEST_REUSED", "Jobbet har allerede en anden beskrivelse.")
                return self._result(session, existing).payload(existing)
            if latest is not None and self._result(session, latest).state == "working":
                raise ApiError(409, "NOT_READY", "Vent på den video, der allerede kører på PC’en.")
            available, export, selected = _capabilities(session, modes=(mode,))
            mode = selected.get(mode.id, mode)
            base = COMFY
            prefix = ""
            if mode.id == ANIMATION_MODE.id and available.get(mode.id):
                animation, animation_export = _animation_backend(session)
                if animation is not None:
                    mode, export = animation, animation_export
                    available[mode.id] = []
                    base, prefix = ANIMATION_COMFY, ANIMATION_PREFIX
            if mode.id not in available or available[mode.id]:
                raise _unavailable("Den valgte videomodel eller ComfyUI-udvidelse mangler på PC’en.")
            if preview and not mode.distilled:
                raise _unavailable("Den installerede LTX-model laver allerede korte klip. Slå hurtig prøve fra, og prøv igen.")
            sampling = sampler_profile(mode)
            if not sampling["adjustable"] and (steps is not None or cfg is not None):
                raise ApiError(422, "INVALID_INPUT", "Den installerede model bruger faste trin og CFG. Opdatér modellen.")
            if seed is None:
                seed = UUID(job_id).int % (2**53)
            stills = [self._upload(session, job_id, index, photo, base=base) for index, photo in enumerate(photos)]
            dimensions = None
            if photos:
                from PIL import Image
                with Image.open(BytesIO(photos[0])) as photo:
                    dimensions = studio_dimensions(mode, *photo.size)
            if aspect != "auto":
                dimensions = studio_dimensions(mode, *{"portrait": (9, 16), "square": (1, 1), "wide": (16, 9)}[aspect])
            graph = workflow(mode, prompt.strip(), stills, job_id, seed,
                             sampling_steps=steps, sampling_cfg=cfg,
                             dimensions=dimensions, frame_count=LTX_PREVIEW_FRAMES if preview else None, studio=True)
            output = graph["save"]["inputs"]
            if export == "legacy":
                output["codec"] = output.pop("format.codec")
            elif export == "quality":
                output["format.codec.encoding"] = "re-encode"
                output["format.codec.encoding.crf"] = 15 if mode.hybrid else 18
            created = time.time()
            with self.database() as db:
                db.execute("INSERT INTO studio_jobs VALUES (?, ?, ?, ?, 'submitting', ?)",
                           (job_id, mode.id, digest, prefix + job_id, created))
                db.execute("INSERT INTO studio_sampling VALUES (?,?,?,?)",
                           (job_id, seed, steps or sampling["steps"], cfg or sampling["cfg"]))
            try:
                result = _json(session, "POST", "/prompt", base=base, json={
                    "prompt": graph, "prompt_id": job_id, "client_id": job_id,
                    "extra_data": {"preview_method": "none"},
                })
            except ApiError as exc:
                if exc.code == "STUDIO_RECIPE_REJECTED":
                    self._set_state(job_id, "failed")
                raise
            provider = _id(result.get("prompt_id"))
            self._set_state(job_id, "submitted", prefix + provider)
            return JobResult("working", "queued").payload({"id": job_id, "mode": mode.id, "created": created})

    def _upload(self, session, job_id, index, photo, *, base=None):
        name = f"{job_id}-{index}.png"
        uploaded = _json(session, "POST", "/upload/image", base=base, data={"type": "temp", "subfolder": FOLDER},
                         files={"image": (name, photo, "image/png")})
        if uploaded.get("name") != name or uploaded.get("subfolder") != FOLDER or uploaded.get("type") != "temp":
            raise _unavailable("PC’en kunne ikke gemme det valgte billede midlertidigt.")
        return f"{FOLDER}/{name} [temp]"

    def file(self, job_id):
        job = self._job(job_id)
        local = self._local_result(job)
        if local and job["state"] not in ("failed", "cancelled", "stopping"):
            with local.open("rb") as stream:
                data = stream.read(MAX_VIDEO + 1)
            if len(data) <= MAX_VIDEO and _mp4_duration(data):
                return data
        if job["provider"] == "wangp":
            raise ApiError(404, "NOT_FOUND", "WanGP-klippet er ikke klar.")
        with _comfy() as session:
            result = self._result(session, job)
            if result.state != "ready":
                raise ApiError(404, "NOT_FOUND", result.message or "Videoen er endnu ikke klar.")
            base, _ = _provider_target(job["provider"])
            with session.get(base + "/view", params={"filename": result.name, "type": "output", "subfolder": FOLDER},
                             timeout=(2, 40), allow_redirects=False, stream=True) as response:
                if response.status_code != 200:
                    raise ApiError(404, "NOT_FOUND", "Videofilen ligger ikke længere på PC’en.")
                data = _read(response, MAX_VIDEO)
            if _mp4_duration(data) is None:
                raise ApiError(502, "NOT_READY", "PC’en sendte ikke en gyldig MP4-video.")
            return bytes(data)

    def remove(self, job_id):
        job_id = _id(job_id)
        with self.lock:
            with self.database() as db:
                job = db.execute("SELECT * FROM studio_jobs WHERE id = ?", (job_id,)).fetchone()
            if job is None or job["state"] == "deleted":
                return {"ok": True}
            with _comfy() as session:
                if self._result(session, job).state == "working":
                    raise ApiError(409, "NOT_READY", "Vent til videojobbet er afsluttet.")
            if job["provider"] == "wangp":
                file = self._local_result(job)
                if file:
                    file.unlink(missing_ok=True)
                self._set_state(job_id, "deleted")
                return {"ok": True}
            base, _ = _provider_target(job["provider"])
            directory = _output_directory(base)
            pattern = re.compile(re.escape(job_id) + r"_[0-9]{5}_[.]mp4")
            try:
                files = [file for file in directory.iterdir() if pattern.fullmatch(file.name)] if directory.exists() else []
                if any(file.resolve() != file or not stat.S_ISREG(file.lstat().st_mode) for file in files):
                    raise OSError("Unexpected file type")
                for file in files:
                    file.unlink(missing_ok=True)
            except OSError as exc:
                raise _unavailable("Videofilen kunne ikke slettes fra PC’en.") from exc
            self._set_state(job_id, "deleted")
            with self.database() as db:
                db.execute("DELETE FROM studio_sampling WHERE id=?", (job_id,))
        return {"ok": True}


def _output_directory(base):
    if base == ANIMATION_COMFY:
        variable, default = "FADEDAI_ANIMATION_OUTPUT_DIR", "F:/FadedAI/FadedBot-media/output"
    else:
        variable, default = "FADEDAI_COMFY_OUTPUT_DIR", "F:/FadedAI/ComfyUI/output"
    output = Path(os.environ.get(variable, default))
    if not output.is_absolute() or not output.is_dir():
        raise _unavailable("PC’ens videooutputmappe er ikke tilgængelig for sletning.")
    try:
        directory = output.resolve(strict=True) / FOLDER
        if directory.resolve() != directory or (directory.exists() and not directory.is_dir()):
            raise OSError("Unexpected output folder")
    except OSError as exc:
        raise _unavailable("PC’ens videooutputmappe er ikke tilgængelig for sletning.") from exc
    return directory


def register_studio_video(app, settings, authorize):
    videos = StudioVideos(settings.output_root / "studio-video.sqlite3")

    def paired(request: Request, response: Response):
        authorize(request, settings)
        response.headers["Cache-Control"] = "no-store"

    router = APIRouter(prefix="/api/modules/v1/studio-video", dependencies=[Depends(paired)],
                       include_in_schema=False)

    @router.get("")
    def catalog():
        return videos.catalog()

    @router.put("")
    async def submit(request: Request):
        raw = bytearray()
        async for chunk in request.stream():
            if len(raw) + len(chunk) > MAX_BODY:
                raise ApiError(413, "INVALID_INPUT", "Vælg billeder på højst 1 MB hver.")
            raw.extend(chunk)
        try:
            body = json.loads(raw)
        except (ValueError, RecursionError) as exc:
            raise ApiError(422, "INVALID_INPUT", "Videoopgaven kunne ikke læses.") from exc
        return await run_in_threadpool(videos.submit, body)

    @router.get("/history")
    def history():
        return videos.history()

    @router.put("/wan/{job_id}")
    def wan(job_id: str, payload: dict):
        return videos.submit_wan(job_id, payload)

    @router.put("/{job_id}/cancel")
    def cancel(job_id: str):
        return videos.cancel(job_id)

    @router.get("/{job_id}")
    def status(job_id: str):
        return videos.status(job_id)

    @router.get("/{job_id}/file")
    def file(job_id: str):
        return Response(videos.file(job_id), media_type="video/mp4", headers={"Cache-Control": "no-store"})

    @router.put("/{job_id}/remove")
    def remove(job_id: str):
        return videos.remove(job_id)

    app.include_router(router)
    return videos
