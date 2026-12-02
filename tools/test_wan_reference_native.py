"""Portable checks of the Wan reference patch and the pinned FastWan source."""

from contextlib import redirect_stdout
import ctypes
from io import StringIO
import os
from pathlib import Path
import shutil
import sys
import tempfile
import unittest
from unittest.mock import patch as mock_patch

import prepare_fastwan_native as native
from wan_vace_preprocess import apply_sd_cpp_experiment as experiment
from wan_vace_preprocess.verify_native_probe import FRAME_BYTES, NativeVideo, SUPPORTED_FRAME_COUNTS, load_library


ROOT = Path(__file__).resolve().parents[1]
PINNED_FASTWAN = ROOT / ".build/fastwan-port/sd-cpp"
VACE_FLAG = "faded_vace_frame_anchors"
VIDEO = Path("src/pipeline/video.cpp")
HEADER = Path("include/stable-diffusion.h")
CONDITIONING = Path("src/faded_vace_experiment/sd_cpp_conditioning.hpp")


class WanReferencePatchTests(unittest.TestCase):
    def test_patch_rejects_different_source_before_writing(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for name in (HEADER, VIDEO):
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(b"unexpected upstream")
            with self.assertRaisesRegex(ValueError, "exactly one matching source anchor"):
                experiment.patch(root)
            self.assertEqual((root / HEADER).read_bytes(), b"unexpected upstream")
            self.assertEqual((root / VIDEO).read_bytes(), b"unexpected upstream")
            self.assertFalse((root / CONDITIONING).parent.exists())

    def test_vace_patch_works_with_pinned_fastwan_source(self):
        source = Path(os.environ.get("FADEDAI_NATIVE_TEST_FASTWAN_SOURCES", PINNED_FASTWAN))
        if not (source / VIDEO).is_file() and source == PINNED_FASTWAN:
            self.skipTest("local pinned FastWan SDK sources are unavailable")
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for name in (HEADER, VIDEO):
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(source / name, path)
            fastwan_video = (root / VIDEO).read_text(encoding="utf-8")
            self.assertIn("fastwan_native_output_frames.load()", fastwan_video)
            self.assertNotIn(VACE_FLAG, (root / HEADER).read_text(encoding="utf-8"))

            experiment.patch(root)

            video = (root / VIDEO).read_text(encoding="utf-8")
            header = (root / HEADER).read_text(encoding="utf-8")
            self.assertTrue(video.startswith('#include "fastwan/adapter.hpp"\n'))
            for hook in ("fastwan_native_output_frames.load()", "wan_vace::encode_anchors(",
                         "latents.ref_image_num = conditioning->trim_latent_frames"):
                self.assertIn(hook, video)
            self.assertEqual(header.count(f"bool {VACE_FLAG};"), 1)
            self.assertTrue((root / CONDITIONING).is_file())
            with self.assertRaisesRegex(ValueError, "already present"):
                experiment.patch(root)
            self.assertEqual((root / VIDEO).read_text(encoding="utf-8"), video)
            self.assertEqual((root / HEADER).read_text(encoding="utf-8"), header)

    def test_prepare_uses_separate_source_cache_and_patches_only_the_opt_in(self):
        signatures = [native.signature(False), native.signature(True)]
        self.assertNotEqual(*signatures)
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            with (mock_patch.object(native, "ROOT", root),
                  mock_patch.object(native, "OUTPUT", root / "FastWanNative.xcframework"),
                  mock_patch.object(native, "signature", side_effect=signatures),
                  mock_patch.object(native, "fetch") as fetch,
                  mock_patch.object(native, "patch") as fastwan_patch,
                  mock_patch.object(experiment, "patch") as vace_patch):
                prepared = []
                for flags in ([], ["--with-vace-probe"]):
                    argv = ["prepare_fastwan_native.py", "--sources-only", *flags]
                    with (mock_patch.dict(os.environ, {"FADEDAI_WITH_VACE_PROBE": "0"}),
                          mock_patch.object(sys, "argv", argv), redirect_stdout(StringIO()) as output):
                        native.main()
                    prepared.append(Path(output.getvalue().strip()))
                self.assertNotEqual(*prepared)
                self.assertEqual(fetch.call_count, 4)
                self.assertEqual([call.args for call in fastwan_patch.call_args_list],
                                 [(prepared[0],), (prepared[1],)])
                vace_patch.assert_called_once_with(prepared[1])


class WanReferenceABITests(unittest.TestCase):
    def library(self, environment_key):
        path = os.environ.get(environment_key)
        if not path:
            self.skipTest(f"set {environment_key} to a locally compiled library")
        library = load_library(path)
        self.assertEqual(library.fw_video_port_version(), 1)
        return library

    def test_default_native_library_has_inactive_probe(self):
        library = self.library("FADEDAI_TEST_VACE_DISABLED_LIBRARY")
        self.assertEqual(library.fw_vace_probe_version(), 0)
        clip = ctypes.cast(1, ctypes.POINTER(NativeVideo))
        code = library.fw_vace_probe(None, None, None, None, None, None, 0, None, 0, 33, 7,
                                     ctypes.byref(clip))
        self.assertNotEqual(code, 0)
        self.assertFalse(clip)
        self.assertIn(b"not part of this native build", library.fw_video_error())

    def test_opt_in_native_library_rejects_bad_rasters_and_precancelled_jobs(self):
        library = self.library("FADEDAI_TEST_VACE_ENABLED_LIBRARY")
        self.assertEqual(library.fw_vace_probe_version(), 2)
        job = library.fw_job_create()
        self.assertIsNotNone(job)
        self.addCleanup(library.fw_job_free, job)
        rgb = (ctypes.c_ubyte * FRAME_BYTES)()
        missing_path = b"unreachable.gguf"
        context = (job, missing_path, missing_path, missing_path, b"Roll a ball across the floor")
        for frame_count in SUPPORTED_FRAME_COUNTS:
            for start_count, end, end_count in ((0, None, 0), (FRAME_BYTES, None, 1),
                                                (FRAME_BYTES, rgb, FRAME_BYTES - 1)):
                with self.subTest(frame_count=frame_count, start_count=start_count, end_count=end_count):
                    clip = ctypes.cast(1, ctypes.POINTER(NativeVideo))
                    code = library.fw_vace_probe(*context, rgb, start_count, end, end_count,
                                                 frame_count, 7, ctypes.byref(clip))
                    self.assertNotEqual(code, 0)
                    self.assertFalse(clip)
                    self.assertIn(b"Invalid reference video request", library.fw_video_error())
        library.fw_job_cancel(job)
        for frame_count in SUPPORTED_FRAME_COUNTS:
            for end, end_count in ((None, 0), (rgb, FRAME_BYTES)):
                with self.subTest(accepted_frame_count=frame_count, end_count=end_count):
                    clip = ctypes.cast(1, ctypes.POINTER(NativeVideo))
                    code = library.fw_vace_probe(*context, rgb, FRAME_BYTES, end, end_count,
                                                 frame_count, 7, ctypes.byref(clip))
                    self.assertEqual(code, 3)
                    self.assertFalse(clip)
        for frame_count in (-1, 0, 4, 17, 32, 34, 49, 2 ** 31 - 1):
            with self.subTest(rejected_frame_count=frame_count):
                clip = ctypes.cast(1, ctypes.POINTER(NativeVideo))
                code = library.fw_vace_probe(*context, rgb, FRAME_BYTES, rgb, FRAME_BYTES,
                                             frame_count, 7, ctypes.byref(clip))
                self.assertEqual(code, 1)
                self.assertFalse(clip)
                self.assertIn(b"Invalid reference video request", library.fw_video_error())


if __name__ == "__main__":
    unittest.main()
