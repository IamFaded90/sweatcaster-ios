"""One short-lived process. Reuses pinned model files; never sends audio online."""
import gc
import logging
from pathlib import Path
import subprocess
import sys


def main(source, output, models, seconds):
    import numpy as np
    import soundfile as sf
    import torch
    from audio_separator.separator import Separator

    seconds = float(seconds)
    if not 10 <= seconds <= 180:
        raise ValueError("Invalid duration")
    output = Path(output)
    output.mkdir(parents=True, exist_ok=True)
    source_wave = output / "input.wav"
    subprocess.run(["ffmpeg", "-v", "error", "-nostdin", "-y", "-i", source, "-t", str(seconds),
                    "-ar", "44100", "-ac", "2", "-c:a", "pcm_f32le", str(source_wave)], check=True)
    torch.set_num_threads(4)
    torch.manual_seed(42)
    for model, mapping in [
        ("bs_roformer_vocals_revive_v2_unwa.ckpt", {"Vocals": "vocals", "Instrumental": "bs-backing"}),
        ("htdemucs_ft.yaml", {"Vocals": "c-vocals", "Drums": "drums", "Bass": "bass", "Other": "other"})
    ]:
        separator = Separator(log_level=logging.WARNING, model_file_dir=models, output_dir=str(output),
            output_format="WAV", use_soundfile=True, use_autocast=True,
            normalization_threshold=.99, amplification_threshold=0,
            mdxc_params={"segment_size": 512, "override_model_segment_size": False, "batch_size": 1, "overlap": 8, "pitch_shift": 0},
            demucs_params={"segment_size": "7", "shifts": 2, "overlap": .5, "segments_enabled": True})
        # ACE may still have its idle model on the GPU. Use CPU instead of
        # loading a second large model into too little VRAM.
        if torch.cuda.is_available() and torch.cuda.mem_get_info()[0] < 3_500_000_000:
            separator.torch_device = torch.device("cpu")
            separator.onnx_execution_provider = ["CPUExecutionProvider"]
            separator.use_autocast = False
        separator.load_model(model_filename=model)
        separator.separate(str(source_wave), custom_output_names=mapping)
        del separator
        gc.collect()
        if torch.cuda.is_available():
            torch.cuda.empty_cache()
    frames = round(seconds * 44100)
    backing = np.zeros((frames, 2), dtype=np.float32)
    for name in ("vocals", "drums", "bass", "other"):
        path = output / (name + ".wav")
        data, rate = sf.read(path, dtype="float32", always_2d=True)
        if rate != 44100 or data.shape[1] != 2 or len(data) < frames or not np.isfinite(data).all():
            raise ValueError("Incomplete separated stem")
        data = data[:frames]
        if name != "vocals":
            backing += data
        sf.write(path, data, rate, subtype="PCM_16")
    # One common attenuation for the accompaniment; never normalise each
    # instrument independently or change the isolated vocal's stereo phase.
    backing *= min(1, .95 / max(1e-6, float(np.max(np.abs(backing)))))
    sf.write(output / "backing.wav", backing, 44100, subtype="PCM_16")
    for name in ("input.wav", "c-vocals.wav", "bs-backing.wav"):
        (output / name).unlink(missing_ok=True)


if __name__ == "__main__":
    main(*sys.argv[1:])
