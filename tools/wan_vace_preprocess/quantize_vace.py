"""Create and verify a local quantized Wan 2.1 VACE GGUF from existing weights."""

import argparse
from collections import Counter
import ctypes
import hashlib
import json
import os
from pathlib import Path
import struct
from uuid import uuid4

from gguf import GGUFReader


VACE_PATCH = "model.diffusion_model.vace_patch_embedding.weight"
QUANTIZATIONS = {"Q8_0": 8, "Q4_K": 12}  # sd_type_t in the pinned sd.cpp header


def safetensor_shapes(path):
    with path.open("rb") as file:
        header_size, = struct.unpack("<Q", file.read(8))
        if not 2 <= header_size <= 4 * 1024 * 1024:
            raise ValueError("Invalid Wan VACE safetensors header")
        header = json.loads(file.read(header_size))
    shapes = {name: value["shape"] for name, value in header.items() if name != "__metadata__"}
    if len(shapes) != 1264 or shapes.get(VACE_PATCH) != [1536, 96, 1, 2, 2]:
        raise ValueError("Expected the complete Wan 2.1 VACE 1.3B checkpoint with its 96-channel control patch")
    return shapes


def compact_shape(shape):
    dimensions = list(shape)
    while len(dimensions) > 1 and dimensions[-1] == 1:
        dimensions.pop()
    return dimensions or [1]


def expected_ggml_shape(shape):
    if len(shape) == 5:
        # The pinned loader merges leading dimensions for each Conv3d weight.
        shape = [shape[0] * shape[1], *shape[2:]]
    return compact_shape(reversed(shape))


def verify_gguf(path, source_shapes, quantization):
    reader = GGUFReader(path, mode="r")
    exported = {tensor.name: tensor for tensor in reader.tensors}
    if len(exported) != len(reader.tensors) or exported.keys() != source_shapes.keys():
        raise ValueError("Converted GGUF has missing, changed or duplicate tensor names")
    for name, shape in source_shapes.items():
        if compact_shape(exported[name].shape) != expected_ggml_shape(shape):
            raise ValueError(f"Converted GGUF changed the shape of {name}")
    dtypes = Counter(tensor.tensor_type.name for tensor in exported.values())
    if not dtypes[quantization]:
        raise ValueError(f"The converter produced no {quantization} tensors")
    return dtypes


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("native_library", type=Path, help="Compiled sd.cpp shared library")
    cli.add_argument("fp16_source", type=Path)
    cli.add_argument("output", type=Path, help="New .gguf file in an existing folder")
    cli.add_argument("--quantization", choices=tuple(QUANTIZATIONS), default="Q8_0")
    args = cli.parse_args()
    source = args.fp16_source.resolve(strict=True)
    output = args.output.resolve()
    if output.suffix != ".gguf" or not output.parent.is_dir() or output.exists():
        raise ValueError("Use a new GGUF destination in an existing folder")
    shapes = safetensor_shapes(source)

    library = ctypes.CDLL(str(args.native_library.resolve(strict=True)))
    convert = library.convert_with_components
    convert.argtypes = [ctypes.c_char_p] * 7 + [ctypes.c_int, ctypes.c_char_p, ctypes.c_bool,
                                              ctypes.c_int, ctypes.c_void_p, ctypes.c_int]
    convert.restype = ctypes.c_bool

    partial = output.with_name(f".{output.stem}.{uuid4().hex}.partial.gguf")
    try:
        # Keep the canonical tensor names from the installed Comfy checkpoint.
        if not convert(os.fsencode(source), None, None, None, None, None, os.fsencode(partial),
                       QUANTIZATIONS[args.quantization], b"", False, 2, None, 0):
            raise RuntimeError("The local native quantizer could not convert the checkpoint")
        dtypes = verify_gguf(partial, shapes, args.quantization)
        with partial.open("rb") as file:
            checksum = hashlib.file_digest(file, "sha256").hexdigest()
        # Both paths fail if a concurrent run created the destination. Windows
        # provides no-replace rename, while POSIX rename would overwrite it.
        if os.name == "nt":
            partial.rename(output)
        else:
            os.link(partial, output)
    finally:
        partial.unlink(missing_ok=True)
    print(f"Verified {len(shapes)} tensors · {dict(dtypes)} · {output.stat().st_size} bytes · SHA-256 {checksum}")


if __name__ == "__main__":
    main()
