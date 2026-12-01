#pragma once
#include <atomic>
#include <algorithm>
#include <limits>
#include "ggml.h"
#include "fastwan.h"

struct FastWanGeometry { int t = 0, h = 0, w = 0; };
inline std::atomic<int> fastwan_native_error{0};
inline std::atomic<bool> fastwan_native_cancelled{false};
inline std::atomic<bool> fastwan_native_detected{false};
inline std::atomic<int> fastwan_native_output_frames{0};
inline void fastwan_attention_callback(ggml_tensor *dst, int ith, int, void *userdata) {
    if (ith != 0) return;
    auto shape = *static_cast<FastWanGeometry *>(userdata);
    auto source = [&](int i) -> const float * {
        GGML_ASSERT(dst->src[i]->type == GGML_TYPE_F32 && ggml_is_contiguous(dst->src[i]));
        return static_cast<const float *>(dst->src[i]->data);
    };
    int status = fastwan_native_cancelled.load() ? 3 : fw_vsa(source(0), source(1), source(2), source(3),
        static_cast<float *>(dst->data), shape.t, shape.h, shape.w, int(dst->ne[1]), int(dst->ne[0]), .8,
        [](void *) -> int { return fastwan_native_cancelled.load() ? 1 : 0; }, nullptr);
    if (status) {
        fastwan_native_error.store(status);
        std::fill_n(static_cast<float *>(dst->data), ggml_nelements(dst), std::numeric_limits<float>::quiet_NaN());
    }
}
