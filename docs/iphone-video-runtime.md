# iPhone video: native FastWan port and memory

The existing Wan 2.1 / MediaGenerationKit route remains available. A separate
experimental FastWan route is implemented; it is not base Wan renamed or run
with fewer steps. No IPA was started or pushed.

## Native implementation

- Pinned sd.cpp 9caad4d6c59f46615c21962fc349d67877c9213d and ggml
  704429213520894e6ed9afb88003d8dc60c685f6.
- Import all 60 learned compression-gate tensors in the 885-tensor checkpoint.
- Native 4x4x4 VSA: valid edge-tile means, coarse attention, top-k sparse
  attention and the raw learned gate. Scratch is bounded by a query tile.
- Apple uses Accelerate SGEMM/vDSP. A scalar reference and a Linux BLAS
  surrogate validate the same arithmetic against the original function.
- DMD timesteps 1000, 757, 522 with fresh Gaussian re-noising between steps.
  The final evaluation returns the clean prediction; this is not Euler sampling.
- Swift/C ABI, job-specific cancellation and model release before MP4 export.

The native preparation script produces pinned device/simulator XCFramework
slices and preserves upstream licences. The Xcode embed phase selects the
correct slice. Apple compilation and actual iPhone execution remain untested.

## Models and quality

Three revision-pinned downloads have full size/SHA-256 checks: the official
FastWan checkpoint, UMT5 Q4_K_S and Wan 2.1 VAE. Interrupted transfers resume;
completed pending files survive cancellation during verification. The original
checkpoint is converted once to a shared Q8 GGUF with a verified receipt.
Repair reuses valid downloads. First preparation needs about 21 GB free.

Keep this route experimental until Apple/device validation passes. Its profile
is 848x480 with 33/49 output frames at 16 fps. The model runs its full trained
81-frame window; its causal VAE decodes only the requested prefix. A comparison
of seven sampled frames against full decoding was pixel-identical. This reduces decoder
work and output memory without discarding the model's temporal context.
Tests at 256x256/five frames gave severe artefacts even with original float
weights; a 33-frame denoising window also damaged the last frame. Both short
windows were rejected. An independent PyTorch run using the exact native Q8
checkpoint at 848x480/81 frames produced a clear toy-car sequence, from which
the first 49 frames were exported and visually checked.
This is a quality sanity check, not an iPhone runtime or speed measurement.

CPU and Metal quantized matrix products use different arithmetic. In particular,
ggml CPU Q8 matrix products also quantize activations. Do not equate raw CPU
and GPU output differences with a porting error. Kernel parity passes, but
tiny-window whole-model CPU/PyTorch results do not match tightly, even in F32.
These checks do not prove whole-model Metal parity; Apple/device validation
remains mandatory.

## Pre-release differential review

All 30 native F32 transformer blocks were additionally compared with independent
PyTorch evaluations using the same captured input to each block. Relative L2
errors ranged from 0.000034 to 0.000193; the final projection/unpatchify error
was 0.000000209. The time embedding and modulation errors were below 0.0000003.
This checks the integration of normalization, VSA, learned gates, residuals,
cross-attention and the output layout, rather than only testing the VSA kernel.
The upstream CPU backend uses F16 intermediate convolution/attention values and
an F16 GELU lookup even for F32 weights. Small per-block differences accumulate
and can change sparse top-k choices. The free-running short-window comparison
still differs substantially; the block checks do not establish end-to-end video
quality or Metal equivalence. FastWan stays an explicitly experimental option.

The final review also caught an export contract still requiring the base-Wan
512x320 dimensions. Native clips now use the runtime's 848x480 contract, with
tests rejecting truncated frames/sequences and accepting both output lengths.

## Memory and reliability

- One LocalCompute slot; release voice/song resources first.
- Fresh base-Wan pipeline, zero retained weight cache, restored SDK globals.
- Direct RGB floats or RGB8 to padded BGRA, without PNG/CGImage copies.
- Critical iOS memory-pressure cancellation preserves downloaded models.
- Phase-based footprint/headroom diagnostics contain no prompt or media.
- Stopped/export-failed private jobs remove incomplete output.
- Progress reports three denoising steps, excluding tensor loading.

The decoder still returns a whole decoded frame sequence. This is not a new
streaming exporter. Apple compilation, real RAM peaks, battery/thermal behaviour,
cancellation and 2/3-second quality on an iPhone remain to be tested. No measured
iPhone speed or RAM improvement is claimed from PC checks.

## Sources

- [Official checkpoint](https://huggingface.co/FastVideo/FastWan2.1-T2V-1.3B-Diffusers/tree/25e7ed7f41fd8ce2fdd108688c65e8caf0ce3aef)
- [Pinned FastVideo reference](https://github.com/hao-ai-lab/FastVideo/tree/cbe335895bc8a84ccdcf6757db281928fb12cb14)
- [Pinned native SDK](https://github.com/haplollc/stable-diffusion.cpp/tree/9caad4d6c59f46615c21962fc349d67877c9213d)
