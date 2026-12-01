"""Create CPU parity fixtures by executing FastVideo's pinned VSA function.

Only CUDA kernel primitives are replaced with independent dense PyTorch
references. The coarse/sparse/gate combination is the actual upstream function.
"""
import argparse
import ast
import functools
import math
from pathlib import Path
import runpy
import struct
import torch


def block_mean(value, sizes, block):
    return torch.stack([value[:, :, i * block:i * block + int(size)].mean(2)
                        for i, size in enumerate(sizes)], dim=2)


def topk(scores, keep):
    mask = torch.zeros_like(scores, dtype=torch.bool)
    return mask.scatter_(-1, scores.topk(keep, dim=-1).indices, True)


def sparse_reference(q, k, v, mask, sizes):
    block = q.shape[2] // len(sizes)
    full_mask = mask.repeat_interleave(block, -2).repeat_interleave(block, -1)
    valid = torch.cat([torch.arange(block) < int(size) for size in sizes])
    full_mask = full_mask & valid[None, None, None, :]
    result = torch.softmax((q @ k.transpose(-2, -1) / math.sqrt(q.shape[-1])).masked_fill(~full_mask, -torch.inf), -1) @ v
    return result, None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--upstream", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    upstream = args.upstream
    tree = ast.parse((upstream / "kernel-ops.py").read_text())
    selected = [node for node in tree.body if isinstance(node, ast.FunctionDef)
                and node.name in {"video_sparse_attn", "_combine_coarse_sparse"}]
    namespace = dict(torch=torch, math=math, fused_block_mean=block_mean,
                     fused_topk_mask=topk, block_sparse_attn=sparse_reference)
    exec(compile(ast.Module(body=selected, type_ignores=[]), "pinned-fastvideo-ops.py", "exec"), namespace)
    metadata = runpy.run_path(str(upstream / "vsa_utils.py"))
    args.output.mkdir(parents=True, exist_ok=True)
    torch.manual_seed(504)
    cases = [((1, 1, 1), 1, 8, .8), ((1, 1, 5), 2, 8, 0),
             ((5, 5, 7), 2, 128, .8), ((4, 8, 8), 3, 16, 1), ((9, 20, 32), 2, 8, .8)]
    with torch.no_grad():
        for number, (shape, heads, dim, sparsity) in enumerate(cases):
            data = [torch.randn((1, math.prod(shape), heads, dim)) for _ in range(4)]
            meta = metadata["build_vsa_metadata"](shape, device="cpu")
            sizes = meta["variable_block_sizes"]
            order, reverse, nonpad = meta["tile_partition_indices"], meta["reverse_tile_partition_indices"], meta["non_pad_index"]
            padded = []
            for value in data:
                buffer = torch.zeros((1, len(sizes) * 64, heads, dim))
                buffer[:, nonpad] = value[:, order]
                padded.append(buffer.transpose(1, 2).contiguous())
            keep = max(1, min(len(sizes), math.ceil((1 - sparsity) * len(sizes))))
            output = namespace["video_sparse_attn"](*padded[:3], sizes, sizes, keep,
                block_size=(4, 4, 4), compress_attn_weight=padded[3])
            output = output.transpose(1, 2)[:, nonpad][:, reverse].contiguous()
            file = args.output / f"vsa-{number}.bin"
            with file.open("wb") as handle:
                handle.write(struct.pack("<5id", *shape, heads, dim, sparsity))
                for value in [*data, output]: handle.write(value.numpy().tobytes())
            print(file.name, shape, heads, dim, "keep", keep, flush=True)


if __name__ == "__main__":
    main()
