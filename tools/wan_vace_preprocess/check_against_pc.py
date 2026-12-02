"""Compare a compiled inspect_guide binary with the real PC workflow graph."""

import json
from math import floor
from pathlib import Path
import subprocess
import sys
import unittest


ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "backend"))
from sweatcaster.studio_video_workflows import WAN_FALLBACKS, workflow


PHOTOS = {"start.png": 19, "end.png": 211}


def evaluate_synthetic_frames(graph, link):
    """Evaluate the PC graph with uniform synthetic photos, without ComfyUI."""
    node_id, output = link
    if output != 0:
        raise ValueError(f"Unexpected output index: {output}")
    node = graph[node_id]
    inputs = node["inputs"]
    match node["class_type"]:
        case "LoadImage":
            return [PHOTOS[inputs["image"]]]
        case "ImageScale" | "ImageToMask":
            # Scaling a uniform pixel or taking a grayscale pixel's red
            # channel leaves its value unchanged.
            return evaluate_synthetic_frames(graph, inputs["image"])
        case "EmptyImage":
            rgb = inputs["color"]
            if rgb not in (0x000000, 0x808080, 0xFFFFFF):
                raise ValueError(f"Unexpected fill: {rgb:#06x}")
            return [rgb & 0xFF] * inputs["batch_size"]
        case "ImageBatch":
            return evaluate_synthetic_frames(graph, inputs["image1"]) + evaluate_synthetic_frames(graph, inputs["image2"])
        case kind:
            raise ValueError(f"Unsupported guide node: {kind}")


class NativeVaceGuideTests(unittest.TestCase):
    executable: Path

    def test_native_guide_matches_pc_graph_and_comfy_temporal_mask(self):
        for frame_count in (5, 17, 33, 49, 81, 193):
            for mode_id, count in (("wan-image", 1), ("wan-frames", 2)):
                with self.subTest(frames=frame_count, photos=count):
                    native = subprocess.run([self.executable, str(frame_count), str(count)],
                                            capture_output=True, check=True, text=True, timeout=5)
                    guide = json.loads(native.stdout)
                    photos = list(PHOTOS)[:count]
                    graph = workflow(WAN_FALLBACKS[mode_id], "A ball rolls across a desk.",
                                     photos, "guide-fixture", 7, frame_count=frame_count)
                    self.assertEqual(graph["reference"]["class_type"], "WanVaceToVideo")
                    condition = graph["reference"]["inputs"]
                    colors = evaluate_synthetic_frames(graph, condition["control_video"])
                    masks = evaluate_synthetic_frames(graph, condition["control_masks"])
                    refs = evaluate_synthetic_frames(graph, condition["reference_image"])
                    self.assertEqual(refs, [PHOTOS["start.png"]])
                    self.assertEqual(graph["trim"]["inputs"]["trim_amount"], ["reference", 3])
                    self.assertEqual(guide["trim"], len(refs))
                    self.assertEqual(len(guide["frames"]), condition["length"])
                    for actual, color, mask in zip(guide["frames"], colors, masks, strict=True):
                        self.assertEqual(actual[:2], [color, mask])
                        rgb, weight = color / 255, mask / 255
                        self.assertAlmostEqual(actual[2], (rgb - 0.5) * (1 - weight) + 0.5, places=5)
                        self.assertAlmostEqual(actual[3], (rgb - 0.5) * weight + 0.5, places=5)

                    depth = (frame_count - 1) // 4 + 1
                    expected = [0] * len(refs)
                    expected.extend(masks[floor((index + 0.5) * frame_count / depth)] / 255 for index in range(depth))
                    self.assertEqual(guide["latentMask"], expected)

    def test_rejects_malformed_or_unsupported_requests(self):
        for frames, photos in (("1", "1"), ("18", "2"), ("197", "2"), ("17", "0"),
                               ("17", "3"), ("-17", "2"), ("17x", "1"), ("99999999999", "2")):
            with self.subTest(frames=frames, photos=photos):
                outcome = subprocess.run([self.executable, frames, photos], capture_output=True, timeout=5)
                self.assertEqual(outcome.returncode, 2)
                self.assertFalse(outcome.stdout)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: python check_against_pc.py PATH_TO_INSPECT_GUIDE")
    NativeVaceGuideTests.executable = Path(sys.argv.pop()).resolve(strict=True)
    unittest.main()
