"""Local acoustic end-of-turn detection for the Windows call with Arian."""

from functools import lru_cache
import atexit
import hashlib
import logging
import os
from pathlib import Path
from queue import Empty, Queue
import struct
import subprocess
import sys
from tempfile import NamedTemporaryFile
from threading import Lock, Thread
from urllib.request import urlopen


MODEL = "smart-turn-v3.2-cpu.onnx"
REVISION = "f766f81d3cfdf7737ac64aad813d91bbfd56bf93"
URL = f"https://huggingface.co/pipecat-ai/smart-turn-v3/resolve/{REVISION}/{MODEL}"
DIGEST = "2bb026316b14a660486a75b1733cd3fbab8c2fd0314dc9af7be49f8cca967e4f"
SIZE = 8_679_182
MAX_SAMPLES = 8 * 16_000
_lock = Lock()
HIDDEN = getattr(subprocess, "CREATE_NO_WINDOW", 0)
_worker = None


def model_file():
    releases = Path(__file__).resolve().parents[2]
    if releases.name == "releases":
        return releases.parent / "models" / MODEL
    return Path(os.environ["LOCALAPPDATA"]) / "FadedAI" / "WindowsApp" / "models" / MODEL


def install(target):
    """Atomic, pinned download. Calls never need the network."""
    target = Path(target)
    if target.is_file() and target.stat().st_size == SIZE and hashlib.sha256(target.read_bytes()).hexdigest() == DIGEST:
        return
    target.parent.mkdir(parents=True, exist_ok=True)
    temporary = None
    try:
        with NamedTemporaryFile(dir=target.parent, delete=False) as out:
            temporary = Path(out.name)
            with urlopen(URL, timeout=20) as response:
                weights = response.read(SIZE + 1)
            if len(weights) != SIZE or hashlib.sha256(weights).hexdigest() != DIGEST:
                raise ValueError("Samtalemodellens kontrolsum stemmer ikke.")
            out.write(weights)
        os.replace(temporary, target)
    finally:
        if temporary:
            temporary.unlink(missing_ok=True)


@lru_cache(maxsize=1)
def _filters():
    # Whisper uses 80 area-normalized Slaney mel bands between 0 and 8 kHz.
    import numpy as np
    log_step = np.log(6.4) / 27
    mels = np.linspace(0, 15 + np.log(8) / log_step, 82)
    edges = np.where(mels < 15, mels * (200 / 3), 1000 * np.exp((mels - 15) * log_step))
    freq = np.linspace(0, 8000, 201)
    left = (freq - edges[:-2, None]) / np.diff(edges)[:-1, None]
    right = (edges[2:, None] - freq) / np.diff(edges)[1:, None]
    bands = np.maximum(0, np.minimum(left, right)) * (2 / (edges[2:] - edges[:-2]))[:, None]
    return np.hanning(401)[:-1], bands


def _features(pcm):
    import numpy as np
    audio = np.frombuffer(pcm, dtype="<i2").astype(np.float32) / 32768
    audio = np.pad(audio, (MAX_SAMPLES - audio.size, 0))
    audio = (audio - audio.mean()) / np.sqrt(audio.var() + 1e-7)
    window, bands = _filters()
    frames = np.lib.stride_tricks.sliding_window_view(np.pad(audio, (200, 200), mode="reflect"), 400)[::160][:-1]
    power = np.abs(np.fft.rfft(frames * window, axis=1)) ** 2
    mel = np.log10(np.maximum(1e-10, bands @ power.T))
    return ((np.maximum(mel, mel.max() - 8) + 4) / 4).astype(np.float32)[None, ...]


@lru_cache(maxsize=1)
def _session(path, modification_time):
    import onnxruntime as ort
    options = ort.SessionOptions()
    options.intra_op_num_threads = 2
    options.inter_op_num_threads = 1
    return ort.InferenceSession(str(path), options, providers=["CPUExecutionProvider"])


def _infer(path, pcm):
    session = _session(path, path.stat().st_mtime_ns)
    return session.run(None, {"input_features": _features(pcm)})[0].item() > 0.5


def _desktop_python():
    return Path(sys.executable).with_name("python.exe") if os.name == "nt" else Path(sys.executable)


def _candidates(directory):
    if __package__:
        from .desktop_runtime import checkpoint
    else:
        from desktop_runtime import checkpoint
    root = checkpoint()
    private = directory / f"turn-runtime-py{sys.version_info.major}{sys.version_info.minor}"
    suffix = "Scripts/python.exe" if os.name == "nt" else "bin/python"
    return {"paired": root / ".venv" / suffix if root else None,
            "desktop": _desktop_python(), "private": private / suffix}


def _command(python, mode, path):
    return [str(python), "-I", "-B", str(Path(__file__).resolve()), mode, str(path)]


def configure(path):
    candidates = _candidates(path.parent)
    def works(executable):
        if not executable or not executable.is_file():
            return False
        try:
            return subprocess.run(_command(executable, "--probe", path), capture_output=True,
                                  timeout=35, creationflags=HIDDEN).returncode == 0
        except (OSError, subprocess.TimeoutExpired):
            return False
    for mode, python in candidates.items():
        if works(python):
            break
    else:
        mode, python = "private", candidates["private"]
        private = python.parents[1]
        subprocess.run([str(_desktop_python()), "-I", "-m", "venv", str(private)], timeout=120,
                       check=True, creationflags=HIDDEN)
        subprocess.run([str(python), "-I", "-m", "pip", "--disable-pip-version-check", "install",
                        "--only-binary=:all:", "--timeout", "15", "--retries", "1",
                        "numpy>=1.26,<3", "onnxruntime>=1.20,<2"], timeout=240, check=True, creationflags=HIDDEN)
        if not works(python):
            raise RuntimeError("Den isolerede talemotor kunne ikke gennemføre sin lydprøve.")
    with NamedTemporaryFile(mode="w", dir=path.parent, delete=False, encoding="ascii") as out:
        out.write(mode)
    try:
        os.replace(out.name, path.parent / "turn-runtime.txt")
    finally:
        Path(out.name).unlink(missing_ok=True)


def _serve(path):
    # Keep model weights warm in their own interpreter. Startup imports and DLLs cannot
    # replace the numpy/ONNX packages used by the desktop or the paired iPhone server.
    reader, writer = sys.stdin.buffer, sys.stdout.buffer
    while header := reader.read(4):
        if len(header) != 4:
            return
        length, = struct.unpack("<I", header)
        if not 0 < length <= MAX_SAMPLES * 2 or length % 2:
            return
        pcm = reader.read(length)
        if len(pcm) != length:
            return
        writer.write(b"1" if _infer(path, pcm) else b"0")
        writer.flush()


class _Worker:
    def __init__(self, path):
        mode = (path.parent / "turn-runtime.txt").read_text(encoding="ascii").strip()
        python = _candidates(path.parent).get(mode)
        if not python or not python.is_file():
            raise RuntimeError("Den valgte lokale talemotor er ikke tilgængelig.")
        self.path = path
        self.proc = subprocess.Popen(_command(python, "--worker", path), stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     stderr=subprocess.DEVNULL, creationflags=HIDDEN)
        self.requests = Queue()
        self.replies = Queue()
        Thread(target=self._exchange, daemon=True).start()

    def _exchange(self):
        try:
            while pcm := self.requests.get():
                self.proc.stdin.write(struct.pack("<I", len(pcm)) + pcm)
                self.proc.stdin.flush()
                response = self.proc.stdout.read(1)
                if not response:
                    break
                self.replies.put(response)
        except (OSError, ValueError):
            pass
        finally:
            self.proc.stdin.close()
            self.proc.stdout.close()
            self.replies.put(b"")

    def predict(self, pcm):
        self.requests.put(pcm)
        result = self.replies.get(timeout=5)
        if result not in (b"0", b"1"):
            raise RuntimeError("Den lokale talemotor stoppede.")
        return result == b"1"

    def close(self):
        self.requests.put(None)
        if self.proc.poll() is None:
            self.proc.kill()
        self.proc.wait(timeout=3)


@atexit.register
def close():
    global _worker
    with _lock:
        if _worker:
            _worker.close()
            _worker = None


def predict(pcm):
    global _worker
    if len(pcm) < 2 or len(pcm) % 2 or len(pcm) > MAX_SAMPLES * 2:
        raise ValueError("Ugyldigt lyduddrag til turtagning.")
    path = model_file()
    if not path.is_file():
        return {"available": False}
    with _lock:
        try:
            if _worker and (_worker.path != path or _worker.proc.poll() is not None):
                _worker.close()
                _worker = None
            if _worker is None:
                _worker = _Worker(path)
            return {"available": True, "complete": _worker.predict(pcm)}
        except (OSError, RuntimeError, Empty):
            if _worker:
                _worker.close()
                _worker = None
            logging.getLogger(__name__).exception("Den lokale samtalemodel kunne ikke køres")
            return {"available": False}


if __name__ == "__main__":
    import argparse
    parser = argparse.ArgumentParser(description="Hent den lokale Pipecat Smart Turn-model til Windows.")
    commands = parser.add_mutually_exclusive_group(required=True)
    commands.add_argument("--install", type=Path)
    commands.add_argument("--probe", type=Path)
    commands.add_argument("--worker", type=Path)
    commands.add_argument("--check", action="store_true")
    args = parser.parse_args()
    if args.install:
        path = args.install / MODEL
        install(path)
        configure(path)
    elif args.probe:
        _infer(args.probe, bytes(32000))
    elif args.worker:
        _serve(args.worker)
    else:
        raise SystemExit(0 if predict(bytes(32000))["available"] else 1)
