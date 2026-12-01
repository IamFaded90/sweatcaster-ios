# FastWan native kernels

Port derived from the Apache-2.0 FastVideo reference at
`cbe335895bc8a84ccdcf6757db281928fb12cb14`:

- `fastvideo-kernel/python/fastvideo_kernel/ops.py`: coarse block means,
  top-k sparse attention, raw learned gate times coarse output plus sparse output.
- `fastvideo/attention/backends/video_sparse_attn.py`: 4x4x4 tile layout and
  valid edge-tile sizes.
- `fastvideo/pipelines/basic/wan/stages/dmd.py`: flow-to-clean prediction and
  fresh Gaussian re-noising between DMD evaluations. This is not Euler sampling.

The portable C++ implementation is a float32 reference, not a claim of the
original CUDA kernel's bfloat16 bitwise equality or mobile GPU speed. It keeps
only block-sized attention scratch, handles ragged edge tiles without padding
tokens, and never creates a full sequence-by-sequence matrix. Equal scores at
the top-k cutoff use ascending block index; GPU top-k ties can select different
but equally ranked blocks. Apple builds use bounded, tile-by-tile Accelerate
SGEMM/vDSP operations for the sparse branch; Linux keeps the scalar reference.
Both paths run against the same original-function fixtures. Apple's path still
requires actual Apple-platform execution before its performance is claimed.

The binary test fixtures contain seeded random tensors and results from the
pinned upstream `video_sparse_attn` function. `tools/fastwan_reference_fixture.py`
replaces only CUDA primitives with dense PyTorch reference primitives. Fixtures
include a ragged grid with 128-dimensional heads and a larger 9x20x32 token
grid; they contain no user media or prompts. This tests indexing and arithmetic,
not the generated picture quality of a phone profile.

This package alone is not a full video inference runtime. Full-weight import,
native denoiser integration, accelerated kernels and physical iPhone validation
are separate requirements. Keep this distinction in release notes.
