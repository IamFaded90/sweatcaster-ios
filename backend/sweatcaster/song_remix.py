"""Local B-vocal/C-instrument preparation, isolated from the web server's Python."""
from hashlib import sha256
import json
import os
from pathlib import Path
import shutil
import subprocess
import threading
import wave

from sweatcaster.song_engine import SongEngineError


class SongRemix:
    version = "bs-revive-v2-htdemucs-ft-v1"
    lock = threading.Lock()

    def __init__(self, root):
        self.root = Path(root)

    def config(self):
        path = self.root / "song-stems.json"
        try:
            if path.stat().st_size > 8192:
                return None
            data = json.loads(path.read_text(encoding="utf-8-sig"))
            if not isinstance(data, dict):
                return None
            for key in ("python", "models", "packages"):
                if not isinstance(data.get(key), str) or not Path(data[key]).is_absolute() or not Path(data[key]).exists():
                    return None
            if not Path(data["python"]).is_file() or not (Path(data["packages"]) / "audio_separator" / "separator").is_dir():
                return None
            required = ("bs_roformer_vocals_revive_v2_unwa.ckpt", "config_bs_roformer_vocals_revive_unwa.yaml",
                        "htdemucs_ft.yaml", "f7e0c4bc-ba3fe64a.th", "d12395a8-e57c48e6.th", "92cfc3b6-ef3bcb9c.th", "04573f0d-f3cf25b2.th")
            if not all((Path(data["models"]) / name).is_file() for name in required):
                return None
            return data if shutil.which("ffmpeg") else None
        except (OSError, ValueError, TypeError):
            return None

    def available(self):
        return self.config() is not None

    @staticmethod
    def checked(path, seconds):
        try:
            if not path.is_file() or path.is_symlink() or not 44 < path.stat().st_size <= 70_000_000:
                return False
            with wave.open(str(path)) as audio:
                expected = round(seconds * 44100)
                return (audio.getframerate() == 44100 and audio.getnchannels() == 2 and audio.getsampwidth() == 2
                        and audio.getnframes() == expected and len(audio.readframes(expected)) == expected * 4)
        except (OSError, wave.Error, EOFError):
            return False

    def prepare(self, source, seconds, *, scratch=None):
        config = self.config()
        if config is None:
            raise SongEngineError("PC’ens vokaladskillelse er ikke klar. Opdatér PC-delen, og prøv igen.")
        digest = sha256((self.version + f"/{seconds:.6f}").encode())
        with Path(source).open("rb") as handle:
            for block in iter(lambda: handle.read(1_048_576), b""):
                digest.update(block)
        key = digest.hexdigest()
        folder = scratch or self.root / "remix-cache" / key
        names = ("vocals", "drums", "bass", "other", "backing")
        files = {name: folder / (name + ".wav") for name in names}
        receipt = folder / "complete.json"
        with self.lock:
            if receipt.is_file() and receipt.stat().st_size <= 4096 and all(self.checked(path, seconds) for path in files.values()):
                try:
                    if json.loads(receipt.read_text()) == {"key": key, "version": self.version}:
                        return files
                except (ValueError, OSError):
                    pass
            folder.mkdir(parents=True, exist_ok=True)
            receipt.unlink(missing_ok=True)
            env = {k: v for k, v in os.environ.items() if k.upper() in {
                "PATH", "SYSTEMROOT", "WINDIR", "TEMP", "TMP", "USERPROFILE", "LOCALAPPDATA", "APPDATA", "PROGRAMDATA", "COMSPEC"}}
            env.update(PYTHONPATH=config["packages"], OMP_NUM_THREADS="4", NUMBA_CACHE_DIR=str(folder / "numba"))
            worker = Path(__file__).with_name("song_stem_worker.py")
            with (folder / "worker.log").open("wb") as log:
                try:
                    subprocess.run([config["python"], str(worker), str(Path(source).resolve()), str(folder.resolve()),
                                    config["models"], str(seconds)], env=env, stdin=subprocess.DEVNULL,
                                   stdout=log, stderr=subprocess.STDOUT, check=True, timeout=1800,
                                   creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
                except (subprocess.SubprocessError, OSError) as exc:
                    raise SongEngineError("Vokal og instrumenter kunne ikke skilles ad. Originalen er bevaret; prøv et kortere uddrag.") from exc
            if not all(self.checked(path, seconds) for path in files.values()):
                raise SongEngineError("Et af de adskilte lydspor er ufuldstændigt. Originalen er bevaret.")
            temporary = receipt.with_suffix(".tmp")
            temporary.write_text(json.dumps({"key": key, "version": self.version}))
            temporary.replace(receipt)
            return files

    @staticmethod
    def finish(vocal, backing, destination, seconds):
        """Keep the recorded vocal at its original pitch/time; no ambience or denoiser."""
        executable = shutil.which("ffmpeg")
        if not executable:
            raise SongEngineError("FFmpeg mangler til det færdige vokalmix.")
        filters = "[0:a]volume=1[v];[1:a]volume=0.7[b];[v][b]amix=inputs=2:normalize=0:duration=shortest,alimiter=limit=0.89:level=false:latency=true"
        try:
            subprocess.run([executable, "-v", "error", "-nostdin", "-y", "-i", str(vocal), "-i", str(backing),
                            "-filter_complex", filters, "-t", str(seconds), "-ar", "44100", "-ac", "2", "-c:a", "pcm_s16le", "-f", "wav", str(destination)],
                           check=True, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
                           timeout=120, creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
        except (subprocess.SubprocessError, OSError) as exc:
            raise SongEngineError("Vokalmixet kunne ikke færdiggøres. De adskilte spor er bevaret.") from exc
