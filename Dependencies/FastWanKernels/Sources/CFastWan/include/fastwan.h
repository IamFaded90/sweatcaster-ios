#pragma once
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// Raster BSHD, contiguous float32. Gate is the learned, unbounded projection,
// not a probability: result = sparse_attention + gate * coarse_attention.
// Return 0 success, 1 invalid input, 2 allocation failure, 3 cancellation.
typedef int (*fw_cancel_callback)(void *userdata);
int fw_vsa(const float *q, const float *k, const float *v, const float *gate,
           float *output, int time, int height, int width, int heads, int dim,
           double sparsity, fw_cancel_callback cancelled, void *userdata);
// Flow-prediction DMD: x0 = xt - sigma * velocity; the next step re-noises
// x0 with fresh, externally seeded Gaussian noise. Final sigma is zero.
int fw_dmd_step(const float *xt, const float *velocity, const float *noise,
                float *output, size_t count, double sigma, double next_sigma);
// Nearest entries in FastVideo's float32, shift=8 training-noise table.
// Model timesteps remain 1000, 757, 522; they are not these sigmas * 1000.
double fw_dmd_training_sigma(int step);
#ifdef __cplusplus
}
#endif
