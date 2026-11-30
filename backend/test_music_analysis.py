import numpy as np
import pytest
import soundfile as sf
from sweatcaster.music_analysis import analyze

def test_real_wave_tempo_and_silent_unknown(tmp_path):
    rate = 22050
    signal = np.zeros(rate * 12, dtype=np.float32)
    for frame in range(0, len(signal), rate // 2):
        signal[frame:frame+100] = np.hanning(100) * 0.8
    path = tmp_path / "clicks.wav"
    sf.write(path, signal, rate, subtype="PCM_16")
    result = analyze(path)
    assert result["tempo"] == pytest.approx(120, abs=4)
    assert len(result["energyByQuarter"]) == 4
    sf.write(path, signal * 0, rate)
    silent = analyze(path)
    assert silent["tempo"] is None and silent["rmsDBFS"] == -120

def test_invalid_file_and_duration_cap(tmp_path):
    path = tmp_path / "bad.wav"
    path.write_text("not audio")
    with pytest.raises((ValueError, RuntimeError)): analyze(path)
    sf.write(path, np.zeros(22050 * 181, dtype=np.float32), 22050)
    assert analyze(path)["seconds"] == 180
