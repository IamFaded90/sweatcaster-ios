import base64
import json

from fastapi import APIRouter, Depends, Request, Response
from starlette.concurrency import run_in_threadpool

from sweatcaster.dto import ApiError
from sweatcaster.song_studio import SongJobMissing, SongStudio, SongStudioError


def register_song_studio(app, settings, authorize, *, idle=None):
    service = SongStudio(settings.output_root, idle=idle)

    def paired(request: Request, response: Response):
        authorize(request, settings)
        response.headers["Cache-Control"] = "no-store"

    router = APIRouter(prefix="/api/modules/v1/song-studio", dependencies=[Depends(paired)], include_in_schema=False)

    @router.get("/pc-models")
    def pc_models():
        return {"models": list(available_profiles())}

    @router.put("/pc-models/{job_id}")
    def pc_render(job_id: str, payload: dict):
        return render_profile(job_id, payload)

    def checked(call):
        try:
            return call()
        except SongStudioError as exc:
            raise ApiError(422, "INVALID_INPUT", str(exc)) from exc

    @router.get("")
    def catalog():
        vocal_ready = service.remix.available()
        return {"ready": service.engine.available(), "voiceReference": True, "remixControls": True,
                "recordedVocalRemix": vocal_ready, "backingVocalRemix": vocal_ready, **service.list()}

    @router.put("/jobs/{key}")
    async def create(key: str, request: Request):
        body = bytearray()
        async for chunk in request.stream():
            if len(body) + len(chunk) > 80_030_000:
                raise ApiError(422, "INVALID_INPUT", "Vælg en kortere lydreference.")
            body.extend(chunk)
        try:
            value = json.loads(body)
        except (ValueError, RecursionError):
            raise ApiError(422, "INVALID_INPUT", "Sangens oplysninger kunne ikke læses.") from None
        return await run_in_threadpool(lambda: checked(lambda: service.submit(key, value)))

    @router.get("/jobs/{key}")
    def job(key: str):
        def find():
            try:
                return service.public(service.load(key))
            except SongJobMissing as exc:
                raise ApiError(404, "SONG_JOB_MISSING", str(exc)) from exc
        return checked(find)

    @router.put("/jobs/{key}/remove")
    def remove(key: str):
        return checked(lambda: service.remove(key))

    @router.get("/jobs/{key}/audio")
    def audio(key: str):
        def read():
            value = service.load(key)
            path = service.folder(key) / "song.wav"
            if value["state"] != "completed" or not path.is_file() or path.stat().st_size > 70_000_000:
                raise SongStudioError("Sangen er ikke klar til hentning.")
            return {"audio": base64.b64encode(path.read_bytes()).decode("ascii")}
        return checked(read)

    @router.get("/jobs/{key}/analysis")
    def analysis(key: str):
        value = checked(lambda: service.load(key))
        if value["state"] != "completed":
            raise ApiError(422, "INVALID_INPUT", "Sangen er ikke færdig.")
        try:
            from sweatcaster.music_analysis import analyze
            return analyze(service.folder(key) / "song.wav")
        except ImportError:
            raise ApiError(503, "DEPENDENCY_MISSING", "Musikanalyse mangler på PC’en. Hent sangen og mål den på iPhone.") from None
        except (ValueError, RuntimeError, OSError):
            raise ApiError(422, "INVALID_INPUT", "Lydfilen kunne ikke måles.") from None

    app.include_router(router)
    return service

# The desktop owner opts in to each installed profile. No command, path or
# generation parameter other than text is taken from the paired client.
import os
import subprocess
import tempfile
import threading
import uuid
from pathlib import Path

_profiles = {
    "ti2v_2_2": dict(video_length=33, guidance_scale=5, flow_shift=5, num_inference_steps=8, resolution="512x320"),
    "ti2v_2_2_fastwan": dict(video_length=33, guidance_scale=1, flow_shift=3, num_inference_steps=3, resolution="768x448"),
    "flux2_klein_4b": dict(image_mode=1, resolution="512x512", batch_size=1, embedded_guidance_scale=1, num_inference_steps=4),
    "flux3_klein": dict(image_mode=1, resolution="512x512", batch_size=1, guidance_scale=1, multi_prompts_gen_type="FG", num_inference_steps=16),
    "qwen_image_21_turbo_7B": dict(image_mode=1, resolution="512x512", batch_size=1, guidance_scale=1, num_inference_steps=8,
        custom_settings={"qwen21_kv_cache": "Disabled", "rgba": "Disabled"}, negative_prompt=" ", sample_solver="qwen21_turbo", remove_background_images_ref=0),
    "t2v_1.3B": dict(video_length=33, guidance_scale=5, flow_shift=3, num_inference_steps=24, resolution="768x448"),
    "ace_step_v1_5_turbo_lm_1_7b": dict(audio_prompt_type="", audio_scale=0.5, duration_seconds=30, num_inference_steps=8, shift=1, guidance_scale=1, scheduler_type="euler"),
}
_flash = "ace_music_v1_flash"
_lock = threading.Lock()
_seen = set()


def available_profiles():
    allowed = set(os.getenv("FADEDAI_PC_PROFILES", "").split(","))
    for name in (*_profiles, _flash):
        if name not in allowed:
            continue
        if name == _flash:
            folder = Path(os.getenv("FADEDAI_AUDIOCPP", ""))
            files = [folder / "audiocpp_cli.exe", folder / "ace-q4.gguf"]
        else:
            folder = Path(os.getenv("FADEDAI_WANGP", ""))
            files = [folder / "wgp.py", Path(os.getenv("FADEDAI_WANGP_PYTHON", ""))]
        if all(p.is_absolute() and p.is_file() for p in files):
            yield name


def _playable_video(path, frames):
    # MP4 from the renderer can have its index at EOF. Repackage on disk
    # before serving it and check the exact stream returned to the phone.
    ffmpeg = os.getenv("FADEDAI_FFMPEG") or "ffmpeg"
    target = path.with_name("stream-" + uuid.uuid4().hex + ".mp4")
    base = [ffmpeg, "-nostdin", "-v", "error", "-xerror"]
    subprocess.run(base + ["-i", str(path), "-map", "0:v:0", "-an", "-c:v", "libx264",
                           "-crf", "16", "-preset", "veryfast", "-pix_fmt", "yuv420p",
                           "-movflags", "+faststart", str(target)], check=True, timeout=12,
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if not 32 < target.stat().st_size <= 32_000_000:
        raise ApiError(502, "INVALID_OUTPUT", "Videoen har forkert størrelse.")
    raw = subprocess.run(base + ["-i", "pipe:0", "-frames:v", str(frames + 1),
                                 "-vf", "scale=32:32,format=gray", "-f", "rawvideo", "-"],
                         input=target.read_bytes(), stdout=subprocess.PIPE,
                         stderr=subprocess.DEVNULL, check=True, timeout=6).stdout
    if len(raw) != frames * 1024 or max(raw[1024:]) < 4:
        raise ApiError(502, "INVALID_OUTPUT", "Videoen er ufuldstændig eller helt sort. Prøv en anden model.")
    return target


def _render(name, prompt, lyrics, out, frames=None):
    if name == _flash:
        folder = Path(os.environ["FADEDAI_AUDIOCPP"])
        cmd = [str(folder / "audiocpp_cli.exe"), "--task", "gen", "--family", "ace_music",
               "--model", "ace-q4.gguf", "--backend", "cuda", "--threads", "5", "--text", prompt,
               "--request-option", "lyrics=" + lyrics, "--request-option", "duration_sec=30",
               "--session-option", "mem_saver=true", "--seed", str(uuid.uuid4().int % 2147483647),
               "--out", str(out / "song.wav")]
    else:
        folder = Path(os.environ["FADEDAI_WANGP"])
        data = dict(_profiles[name], model_type=name, prompt=prompt, seed=uuid.uuid4().int % 2147483647, prompt_enhancer="")
        if frames is not None:
            data["video_length"] = frames
        if lyrics:
            data.update(prompt=lyrics, alt_prompt=prompt)
        spec = out / "input.json"
        spec.write_text(json.dumps(data), encoding="utf-8")
        cmd = [os.environ["FADEDAI_WANGP_PYTHON"], "wgp.py", "--process", str(spec), "--profile", "4",
               "--attention", "sdpa", "--output-dir", str(out)]
    with subprocess.Popen(cmd, cwd=folder, stdin=subprocess.DEVNULL,
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                   env=dict(os.environ, PYTHONUTF8="1", HF_HUB_OFFLINE="1", GRADIO_ANALYTICS_ENABLED="False")) as proc:
        try:
            if proc.wait(timeout=279 if frames else 295):
                raise subprocess.CalledProcessError(proc.returncode, cmd)
        except subprocess.TimeoutExpired:
            if os.name == "nt" and proc.poll() is None:
                try:
                    subprocess.run(["taskkill.exe", "/PID", str(proc.pid), "/T", "/F"],
                                   timeout=3, capture_output=True)
                except (OSError, subprocess.TimeoutExpired):
                    pass
            proc.kill()
            raise


def render_profile(job_id, payload):
    name, prompt, lyrics = (payload.get(k, "") for k in ("model", "prompt", "lyrics"))
    try:
        job_id = uuid.UUID(job_id).hex
    except ValueError:
        raise ApiError(422, "INVALID_INPUT", "Ugyldigt opgavenummer.") from None
    if not all(isinstance(s, str) and "\x00" not in s for s in (name, prompt, lyrics)) or name not in available_profiles():
        raise ApiError(422, "INVALID_INPUT", "Vælg en tilgængelig PC-model.")
    song = name.startswith("ace_")
    video = name.startswith(("t2v_", "ti2v_"))
    frames = payload.get("frames", "33" if video else "")
    if (video and frames not in ("17", "33")) or (not video and frames != ""):
        raise ApiError(422, "INVALID_INPUT", "Vælg en gyldig videolængde.")
    frames = int(frames) if video else None
    if not 1 <= len(prompt.strip()) or len(prompt) > 1500 or len(lyrics) > 2000 or bool(lyrics.strip()) != song or (not song and lyrics):
        raise ApiError(422, "INVALID_INPUT", "Tjek beskrivelsen og eventuel sangtekst.")
    if not _lock.acquire(False):
        raise ApiError(409, "BUSY", "PC’en arbejder på en anden opgave.")
    try:
        if job_id in _seen:
            raise ApiError(409, "DUPLICATE", "Opgaven er allerede forsøgt.")
        _seen.add(job_id)
        with tempfile.TemporaryDirectory(prefix="faded-media-") as tmp:
            out = Path(tmp)
            _render(name, prompt, lyrics, out, frames)
            formats = {".wav"} if song else {".mp4"} if name.startswith(("t2v_", "ti2v_")) else {".png", ".jpg", ".jpeg", ".webp"}
            files = [p for p in out.iterdir() if p.suffix.lower() in formats and p.is_file() and not p.is_symlink()]
            if len(files) != 1 or not 32 < files[0].stat().st_size <= 32_000_000:
                raise ApiError(502, "INVALID_OUTPUT", "PC’en leverede ikke én brugbar fil.")
            f = _playable_video(files[0], frames) if video else files[0]
            return {"ext": f.suffix.lower()[1:], "data": base64.b64encode(f.read_bytes()).decode("ascii")}
    except subprocess.TimeoutExpired:
        raise ApiError(504, "TIMEOUT", "PC’en brugte mere end fem minutter.") from None
    except (OSError, subprocess.CalledProcessError):
        raise ApiError(502, "FAILED", "PC’en kunne ikke færdiggøre opgaven.") from None
    finally:
        _lock.release()
