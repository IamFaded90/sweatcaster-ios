import io
import json
import struct
import unittest

from probe_fastwan import MAX_HEADER, inspect_header, read_header


class FastWanProbeTests(unittest.TestCase):
    def test_reads_only_header_leaving_weights_unread(self):
        header = {"blocks.0.to_gate_compress.weight": {"shape": [1536, 1536]}}
        encoded = json.dumps(header).encode()
        source = io.BytesIO(struct.pack("<Q", len(encoded)) + encoded + b"WEIGHTS")
        self.assertEqual(read_header(source), header)
        self.assertEqual(source.read(), b"WEIGHTS")
        result = inspect_header(header)
        self.assertEqual(result["status"], "native_runtime_validation_required")
        self.assertFalse(result["current_iphone_runtime_compatible"])
        self.assertFalse(result["full_weights_verified"])

    def test_neither_base_wan_nor_unknown_header_is_mislabeled_as_fastwan_ready(self):
        result = inspect_header({"blocks.0.self_attn.q.weight": {"shape": [1536, 1536]}})
        self.assertEqual(result["status"], "unrecognized_checkpoint_not_validated")
        self.assertFalse(result["current_iphone_runtime_compatible"])
        with self.assertRaises(ValueError):
            inspect_header({})

    def test_malformed_headers_cannot_trigger_unbounded_read(self):
        for data in [b"", struct.pack("<Q", MAX_HEADER + 1), struct.pack("<Q", 15) + b"{}"]:
            with self.assertRaises(ValueError):
                read_header(io.BytesIO(data))


if __name__ == "__main__":
    unittest.main()
