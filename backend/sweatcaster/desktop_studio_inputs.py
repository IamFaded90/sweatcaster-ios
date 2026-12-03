"""Local, normalized reference files shared by the Windows studios."""

import base64
from io import BytesIO
import json
from pathlib import Path
import re
import shutil
import stat
import subprocess
from tempfile import TemporaryDirectory
from threading import RLock
from uuid import uuid4
import wave

from sweatcaster.desktop_runtime import DesktopError, HIDDEN, atomic_write


MAX_UPLOAD = 28_000_000
MAX_STORE = 512_000_000
MAX_FILES = 240
IMAGE_LIMIT = 1_000_000
AUDIO_LIMIT = 36_000_000
IDENTIFIER = re.compile(r"[0-9a-f]{32}")
FORMATS = {"image": (".jpg", "image/jpeg"), "audio": (".wav", "audio/wav")}


def _regular(path, mode):
    try:
        info = path.lstat()
    except FileNotFoundError:
        return False
    return mode(info.st_mode) and not getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT


def _photo(data):
    try:
        from PIL import Image, ImageOps
    except ImportError:
        raise DesktopError("Billedklargøring kræver Pillow på PC’en.", 503) from None
    try:
        with Image.open(BytesIO(data), formats=("JPEG", "PNG", "WEBP")) as original:
            if (getattr(original, "is_animated", False) or min(original.size) < 32 or
                    original.width * original.height > 60_000_000):
                raise ValueError("Invalid image dimensions.")
            image = ImageOps.exif_transpose(original).convert("RGB")
            image.thumbnail((768, 768), Image.Resampling.LANCZOS)
            if min(image.size) < 32:
                raise ValueError("Invalid reference aspect ratio.")
            output = BytesIO()
            image.save(output, "JPEG", quality=94, optimize=True)
            result = output.getvalue()
            if len(result) > IMAGE_LIMIT:
                raise ValueError("Image too large.")
            return result
    except (OSError, ValueError, Image.DecompressionBombError):
        raise DesktopError("Vælg et almindeligt JPG-, PNG- eller WebP-billede.", 422) from None


def _wave_seconds(data):
    if not 44 < len(data) <= AUDIO_LIMIT:
        raise ValueError("Invalid WAV size.")
    with wave.open(BytesIO(data), "rb") as audio:
        rate = audio.getframerate()
        frames = audio.getnframes()
        if not (8_000 <= rate <= 96_000 and 1 <= audio.getnchannels() <= 2 and audio.getsampwidth() == 2 and
                0 < frames <= rate * 180):
            raise ValueError("Invalid WAV parameters.")
        if len(audio.readframes(frames)) != frames * audio.getnchannels() * audio.getsampwidth():
            raise ValueError("Truncated WAV data.")
        return frames / rate


def _audio_type(data):
    if data.startswith(b"RIFF") and data[8:12] == b"WAVE":
        return "wav"
    if data.startswith(b"fLaC"):
        return "flac"
    if data.startswith(b"OggS"):
        return "ogg"
    if data[4:8] == b"ftyp":
        return "m4a"
    if data.startswith(b"ID3") or len(data) > 2 and data[0] == 255 and data[1] & 224 == 224:
        return "mp3"
    raise DesktopError("Vælg en lokal WAV-, MP3-, M4A-, FLAC- eller OGG-fil.", 422)


def _audio(data):
    kind = _audio_type(data)
    if kind == "wav":
        try:
            return data, _wave_seconds(data)
        except (ValueError, EOFError, wave.Error):
            pass
    ffmpeg = shutil.which("ffmpeg")
    if not ffmpeg:
        raise DesktopError("PC’en skal have FFmpeg for at gøre denne lydfil klar. Du kan også vælge en kort PCM-WAV.", 503)
    try:
        with TemporaryDirectory(prefix="fadedai-reference-") as directory:
            source = Path(directory) / ("input." + kind)
            target = Path(directory) / "preview.wav"
            source.write_bytes(data)
            reference_options = ["-enable_drefs", "0"] if kind == "m4a" else []
            arguments = [ffmpeg, "-hide_banner", "-nostdin", "-v", "error", "-protocol_whitelist", "file,pipe",
                         "-format_whitelist", "wav,flac,ogg,mov,mp3", *reference_options, "-i", str(source), "-map", "0:a:0",
                         "-vn", "-sn", "-dn", "-t", "180", "-ar", "48000", "-ac", "2", "-c:a", "pcm_s16le", str(target)]
            result = subprocess.run(arguments, timeout=35, capture_output=True, creationflags=HIDDEN, check=False)
            if result.returncode:
                raise ValueError("FFmpeg declined audio.")
            with target.open("rb") as audio:
                payload = audio.read(AUDIO_LIMIT + 1)
            return payload, _wave_seconds(payload)
    except (OSError, ValueError, EOFError, wave.Error, subprocess.TimeoutExpired):
        raise DesktopError("PC’en kunne ikke læse lydklippet. Prøv en almindelig lydfil.", 422) from None


class StudioInputs:
    def __init__(self, state_dir):
        self.root = Path(state_dir) / "studio-inputs"
        self.lock = RLock()

    def _folder(self, key):
        if not isinstance(key, str) or not IDENTIFIER.fullmatch(key):
            raise DesktopError("Referencen findes ikke.", 404)
        if not _regular(self.root, stat.S_ISDIR):
            raise DesktopError("Referencen findes ikke.", 404)
        folder = self.root / key
        if not _regular(folder, stat.S_ISDIR):
            raise DesktopError("Referencen findes ikke.", 404)
        return folder

    def _entry(self, key):
        folder = self._folder(key)
        journal = folder / "reference.json"
        if not _regular(journal, stat.S_ISREG):
            raise DesktopError("Referencen findes ikke.", 404)
        try:
            with journal.open("rb") as stream:
                value = json.loads(stream.read(4_096))
            kind = value["kind"]
            suffix, mime = FORMATS[kind]
            asset = folder / ("reference" + suffix)
            if (value.get("id") != key or not isinstance(value.get("name"), str)
                    or not _regular(asset, stat.S_ISREG)
                    or type(value["bytes"]) is not int or value["bytes"] <= 0 or asset.stat().st_size != value["bytes"]
                    or kind == "audio" and (type(value.get("seconds")) not in (int, float) or not 0 < value["seconds"] <= 180)
                    or value["bytes"] > (IMAGE_LIMIT if kind == "image" else AUDIO_LIMIT)):
                raise ValueError("Invalid metadata.")
        except (OSError, ValueError, TypeError, KeyError):
            raise DesktopError("Referencen findes ikke længere på PC’en.", 404) from None
        return value, asset, mime

    def metadata(self, key):
        with self.lock:
            result, _, mime = self._entry(key)
            return {**result, "mime": mime, "previewUrl": "/api/desktop/studio/input/" + key}

    def media(self, key):
        with self.lock:
            _, asset, mime = self._entry(key)
            try:
                with asset.open("rb") as stream:
                    payload = stream.read((IMAGE_LIMIT if mime == "image/jpeg" else AUDIO_LIMIT) + 1)
            except OSError:
                raise DesktopError("Referencen findes ikke længere på PC’en.", 404) from None
            return payload, mime

    def add(self, kind, file_name, data):
        if (not isinstance(kind, str) or kind not in FORMATS or not isinstance(data, bytes)
                or not 1 <= len(data) <= MAX_UPLOAD):
            raise DesktopError("Vælg et billede eller et lydklip på højst 28 MB.", 422)
        if not isinstance(file_name, str):
            file_name = ""
        name = Path(file_name.replace("\\", "/")).name
        name = "".join(char for char in name if char.isprintable()).strip()[:130] or ("Billede" if kind == "image" else "Lydklip")
        payload, seconds = (_photo(data), None) if kind == "image" else _audio(data)
        key = uuid4().hex
        value = {"id": key, "kind": kind, "name": name, "bytes": len(payload)}
        if seconds is not None:
            value["seconds"] = round(seconds, 3)
        suffix, _ = FORMATS[kind]
        with self.lock:
            self.root.mkdir(parents=True, exist_ok=True)
            if not _regular(self.root, stat.S_ISDIR):
                raise DesktopError("Referencebiblioteket kunne ikke åbnes.", 409)
            files = [entry for entry in self.root.iterdir() if IDENTIFIER.fullmatch(entry.name) and _regular(entry, stat.S_ISDIR)]
            total = sum(path.stat().st_size for entry in files for path in entry.iterdir() if _regular(path, stat.S_ISREG))
            if len(files) >= MAX_FILES or total + len(payload) > MAX_STORE:
                raise DesktopError("Referencebiblioteket er fyldt. Frigiv plads ved at slette ubrugte projektfiler.", 507)
            folder = self.root / key
            folder.mkdir()
            asset = folder / ("reference" + suffix)
            try:
                atomic_write(asset, payload)
                atomic_write(folder / "reference.json", json.dumps(value, ensure_ascii=False).encode())
            except OSError:
                asset.unlink(missing_ok=True)
                folder.rmdir()
                raise DesktopError("Referencen kunne ikke gemmes på PC’en.", 507) from None
        return self.metadata(key)

    def remove(self, key):
        with self.lock:
            _, asset, _ = self._entry(key)
            journal = asset.parent / "reference.json"
            journal.unlink()
            asset.unlink()
            try:
                asset.parent.rmdir()
            except OSError:
                pass
        return {"removed": True}

    def references(self, value, kind, maximum=2):
        if value is None:
            return []
        if not isinstance(value, list) or len(value) > maximum or any(not isinstance(key, str) for key in value):
            raise DesktopError(f"Vælg højst {maximum} referencefiler.", 422)
        if len(set(value)) != len(value):
            raise DesktopError("Vælg forskellige referencer.", 422)
        entries = [self.metadata(key) for key in value]
        if any(entry["kind"] != kind for entry in entries):
            raise DesktopError("Referencen passer ikke til dette studie.", 422)
        return entries

    def encoded(self, entry):
        data, _ = self.media(entry["id"])
        return base64.b64encode(data).decode("ascii")
