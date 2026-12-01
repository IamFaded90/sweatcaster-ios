import base64
import json
from pathlib import Path
import shutil
from uuid import uuid4
import wave

import pytest

from sweatcaster.song_remix import SongRemix
from sweatcaster.song_studio import SongStudio, SongStudioError
from test_song_studio import Engine, audio, draft


class Remix:
    def __init__(self):
        self.prepared = []; self.mixed = []
    def available(self): return True
    def prepare(self, source, seconds):
        self.prepared.append((source, seconds))
        return {"vocals": source, "backing": source}
    def finish(self, vocal, backing, destination, seconds):
        self.mixed.append((vocal, backing, seconds))
        shutil.copyfile(backing, destination)


def test_recorded_vocal_does_not_require_lyrics_or_regenerate_voice(tmp_path):
    class Capture(Engine):
        def submit(self, project, source, voice):
            self.project = project
            return super().submit(project, source, voice)
    remix, engine = Remix(), Capture()
    service = SongStudio(tmp_path, engine=engine, remix=remix)
    body = draft(mode="remix", instrumental=False, preserveRecordedVocal=True, lyricsChoice="original",
                 source=base64.b64encode(audio(20)).decode())
    key = str(uuid4())
    service.submit(key, body)
    before = (service.folder(key) / "source.wav").read_bytes()
    assert service.work_once()
    assert engine.project["instrumental"] is True
    assert engine.project["lyrics"] == ""
    assert "no vocals" in engine.project["prompt"]
    assert service.load(key)["state"] == "completed"
    assert service.load(key)["instrumental"] is False
    assert len(remix.mixed) == 1
    assert (service.folder(key) / "source.wav").read_bytes() == before
    assert service.submit(key, body)["state"] == "completed"
    assert not service.work_once()
    assert len(engine.calls) == 1


@pytest.mark.parametrize("change", [{"instrumental": True}, {"mode": "new"}, {"lyricsChoice": "new"}, {"preserveRecordedVocal": "true"}])
def test_conflicting_recorded_vocal_choices_never_start(tmp_path, change):
    service = SongStudio(tmp_path, engine=Engine(), remix=Remix())
    with pytest.raises(SongStudioError):
        service.submit(str(uuid4()), draft(mode="remix", instrumental=False, source=base64.b64encode(audio(20)).decode(),
                       preserveRecordedVocal=True) | change)
    assert service.list()["jobs"] == []


def test_removing_during_separation_never_submits_to_ace(tmp_path):
    remix, engine = Remix(), Engine()
    service = SongStudio(tmp_path, engine=engine, remix=remix)
    key = str(uuid4())
    service.submit(key, draft(mode="remix", instrumental=False, preserveRecordedVocal=True,
                             source=base64.b64encode(audio(20)).decode()))
    original = remix.prepare
    def remove(source, seconds):
        result = original(source, seconds)
        service.remove(key)
        return result
    remix.prepare = remove
    assert service.work_once()
    assert engine.calls == []
    assert service.load(key)["state"] == "removed"


def test_unconfigured_separator_is_reported_before_accepting_job(tmp_path):
    service = SongStudio(tmp_path, engine=Engine())
    assert not service.remix.available()
    with pytest.raises(SongStudioError, match="vokaladskillelse"):
        service.submit(str(uuid4()), draft(mode="remix", instrumental=False, preserveRecordedVocal=True,
                         source=base64.b64encode(audio(20)).decode()))


def stereo(path, frames=441_000):
    with wave.open(str(path), "wb") as writer:
        writer.setnchannels(2); writer.setsampwidth(2); writer.setframerate(44100)
        writer.writeframes(b"\x01\0\x02\0" * frames)


def test_cache_requires_all_stems_and_reuses_same_input_across_instances(tmp_path, monkeypatch):
    service = SongRemix(tmp_path)
    source = tmp_path / "source.wav"; stereo(source)
    monkeypatch.setattr(SongRemix, "config", lambda _: {"python": "python", "models": str(tmp_path), "packages": str(tmp_path)})
    calls = []
    def process(args, **kwargs):
        target = Path(args[3]); calls.append(target)
        for name in ("vocals", "drums", "bass", "other", "backing"):
            stereo(target / (name + ".wav"))
    monkeypatch.setattr("sweatcaster.song_remix.subprocess.run", process)
    files = service.prepare(source, 10)
    assert SongRemix(tmp_path).prepare(source, 10) == files
    assert len(calls) == 1
    files["drums"].write_bytes(b"not a wave")
    service.prepare(source, 10)
    assert len(calls) == 2
    with source.open("ab") as handle: handle.write(b"different source")
    assert service.prepare(source, 10) != files
    assert len(calls) == 3


@pytest.mark.skipif(shutil.which("ffmpeg") is None, reason="FFmpeg unavailable")
def test_real_mixer_preserves_stereo_duration_and_adds_no_reverb_tail(tmp_path):
    from array import array
    import math
    vocal = tmp_path / "vocal.wav"; bed = tmp_path / "bed.wav"; output = tmp_path / "mix.wav"
    samples = array("h")
    for frame in range(441_000):
        # A silent final second would expose an added room tail.
        sample = int(3000 * math.sin(frame * 2 * math.pi * 440 / 44100)) if frame < 396_900 else 0
        samples.extend((sample, -sample))
    for path, data in ((vocal, samples.tobytes()), (bed, bytes(len(samples) * 2))):
        with wave.open(str(path), "wb") as writer:
            writer.setnchannels(2); writer.setsampwidth(2); writer.setframerate(44100); writer.writeframes(data)
    SongRemix.finish(vocal, bed, output, 10)
    assert SongRemix.checked(output, 10)
    with wave.open(str(output)) as reader:
        result = array("h", reader.readframes(reader.getnframes()))
    assert max(abs(value) for value in result[-44_100:]) <= 1
    assert sum(abs(a - b) for a, b in zip(samples, result)) / len(samples) < 2
