"""Read-only bounded music measurements. No model download, network or user path input."""
import math
from pathlib import Path


def analyze(path):
    import numpy as np
    import soundfile as sf
    path = Path(path)
    if path.is_symlink() or not path.is_file() or path.stat().st_size > 70_000_000:
        raise ValueError("Lydfilen kan ikke måles.")
    with sf.SoundFile(path) as source:
        if not 8000 <= source.samplerate <= 192000 or not 1 <= source.channels <= 8:
            raise ValueError("Ugyldigt lydformat.")
        rate = source.samplerate
        channels = source.read(min(len(source), int(rate * 180)), dtype="float32", always_2d=True)
    if channels.size == 0 or not np.isfinite(channels).all():
        raise ValueError("Lydfilen er tom eller beskadiget.")
    # Channel energy is measured before summing, so anti-phase stereo is not called silent.
    rms = float(np.sqrt(np.mean(channels.astype("float64") ** 2)))
    peak = float(np.max(np.abs(channels)))
    quarter = [20 * math.log10(max(1e-6, float(np.sqrt(np.mean(part.astype("float64") ** 2))))) for part in np.array_split(channels, 4) if part.size]
    pulse = None
    beats = np.array([])
    # Silence and very short clips cannot support a tempo estimate. Avoid
    # loading/JIT-compiling the beat tracker for them at all.
    if rms > 1e-4 and len(channels) / rate >= 8:
        import librosa
        y = librosa.resample(np.mean(channels, axis=1), orig_sr=rate, target_sr=22050)
        onset = librosa.onset.onset_strength(y=y, sr=22050, hop_length=512)
        tempo, beats = librosa.beat.beat_track(onset_envelope=onset, sr=22050, hop_length=512)
        if len(beats) >= 4:
            pulse = float(np.asarray(tempo).reshape(-1)[0])
            if not math.isfinite(pulse) or pulse <= 0:
                pulse = None
    intervals = np.diff(beats)
    consistency = max(0.0, 1.0 - float(np.std(intervals) / max(1.0, np.mean(intervals)))) if len(intervals) >= 3 and pulse else 0.0
    return {"seconds": len(channels) / rate, "tempo": pulse, "pulseConfidence": consistency,
            "rmsDBFS": 20 * math.log10(max(1e-6, rms)), "peakDBFS": 20 * math.log10(max(1e-6, peak)),
            "nearClipFraction": float(np.mean(np.abs(channels) >= 0.999)), "energyByQuarter": quarter,
            "method": "PC librosa; pulsregelmæssighed, ikke statistisk sikkerhed"}
