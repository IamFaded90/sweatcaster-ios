// SPDX-License-Identifier: Apache-2.0
// Native scalar reference port of FastVideo VSA/DMD. See UPSTREAM.md.
#include "fastwan.h"
#include <algorithm>
#include <cmath>
#include <limits>
#include <numeric>
#include <vector>
#if defined(__APPLE__)
#include <Accelerate/Accelerate.h>
#endif

namespace {
using Tile = std::vector<int>;
std::vector<Tile> tiles(int t, int h, int w) {
    std::vector<Tile> result;
    for (int z = 0; z < t; z += 4) for (int y = 0; y < h; y += 4) for (int x = 0; x < w; x += 4) {
        Tile tile;
        for (int tz = z; tz < std::min(z + 4, t); ++tz)
            for (int ty = y; ty < std::min(y + 4, h); ++ty)
                for (int tx = x; tx < std::min(x + 4, w); ++tx) tile.push_back((tz * h + ty) * w + tx);
        result.push_back(std::move(tile));
    }
    return result;
}
void softmax(std::vector<float> &values) {
    const float top = *std::max_element(values.begin(), values.end());
    double sum = 0;
    for (auto &v : values) { v = std::exp(v - top); sum += v; }
    for (auto &v : values) v = static_cast<float>(v / sum);
}
}

extern "C" double fw_dmd_training_sigma(int step) {
    constexpr double sigma[] = {1.0, 0.7567567229270935, 0.52173912525177};
    return step >= 0 && step < 3 ? sigma[step] : std::numeric_limits<double>::quiet_NaN();
}

extern "C" int fw_dmd_step(const float *xt, const float *velocity, const float *noise,
                           float *out, size_t count, double sigma, double next) {
    if (!xt || !velocity || !out || !count || count > (size_t(1) << 30) ||
        !std::isfinite(sigma) || !std::isfinite(next) || sigma <= 0 || sigma > 1 ||
        next < 0 || next >= sigma || (next > 0 && !noise)) return 1;
    for (size_t i = 0; i < count; ++i) {
        const float clean = xt[i] - static_cast<float>(sigma) * velocity[i];
        out[i] = next == 0 ? clean : static_cast<float>(1 - next) * clean + static_cast<float>(next) * noise[i];
    }
    return 0;
}

extern "C" int fw_vsa(const float *q, const float *k, const float *v, const float *gate,
                      float *out, int t, int h, int w, int heads, int dim,
                      double sparsity, fw_cancel_callback cancelled, void *userdata) {
    if (!q || !k || !v || !gate || !out || t < 1 || h < 1 || w < 1 || t > 128 || h > 128 || w > 128 ||
        heads < 1 || heads > 64 || dim < 1 || dim > 256 || !std::isfinite(sparsity) || sparsity < 0 || sparsity > 1 ||
        int64_t(t) * h * w * heads * dim > (int64_t(1) << 29)) return 1;
    try {
        const auto groups = tiles(t, h, w);
        const int blocks = static_cast<int>(groups.size());
        const int keep = std::max(1, std::min(blocks, int(std::ceil((1 - sparsity) * blocks))));
        const float scale = 1.f / std::sqrt(float(dim));
        const size_t stride = size_t(heads) * dim;
        // Only O(blocks*dim + selected_tokens + blocks) scratch per head.
        // Never allocate a full tokens*tokens attention or padding tensor.
        for (int head = 0; head < heads; ++head) {
            std::vector<float> qc(size_t(blocks) * dim), kc(qc.size()), vc(qc.size());
            for (int b = 0; b < blocks; ++b) {
                if (cancelled && cancelled(userdata)) return 3;
                for (const int token : groups[b]) for (int d = 0; d < dim; ++d) {
                    const size_t index = size_t(token) * stride + size_t(head) * dim + d;
                    qc[size_t(b) * dim + d] += q[index];
                    kc[size_t(b) * dim + d] += k[index];
                    vc[size_t(b) * dim + d] += v[index];
                }
                for (int d = 0; d < dim; ++d) {
                    qc[size_t(b) * dim + d] /= float(groups[b].size());
                    kc[size_t(b) * dim + d] /= float(groups[b].size());
                    vc[size_t(b) * dim + d] /= float(groups[b].size());
                }
            }
            std::vector<float> scores(blocks), coarse(dim);
            std::vector<int> ranked(blocks), selected;
            for (int b = 0; b < blocks; ++b) {
                if (cancelled && cancelled(userdata)) return 3;
                std::fill(coarse.begin(), coarse.end(), 0);
                for (int c = 0; c < blocks; ++c) {
                    float dot = 0;
                    for (int d = 0; d < dim; ++d) dot += qc[size_t(b) * dim + d] * kc[size_t(c) * dim + d];
                    scores[c] = dot * scale;
                }
                std::iota(ranked.begin(), ranked.end(), 0);
                std::partial_sort(ranked.begin(), ranked.begin() + keep, ranked.end(), [&](int a, int c) {
                    return scores[a] == scores[c] ? a < c : scores[a] > scores[c];
                });
                // Tied cutoffs can differ from GPU topk; parity tests avoid ties.
                selected.clear();
                for (int i = 0; i < keep; ++i) selected.insert(selected.end(), groups[ranked[i]].begin(), groups[ranked[i]].end());
                softmax(scores);
                for (int c = 0; c < blocks; ++c) for (int d = 0; d < dim; ++d)
                    coarse[d] += scores[c] * vc[size_t(c) * dim + d];
                std::vector<float> probabilities(selected.size());
                #if defined(__APPLE__)
                // iPhone: blocked BLAS on Accelerate rather than billions of
                // scalar dot products. Scratch is bounded by one 64-token tile.
                const int m = int(groups[b].size()), n = int(selected.size());
                std::vector<float> query(size_t(m) * dim), keys(size_t(n) * dim), values(keys.size());
                std::vector<float> weights(size_t(m) * n), result(size_t(m) * dim);
                for (int i = 0; i < m; ++i) {
                    const size_t base = size_t(groups[b][i]) * stride + size_t(head) * dim;
                    std::copy_n(q + base, dim, query.data() + size_t(i) * dim);
                }
                for (int i = 0; i < n; ++i) {
                    const size_t base = size_t(selected[i]) * stride + size_t(head) * dim;
                    std::copy_n(k + base, dim, keys.data() + size_t(i) * dim);
                    std::copy_n(v + base, dim, values.data() + size_t(i) * dim);
                }
                cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, m, n, dim, scale,
                    query.data(), dim, keys.data(), dim, 0, weights.data(), n);
                if (cancelled && cancelled(userdata)) return 3;
                for (int i = 0; i < m; ++i) {
                    float *row = weights.data() + size_t(i) * n;
                    float top = 0, sum = 0;
                    vDSP_maxv(row, 1, &top, n);
                    top = -top; vDSP_vsadd(row, 1, &top, row, 1, n);
                    vvexpf(row, row, &n);
                    vDSP_sve(row, 1, &sum, n);
                    vDSP_vsdiv(row, 1, &sum, row, 1, n);
                }
                cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans, m, dim, n, 1,
                    weights.data(), n, values.data(), dim, 0, result.data(), dim);
                for (int i = 0; i < m; ++i) {
                    const size_t base = size_t(groups[b][i]) * stride + size_t(head) * dim;
                    for (int d = 0; d < dim; ++d)
                        out[base + d] = result[size_t(i) * dim + d] + gate[base + d] * coarse[d];
                }
                #else
                for (int token : groups[b]) {
                    const size_t base = size_t(token) * stride + size_t(head) * dim;
                    for (size_t j = 0; j < selected.size(); ++j) {
                        float dot = 0;
                        const size_t key = size_t(selected[j]) * stride + size_t(head) * dim;
                        for (int d = 0; d < dim; ++d) dot += q[base + d] * k[key + d];
                        probabilities[j] = dot * scale;
                    }
                    softmax(probabilities);
                    for (int d = 0; d < dim; ++d) {
                        float value = 0;
                        for (size_t j = 0; j < selected.size(); ++j)
                            value += probabilities[j] * v[size_t(selected[j]) * stride + size_t(head) * dim + d];
                        out[base + d] = value + gate[base + d] * coarse[d];
                    }
                }
                #endif
            }
        }
        return 0;
    } catch (const std::bad_alloc &) { return 2; }
      catch (...) { return 1; }
}
