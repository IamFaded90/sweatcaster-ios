"""Inspect the real FastWan checkpoint header without downloading GB of weights.

This is a compatibility probe, not a model converter or an inference runtime.
A header alone cannot validate a native installation or physical-device support.
"""
from __future__ import annotations

import argparse
import json
import struct
from pathlib import Path
from typing import Any

REPO = "FastVideo/FastWan2.1-T2V-1.3B-Diffusers"
REVISION = "25e7ed7f41fd8ce2fdd108688c65e8caf0ce3aef"
WEIGHTS_SHA256 = "b01c847916349edb53f93338142b78077277140a8247332e354bcf6a00840b49"
WEIGHTS_BYTES = 5_959_377_056
MAX_HEADER = 4 * 1024 * 1024


def read_header(stream: Any) -> dict[str, Any]:
    prefix = stream.read(8)
    if len(prefix) != 8:
        raise ValueError("Truncated safetensors prefix")
    length = struct.unpack("<Q", prefix)[0]
    if not 2 <= length <= MAX_HEADER:
        raise ValueError("Unexpected safetensors header size")
    raw = stream.read(length)
    if len(raw) != length:
        raise ValueError("Truncated safetensors header")
    header = json.loads(raw)
    if not isinstance(header, dict):
        raise ValueError("Invalid safetensors header")
    return header


def inspect_header(header: dict[str, Any]) -> dict[str, Any]:
    tensors = {key: value for key, value in header.items() if key != "__metadata__"}
    if not tensors or not all(isinstance(value, dict) and "shape" in value for value in tensors.values()):
        raise ValueError("Missing tensor metadata")
    gates = sorted(key for key in tensors if ".to_gate_compress." in key)
    return {
        "model": REPO,
        "revision": REVISION,
        "expected_full_weights_sha256": WEIGHTS_SHA256,
        "expected_full_weights_bytes": WEIGHTS_BYTES,
        "full_weights_verified": False,
        "tensor_count": len(tensors),
        "compression_gate_tensors": len(gates),
        "gate_examples": gates[:2],
        "official_dmd_timesteps": [1000, 757, 522],
        "official_vsa_sparsity": 0.8,
        "current_iphone_runtime_compatible": False,
        "status": "native_runtime_validation_required" if gates else "unrecognized_checkpoint_not_validated",
        "note": "Header inspection only. No weights downloaded, converted or run. Do not ignore VSA gates or run base Wan at 3 steps.",
    }


def remote_header() -> dict[str, Any]:
    import requests

    url = f"https://huggingface.co/{REPO}/resolve/{REVISION}/transformer/diffusion_pytorch_model.safetensors"
    # Even if the server ignores Range, read only the bounded header and close
    # the connection. Never let a compatibility check fetch the entire model.
    with requests.Session() as session:
        with session.get(url, headers={"Range": f"bytes=0-{MAX_HEADER + 7}"},
                         stream=True, timeout=(15, 45)) as response:
            if response.status_code not in (200, 206):
                raise ValueError(f"Model server returned HTTP {response.status_code}")
            if response.status_code == 206 and not response.headers.get("Content-Range", "").startswith("bytes 0-"):
                raise ValueError("Model server returned the wrong byte range")
            response.raw.decode_content = True
            return read_header(response.raw)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--header-json", type=Path, help="Use a previously captured tensor header; no network")
    parser.add_argument("--report", type=Path, required=True)
    args = parser.parse_args()
    header = json.loads(args.header_json.read_text(encoding="utf-8")) if args.header_json else remote_header()
    report = inspect_header(header)
    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(json.dumps({key: report[key] for key in ["status", "tensor_count", "compression_gate_tensors",
                                                "current_iphone_runtime_compatible"]}))


if __name__ == "__main__":
    main()
