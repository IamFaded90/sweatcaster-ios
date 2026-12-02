"""Render synthetic anchors through the opt-in native probe and verify its MP4."""

import argparse
import ctypes
from fractions import Fraction
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time


SIDE = 128
CHANNELS = 3
FRAME_BYTES = SIDE * SIDE * CHANNELS
FPS = 16
SUPPORTED_FRAME_COUNTS = (5, 33)


class NativeVideo(ctypes.Structure):
    _fields_ = [
        ("pixels", ctypes.POINTER(ctypes.c_ubyte)),
        ("width", ctypes.c_int),
        ("height", ctypes.c_int),
        ("count", ctypes.c_int),
        ("channels", ctypes.c_int),
    ]


def load_library(path):
    library = ctypes.CDLL(str(Path(path).resolve(strict=True)))
    library.fw_video_port_version.restype = ctypes.c_int
    library.fw_vace_probe_version.restype = ctypes.c_int
    library.fw_job_create.restype = ctypes.c_void_p
    for operation in (library.fw_job_cancel, library.fw_job_free):
        operation.argtypes = [ctypes.c_void_p]
        operation.restype = None
    library.fw_video_free.argtypes = [ctypes.POINTER(NativeVideo)]
    library.fw_video_free.restype = None
    library.fw_video_error.restype = ctypes.c_char_p
    pixels = ctypes.POINTER(ctypes.c_ubyte)
    library.fw_vace_probe.argtypes = [
        ctypes.c_void_p, *([ctypes.c_char_p] * 4),
        pixels, ctypes.c_size_t, pixels, ctypes.c_size_t,
        ctypes.c_int, ctypes.c_int64, ctypes.POINTER(ctypes.POINTER(NativeVideo)),
    ]
    library.fw_vace_probe.restype = ctypes.c_int
    return library


def ball_image(center_x, color):
    rgb = bytearray([220]) * FRAME_BYTES
    radius = 18
    for y in range(SIDE):
        for x in range(SIDE):
            if (x - center_x) ** 2 + (y - SIDE // 2) ** 2 <= radius ** 2:
                index = (y * SIDE + x) * CHANNELS
                rgb[index : index + CHANNELS] = color
    return (ctypes.c_ubyte * FRAME_BYTES).from_buffer_copy(rgb)


def render(library, models, frame_count, start, end):
    if library.fw_video_port_version() != 1 or library.fw_vace_probe_version() != 2:
        raise RuntimeError("The library does not expose version 2 of the opt-in VACE probe")
    models = [os.fsencode(Path(path).resolve(strict=True)) for path in models]
    job = library.fw_job_create()
    if not job:
        raise RuntimeError("Cannot create the native video job")
    output = ctypes.POINTER(NativeVideo)()
    try:
        code = library.fw_vace_probe(
            job, *models, b"A painted ball rolls slowly across a plain table, fixed camera.",
            start, FRAME_BYTES, end, FRAME_BYTES if end is not None else 0,
            frame_count, 7, ctypes.byref(output),
        )
        if code != 0 or not output:
            raise RuntimeError(f"Native VACE returned {code}: {library.fw_video_error()!r}")
        clip = output.contents
        if not clip.pixels or (clip.width, clip.height, clip.count, clip.channels) != (SIDE, SIDE, frame_count, CHANNELS):
            raise RuntimeError("The native VACE probe returned an invalid frame sequence")
        return ctypes.string_at(clip.pixels, FRAME_BYTES * clip.count)
    finally:
        if output:
            library.fw_video_free(output)
        library.fw_job_free(job)


def export_mp4(rgb, output, frame_count, ffmpeg, ffprobe):
    expected_rgb_bytes = FRAME_BYTES * frame_count
    if len(rgb) != expected_rgb_bytes:
        raise ValueError(f"Expected {expected_rgb_bytes} RGB bytes, got {len(rgb)}")
    if output.suffix.lower() != ".mp4" or output.exists():
        raise ValueError("Choose a new .mp4 output path")
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as temp:
        staged = Path(temp) / "encoded.mp4"
        subprocess.run(
            [ffmpeg, "-v", "error", "-f", "rawvideo", "-pixel_format", "rgb24",
             "-video_size", f"{SIDE}x{SIDE}", "-framerate", str(FPS), "-i", "pipe:0",
             "-an", "-c:v", "libx264", "-pix_fmt", "yuv420p", "-movflags", "+faststart", str(staged)],
            input=rgb, check=True, timeout=30,
        )
        inspected = subprocess.run(
            [ffprobe, "-v", "error", "-select_streams", "v:0", "-count_frames",
             "-show_entries", "stream=codec_name,pix_fmt,width,height,avg_frame_rate,duration,nb_read_frames",
             "-of", "json", str(staged)],
            capture_output=True, check=True, timeout=30,
        )
        stream = json.loads(inspected.stdout)["streams"][0]
        duration = float(stream["duration"])
        if (stream["codec_name"] != "h264" or stream["pix_fmt"] != "yuv420p"
                or (stream["width"], stream["height"]) != (SIDE, SIDE)
                or int(stream["nb_read_frames"]) != frame_count or Fraction(stream["avg_frame_rate"]) != FPS
                or abs(duration - frame_count / FPS) > 0.001):
            raise RuntimeError(f"Encoded MP4 failed frame and duration verification: {stream}")
        if output.exists():
            raise FileExistsError(output)
        staged.rename(output)
    return duration


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--library", type=Path, required=True)
    parser.add_argument("--transformer", type=Path, required=True)
    parser.add_argument("--text-encoder", type=Path, required=True)
    parser.add_argument("--vae", type=Path, required=True)
    parser.add_argument("--frames", type=int, choices=SUPPORTED_FRAME_COUNTS, default=33)
    parser.add_argument("--one-reference", action="store_true", help="Supply only the start anchor")
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--raw-output", type=Path, help="Optional path for the native RGB24 frame sequence")
    parser.add_argument("--ffmpeg", default="ffmpeg")
    parser.add_argument("--ffprobe", default="ffprobe")
    args = parser.parse_args()
    if args.output.suffix.lower() != ".mp4" or args.output.exists():
        parser.error("--output must be a new .mp4 path")
    if args.raw_output is not None and (args.raw_output == args.output or args.raw_output.exists()):
        parser.error("--raw-output must be a new path")

    library = load_library(args.library)
    start = ball_image(30, bytes((40, 100, 235)))
    end = None if args.one_reference else ball_image(96, bytes((235, 70, 40)))
    started = time.monotonic()
    rgb = render(library, (args.transformer, args.text_encoder, args.vae), args.frames, start, end)
    render_seconds = time.monotonic() - started
    hashes = [hashlib.sha256(rgb[offset : offset + FRAME_BYTES]).hexdigest()
              for offset in range(0, len(rgb), FRAME_BYTES)]
    if hashes[0] == hashes[-1]:
        raise RuntimeError("The first and last native frames are identical")
    duration = export_mp4(rgb, args.output, args.frames, args.ffmpeg, args.ffprobe)
    if args.raw_output is not None:
        with args.raw_output.open("xb") as file:
            file.write(rgb)
    anchors = [("Start", start)]
    if end is not None:
        anchors.append(("End", end))
    anchor_error = {
        f"{frame_name}To{anchor_name}": round(sum(abs(actual - expected) for actual, expected in zip(frame, anchor)) / FRAME_BYTES, 2)
        for frame_name, frame in (("first", rgb[:FRAME_BYTES]), ("last", rgb[-FRAME_BYTES:]))
        for anchor_name, anchor in anchors
    }
    print(json.dumps({"result": "pass", "frames": args.frames, "fps": FPS, "width": SIDE, "height": SIDE,
                      "durationSeconds": duration, "renderSeconds": round(render_seconds, 2),
                      "referenceCount": len(anchors), "anchorMeanAbsoluteChannelError": anchor_error,
                      "distinctFrames": len(set(hashes)), "firstFrameSHA256": hashes[0],
                      "lastFrameSHA256": hashes[-1], "output": str(args.output)}, indent=2))


if __name__ == "__main__":
    main()
