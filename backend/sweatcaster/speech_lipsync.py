"""Optional Rhubarb phonetic cues. Missing/slow analysis never prevents speech."""
from pathlib import Path
from tempfile import TemporaryDirectory
import base64
import json
import math
import os
import shutil
import subprocess

def executable():
    configured = os.environ.get("FADEDAI_RHUBARB", "").strip()
    if configured and Path(configured).is_file():
        return configured
    root = Path(__file__).resolve().parents[2] / "build" / "rhubarb"
    candidates = list(root.glob("*/rhubarb.exe")) + list(root.glob("*/rhubarb"))
    return str(candidates[0]) if candidates else shutil.which("rhubarb")

def valid_cues(payload):
    result = []
    previous = 0.0
    cues = payload.get("mouthCues", []) if isinstance(payload, dict) else []
    if not isinstance(cues, list) or len(cues) > 3000:
        return []
    for cue in cues:
        if not isinstance(cue, dict):
            return []
        start, end, value = cue.get("start"), cue.get("end"), cue.get("value")
        if (type(start) not in (int, float) or type(end) not in (int, float)
            or not math.isfinite(start) or not math.isfinite(end)
            or not 0 <= previous <= start < end <= 90
            or not isinstance(value, str) or len(value) != 1 or value not in "ABCDEFGHX"):
            return []
        result.append(dict(start=start, end=end, value=value))
        previous = end
    return result

def annotate(result, requested=False):
    if requested is not True or not isinstance(result, dict):
        return result
    rhubarb, ffmpeg = executable(), shutil.which("ffmpeg")
    if not rhubarb or not ffmpeg:
        return result
    try:
        raw = base64.b64decode(result.get("audio", ""), validate=True)
        if not 1 <= len(raw) <= 6_000_000:
            return result
        with TemporaryDirectory(prefix="fadedai-mouth-") as directory:
            folder = Path(directory)
            source, wav = folder / "speech.bin", folder / "speech.wav"
            source.write_bytes(raw)
            flags = getattr(subprocess, "CREATE_NO_WINDOW", 0)
            subprocess.run([ffmpeg, "-v", "error", "-nostdin", "-y", "-i", str(source),
                "-t", "90", "-ac", "1", "-ar", "16000", str(wav)],
                check=True, capture_output=True, timeout=6, creationflags=flags)
            done = subprocess.run([rhubarb, "-r", "phonetic", "-f", "json", str(wav)],
                check=True, capture_output=True, timeout=8, creationflags=flags)
            cues = valid_cues(json.loads(done.stdout))
            if cues:
                return {**result, "mouthCues": cues}
    except (OSError, ValueError, TypeError, subprocess.SubprocessError):
        pass
    return result
