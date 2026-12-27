"""Durable, paired song jobs. Never modifies source tracks or sends cloud audio."""

import base64
from hashlib import sha256
from io import BytesIO
import json
import math
import re
from pathlib import Path
from tempfile import TemporaryDirectory
import shutil
import threading
import time
from uuid import UUID
import wave

from sweatcaster.song_engine import SongEngine, SongEngineError, SongEngineOffline
from sweatcaster.song_audio import fit_wave
from sweatcaster.song_remix import SongRemix


class SongStudioError(ValueError):
    pass


class SongJobMissing(SongStudioError):
    pass


def trim_reference(source, destination, seconds):
    """Copy the requested prefix without changing the saved source reference."""
    with wave.open(str(source), "rb") as original:
        count = min(original.getnframes(), round(seconds * original.getframerate()))
        with wave.open(str(destination), "wb") as excerpt:
            excerpt.setparams(original.getparams())
            remaining = count
            while remaining:
                chunk = original.readframes(min(remaining, 16_384))
                frame_size = original.getnchannels() * original.getsampwidth()
                if not chunk or len(chunk) % frame_size:
                    raise SongStudioError("Musikreferencen kunne ikke læses færdig.")
                excerpt.writeframesraw(chunk)
                remaining -= len(chunk) // frame_size


def identifier(raw):
    try:
        return str(UUID(str(raw)))
    except ValueError:
        raise SongStudioError("Sangens ID kunne ikke læses.") from None


def fields(body):
    def text(key, maximum, required=False):
        value = body.get(key, "")
        if not isinstance(value, str) or len(value) > maximum or (required and not value.strip()):
            raise SongStudioError("Tjek sangens titel, beskrivelse og tekst.")
        return value.strip()
    if not isinstance(body, dict):
        raise SongStudioError("Sangens oplysninger mangler.")
    seconds = body.get("seconds", 30)
    if type(seconds) not in (int, float) or not math.isfinite(seconds) or not 10 <= seconds <= 180:
        raise SongStudioError("Vælg mellem 10 og 180 sekunder.")
    mode = body.get("mode", "new")
    if mode not in {"new", "inspiration", "remix"} or type(body.get("instrumental", False)) is not bool:
        raise SongStudioError("Vælg sang, inspiration eller remix.")
    language = body.get("language", "da")
    if language not in ("da", "en"):
        raise SongStudioError("Vælg dansk eller engelsk til sangteksten.")
    if mode == "remix" and not body.get("source"):
        raise SongStudioError("Et remix kræver selve lydfilen. En favoritmarkering er ikke en lydfil.")
    if body.get("voice") and (body.get("instrumental") or mode == "inspiration" and body.get("source")):
        raise SongStudioError("Prøv egen stemme med en ny sang eller et remix, uden instrumentalvalg.")
    extra = {}
    if body.get("bpm") is not None:
        if type(body["bpm"]) is not int or not 40 <= body["bpm"] <= 240:
            raise SongStudioError("Vælg et tempo mellem 40 og 240 BPM.")
        extra["bpm"] = body["bpm"]
    if body.get("musicalKey") is not None:
        key = body["musicalKey"]
        if not isinstance(key, str) or not re.fullmatch(r"[A-G][#b]?m?", key):
            raise SongStudioError("Vælg en toneart, fx G eller Am.")
        extra["musicalKey"] = key
    if body.get("timeSignature") is not None:
        if body["timeSignature"] not in ("2/4", "3/4", "4/4", "6/8"):
            raise SongStudioError("Vælg en gyldig taktart.")
        extra["timeSignature"] = body["timeSignature"]
    preserve = body.get("preserveRecordedVocal", False)
    isolated = body.get("isolatedVocal", False)
    if type(isolated) is not bool or (isolated and preserve is not True):
        raise SongStudioError("Vælg at beholde din indspillede solovokal.")
    if isolated:
        extra["isolatedVocal"] = True
    if type(preserve) is not bool:
        raise SongStudioError("Vælg, om originalens indspillede vokal skal bevares.")
    if preserve:
        if mode != "remix" or body.get("instrumental") or body.get("voice") or body.get("lyricsChoice") == "new":
            raise SongStudioError("Bevar originalens vokal i et remix uden ny sangtekst eller stemmereference.")
        extra["preserveRecordedVocal"] = True
    if body.get("coverStrength") is not None:
        strength = body["coverStrength"]
        if type(strength) not in (int, float) or not math.isfinite(strength) or not 0 <= strength <= 1:
            raise SongStudioError("Vælg en gyldig lighed med originalen.")
        extra["coverStrength"] = float(strength)
    if body.get("lyricsChoice") is not None:
        if body["lyricsChoice"] not in ("original", "new", "backing"):
            raise SongStudioError("Vælg original eller ny sangtekst.")
        if body["lyricsChoice"] == "backing" and (
                mode != "remix" or preserve or body.get("instrumental") or not text("lyrics", 6000)):
            raise SongStudioError("Vælg et instrumentalspor og tilføj sangteksten til den nye vokal.")
        extra["lyricsChoice"] = body["lyricsChoice"]
        if mode == "remix" and not preserve and not body.get("instrumental") and body["lyricsChoice"] == "original" and not text("lyrics", 6000):
            raise SongStudioError("Tilføj originalens sangtekst før remixet startes.")
    if body.get("styleReference") is not None:
        if mode != "remix" or body.get("voice"):
            raise SongStudioError("Brug sang B til et remix, og vælg enten stilreference eller egen stemme.")
    return {"title": text("title", 100, True), "prompt": text("prompt", 1500, True),
            "lyrics": text("lyrics", 6000), "favorite": text("favorite", 220),
            "mode": mode, "seconds": float(seconds), "instrumental": body.get("instrumental", False), "language": language, **extra}


class SongStudio:
    def __init__(self, root, engine=None, idle=None, remix=None):
        self.root = Path(root) / "song-studio"
        self.root.mkdir(parents=True, exist_ok=True)
        self.engine, self.idle = engine or SongEngine(), idle or (lambda: True)
        self.remix = remix or SongRemix(root)
        self.lock = threading.RLock()
        self.working = set()
        self.stop_signal, self.thread = threading.Event(), None

    def folder(self, key):
        return self.root / identifier(key)

    def save(self, value):
        path = self.folder(value["id"]) / "job.json"
        temporary = path.with_suffix(".tmp")
        temporary.write_text(json.dumps(value, ensure_ascii=False), encoding="utf-8")
        temporary.replace(path)

    def load(self, key):
        path = self.folder(key) / "job.json"
        try:
            if path.stat().st_size > 40_000:
                raise SongStudioError("Sangjobbet kunne ikke læses.")
            value = json.loads(path.read_text(encoding="utf-8"))
        except FileNotFoundError as exc:
            raise SongJobMissing("Sangjobbet findes ikke.") from exc
        if not isinstance(value, dict):
            raise SongStudioError("Sangjobbet kunne ikke læses.")
        return value

    @staticmethod
    def public(value):
        result = {k: v for k, v in value.items() if k not in {"hash", "engineID"}}
        result["progress"] = {
            "stage": value.get("stage", value["state"]),
            "updated": value.get("updated", value["created"]),
            "lastChecked": value.get("lastChecked"),
        }
        return result

    @staticmethod
    def isolated_vocal_available():
        # A dry recording already is the vocal stem. Only the mixer is needed.
        return bool(shutil.which("ffmpeg"))

    def submit(self, key, body):
        key = identifier(key)
        value = fields(body)
        if value.get("isolatedVocal"):
            if not self.isolated_vocal_available():
                raise SongStudioError("PC’en mangler FFmpeg til at blande din optagelse med musikken.")
        elif (value.get("preserveRecordedVocal") or value.get("lyricsChoice") == "backing") and not self.remix.available():
            raise SongStudioError("PC’ens vokaladskillelse er ikke klar. Opdatér PC-delen, og prøv igen.")
        incoming = {}
        for name in ("source", "voice", "styleReference"):
            raw = body.get(name)
            if raw is not None:
                try:
                    maximum = 36_000_000 if name == "source" else 12_000_000
                    if not isinstance(raw, str) or len(raw) > maximum * 4 // 3:
                        raise ValueError
                    data = base64.b64decode(raw, validate=True)
                    if not 44 <= len(data) <= maximum:
                        raise ValueError
                    incoming[name] = data
                except (ValueError, TypeError):
                    raise SongStudioError("Vælg højst tre minutters musikreference (36 MB) og korte stemme-/stilreferencer (12 MB).") from None
        digest = sha256(json.dumps(value, sort_keys=True).encode()
                        + sha256(incoming.get("source", b"")).digest()
                        + sha256(incoming.get("voice", b"")).digest()).hexdigest()
        if "styleReference" in incoming:
            digest = sha256(digest.encode() + sha256(incoming["styleReference"]).digest()).hexdigest()
        durations = {}
        for name, data in incoming.items():
            limit = 180 if name == "source" else 60
            try:
                durations[name] = self.checked_wave(BytesIO(data), maximum_seconds=limit)
            except SongStudioError:
                label = {"source": "Musikreferencen", "voice": "Stemmereferencen", "styleReference": "Stilreferencen"}[name]
                raise SongStudioError(f"{label} skal være en læsbar WAV på højst {limit} sekunder med højst to kanaler.") from None
        if value.get("isolatedVocal"):
            with wave.open(BytesIO(incoming["source"]), "rb") as take:
                if not any(take.readframes(round(value["seconds"] * take.getframerate()))):
                    raise SongStudioError("Din optagelse er lydløs. Tjek mikrofonen og optag igen.")
        if value["mode"] == "remix" and value["seconds"] > durations["source"] + 0.1:
            raise SongStudioError("Remixet kan ikke være længere end lydklippet. Vælg en længere lydfil eller en kortere sang.")
        with self.lock:
            folder = self.folder(key)
            if (folder / "removed").exists():
                raise SongStudioError("Sangen er slettet. Start et nyt job.")
            if (folder / "job.json").is_file():
                old = self.load(key)
                if old["hash"] != digest:
                    raise SongStudioError("Dette jobnummer bruges allerede til en anden sang.")
                return self.public(old)
            folder.mkdir(exist_ok=True)
            for name, data in incoming.items():
                path = folder / (name + ".wav")
                path.write_bytes(data)
                try:
                    self.checked_wave(path, maximum_seconds=180 if name == "source" else 60)
                except SongStudioError:
                    path.unlink(missing_ok=True)
                    raise
            value.update(id=key, hash=digest, state="queued", created=time.time(), notice="Venter på PC’ens musikmotor.")
            self.save(value)
            return self.public(value)

    @staticmethod
    def checked_wave(path, maximum_seconds=190):
        try:
            with wave.open(path if hasattr(path, "read") else str(path)) as audio:
                seconds = audio.getnframes() / audio.getframerate()
                if audio.getnchannels() not in (1, 2) or audio.getsampwidth() not in (2, 3, 4) or not 1 <= seconds <= maximum_seconds:
                    raise ValueError
                expected = audio.getnframes() * audio.getnchannels() * audio.getsampwidth()
                if expected > 70_000_000 or len(audio.readframes(audio.getnframes())) != expected:
                    raise ValueError
        except (OSError, EOFError, wave.Error, ValueError, ZeroDivisionError):
            raise SongStudioError("Lydfilen skal være en læsbar WAV med højst to kanaler.") from None
        return seconds

    def _jobs_locked(self):
        for path in self.root.glob("*/job.json"):
            try:
                yield self.load(path.parent.name)
            except (OSError, ValueError):
                continue

    def list(self):
        with self.lock:
            active = (value for value in self._jobs_locked() if value.get("state") != "removed")
            return {"jobs": [self.public(row) for row in sorted(active, key=lambda row: row["created"], reverse=True)[:100]]}

    def remove(self, key):
        with self.lock:
            value = self.load(key)
            # ACE-Step has no per-job cancellation endpoint. Removing our
            # record does not guarantee that a submitted task stopped.
            engine_may_continue = value.get("engineMayContinue", False) or value["state"] in {"submitting", "rendering"} or (
                value["state"] == "failed" and "Afsendelsen blev afbrudt" in value.get("notice", "")
            )
            folder = self.folder(key)
            (folder / "removed").touch()
            value.update(state="removed", notice="Slettet.", cleanupPending=True,
                         engineMayContinue=engine_may_continue)
            self.save(value)
            pending = self._cleanup_removed_locked(key)
            result = {"removed": True, "engineMayContinue": engine_may_continue}
            if pending:
                result["cleanupPending"] = True
            return result

    def _cleanup_removed_locked(self, key):
        """Only delete this removed job's own files; retry locks after restart."""
        key = identifier(key)
        value = self.load(key)
        if value["state"] != "removed":
            return False
        if key in self.working:
            return True
        folder = self.folder(key)
        pending = False
        # A hard stop during extraction may have left temporary stems in the job.
        for scratch in folder.glob("new-vocal-*"):
            try:
                shutil.rmtree(scratch)
            except OSError:
                pending = True
        for name in ("song.wav", "song.tmp", "mixed.tmp", "source.wav", "source-trimmed.wav", "voice.wav", "styleReference.wav"):
            try:
                (folder / name).unlink(missing_ok=True)
            except OSError:
                # Windows can keep a reference or output open until the
                # in-flight transfer closes it. Preserve the durable marker.
                pending = True
        if value.get("cleanupPending") != pending:
            value["cleanupPending"] = pending
            self.save(value)
        return pending

    def _retry_cleanup_locked(self):
        for path in self.root.glob("*/job.json"):
            try:
                key = identifier(path.parent.name)
                value = self.load(key)
                if value.get("state") == "removed" and value.get("cleanupPending"):
                    self._cleanup_removed_locked(key)
            except (OSError, ValueError, KeyError):
                # A later pass can retry; never touch unrelated files.
                continue

    def work_once(self):
        with self.lock:
            self._retry_cleanup_locked()
            active = (value for value in self._jobs_locked()
                      if value.get("state") in {"queued", "rendering", "submitting"}
                      and value["id"] not in self.working)
            row = min(active, key=lambda value: value["created"], default=None)
            if row is None:
                return False
            if not self.idle():
                if row["state"] == "queued":
                    waiting = self.load(row["id"])
                    waiting.update(notice="I kø · venter på, at PC’ens andre opgaver bliver færdige.", updated=time.time())
                    self.save(waiting)
                return False
            value = self.load(row["id"])
            self.working.add(value["id"])
        try:
            # The last rename and the journal update are separate atomic
            # operations. Recover an already verified output after a restart.
            if value["state"] == "rendering":
                finished = self.folder(value["id"]) / "song.wav"
                if finished.is_file():
                    try:
                        duration = self.checked_wave(finished)
                    except SongStudioError:
                        duration = None
                    if duration is not None and abs(duration - value["seconds"]) <= 0.1:
                        with self.lock:
                            if self.load(value["id"])["state"] == "removed":
                                return True
                            return self._complete_locked(value, duration)
            if value["state"] == "submitting":
                raise SongEngineError("Afsendelsen blev afbrudt. Jobbet gentages ikke automatisk; tjek musikmotoren først.")
            if value["state"] == "queued":
                if not self.engine.available():
                    with self.lock:
                        if self.load(value["id"])["state"] != "removed":
                            value.update(notice="Venter på, at ACE-Step svarer på PC’en.", updated=time.time())
                            self.save(value)
                    return False
                remix_files = None
                if value.get("preserveRecordedVocal") and not value.get("isolatedVocal"):
                    with self.lock:
                        if self.load(value["id"])["state"] == "removed":
                            return True
                        value.update(stage="separating", updated=time.time(), notice="Isolerer originalens vokal og instrumenter i høj kvalitet…")
                        self.save(value)
                    # Preparation is retryable; state stays queued until the
                    # only non-idempotent step, submitting to ACE, begins.
                    remix_files = self.remix.prepare(self.folder(value["id"]) / "source.wav", value["seconds"])
                with self.lock:
                    if self.load(value["id"])["state"] == "removed":
                        return True
                    value.update(state="submitting", stage="preparing", updated=time.time(),
                                 notice="Klargør ACE-Step på PC’en. Første indlæsning kan tage flere minutter.")
                    self.save(value)
                source = self.folder(value["id"]) / "source.wav"
                voice = self.folder(value["id"]) / "voice.wav"
                style = self.folder(value["id"]) / "styleReference.wav"
                trimmed = self.folder(value["id"]) / "source-trimmed.wav"
                try:
                    if remix_files:
                        source_for_engine = remix_files["backing"]
                    elif value["mode"] == "remix" and source.exists():
                        trim_reference(source, trimmed, value["seconds"])
                        source_for_engine = trimmed
                    else:
                        source_for_engine = source if source.exists() else None
                    references = {"style": style} if style.exists() else {}
                    project = dict(value)
                    if value.get("preserveRecordedVocal"):
                        project.update(instrumental=True, lyrics="", prompt=value["prompt"][:1250] +
                            ", instrumental accompaniment only, no vocals, preserve the source tempo, key, chord changes and timing")
                    elif value.get("lyricsChoice") == "backing":
                        project["prompt"] = value["prompt"][:1250] + ", sing the supplied lyrics, follow the instrumental tempo, key and phrasing"
                    task = self.engine.submit(project, source_for_engine, voice if voice.exists() else None, **references)
                finally:
                    try:
                        trimmed.unlink(missing_ok=True)
                    except OSError:
                        # Removal also retries this bounded per-job scratch file.
                        pass
                with self.lock:
                    if self.load(value["id"])["state"] == "removed":
                        return True
                    value.update(engineID=task, state="rendering", stage="rendering", updated=time.time(),
                                 notice="ACE-Step har modtaget sangen og arbejder på den.")
                    self.save(value)
            path = self.engine.poll(value["engineID"])
            with self.lock:
                if self.load(value["id"])["state"] == "removed":
                    return True
                value.update(lastChecked=time.time(), updated=time.time(),
                             stage="saving" if path is not None else "rendering",
                             notice="Henter og kontrollerer den færdige lyd på PC’en…" if path is not None
                             else "ACE-Step arbejder stadig. Sangen fortsætter på PC’en, hvis du lukker dette vindue.")
                self.save(value)
            if path is None:
                return False
            destination = self.folder(value["id"]) / "song.tmp"
            self.engine.download(path, destination)
            duration = self.checked_wave(destination)
            if duration + 0.1 < value["seconds"]:
                destination.unlink(missing_ok=True)
                raise SongEngineError("Musikmotoren leverede ikke den valgte længde. Prøv et nyt kort forsøg.")
            fit_wave(destination, value["seconds"])
            if value.get("preserveRecordedVocal"):
                with self.lock:
                    if self.load(value["id"])["state"] == "removed":
                        return True
                    value.update(stage="mixing", updated=time.time(), notice="Lægger originalens vokal over det nye remix uden ekstra rumklang…")
                    self.save(value)
                recording = self.folder(value["id"]) / "source.wav"
                vocal = recording if value.get("isolatedVocal") else self.remix.prepare(recording, value["seconds"])["vocals"]
                mixed = destination.with_name("mixed.tmp")
                self.remix.finish(vocal, destination, mixed, value["seconds"])
                mixed.replace(destination)
            elif value.get("lyricsChoice") == "backing":
                with self.lock:
                    if self.load(value["id"])["state"] == "removed":
                        return True
                    value.update(stage="mixing", updated=time.time(), notice="Lægger den nye vokal over din egen musik…")
                    self.save(value)
                # The generated accompaniment is discarded. Keep no cached copies of this take.
                with TemporaryDirectory(dir=destination.parent, prefix="new-vocal-") as scratch:
                    files = self.remix.prepare(destination, value["seconds"], scratch=Path(scratch))
                    with wave.open(str(files["vocals"]), "rb") as vocals:
                        if not any(vocals.readframes(vocals.getnframes())):
                            raise SongEngineError("Den nye vokal var lydløs. Din egen musik er bevaret.")
                    mixed = Path(scratch) / "mixed.wav"
                    self.remix.finish(files["vocals"], destination.with_name("source.wav"), mixed, value["seconds"])
                    mixed.replace(destination)
            duration = self.checked_wave(destination)
            if value.get("preserveRecordedVocal") and duration + 0.1 < value["seconds"]:
                raise SongEngineError("Vokalmixet er kortere end valgt. Din optagelse er bevaret.")
            if value.get("lyricsChoice") == "backing" and duration + 0.1 < value["seconds"]:
                raise SongEngineError("Vokalmixet er for kort. Din egen musik er bevaret.")
            with self.lock:
                if self.load(value["id"])["state"] == "removed":
                    destination.unlink(missing_ok=True)
                    return True
                destination.replace(destination.with_name("song.wav"))
                return self._complete_locked(value, duration)
        except SongEngineOffline as exc:
            if value.get("engineID") and value["state"] == "rendering":
                with self.lock:
                    if self.load(value["id"])["state"] != "removed":
                        value["notice"] = str(exc)
                        self.save(value)
                return False
            # Unknown submit outcome must never be automatically submitted twice.
            with self.lock:
                if self.load(value["id"])["state"] != "removed":
                    value.update(state="failed", notice="Afsendelsen blev afbrudt. Tjek musikmotoren før et nyt forsøg.")
                    self.save(value)
            return True
        except (SongEngineError, SongStudioError, OSError) as exc:
            with self.lock:
                if self.load(value["id"])["state"] != "removed":
                    value.update(state="failed", notice=str(exc))
                    self.save(value)
            return True
        finally:
            with self.lock:
                self.working.discard(value["id"])
                try:
                    if self.load(value["id"])["state"] == "removed":
                        self._cleanup_removed_locked(value["id"])
                except (OSError, SongStudioError):
                    # The saved cleanupPending flag lets a later pass retry.
                    pass

    def _complete_locked(self, value, duration):
        value.update(state="completed", stage="completed", updated=time.time(), notice="Sangen er klar.", seconds=duration)
        try:
            self.save(value)
        except OSError:
            # The next worker pass can commit the verified WAV without ACE.
            return False
        return True

    def start(self):
        if self.thread and self.thread.is_alive():
            return
        self.stop_signal.clear()
        def run():
            while not self.stop_signal.is_set():
                try:
                    self.work_once()
                except Exception:
                    import logging
                    logging.getLogger(__name__).exception("Song queue unavailable")
                self.stop_signal.wait(3)
        self.thread = threading.Thread(target=run, daemon=True, name="fadedai-song-studio")
        self.thread.start()

    def stop(self):
        self.stop_signal.set()
        if self.thread:
            self.thread.join(timeout=5)
