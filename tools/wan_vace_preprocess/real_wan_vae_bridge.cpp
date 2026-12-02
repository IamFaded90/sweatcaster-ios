#include "sd_cpp_conditioning.hpp"

#if defined(_WIN32)
#define VAE_PROBE_EXPORT __declspec(dllexport)
#else
#define VAE_PROBE_EXPORT __attribute__((visibility("default")))
#endif

using EncodeFixture = int (*)(const float*, int, int, int, float*, int);

extern "C" VAE_PROBE_EXPORT int faded_vace_probe(const float* start, const float* end,
                                               int width, int height, int frames,
                                               float* output, int capacity, EncodeFixture encode) {
    // Keep this test bridge small. App-side image preparation will have a
    // separate, hardware-qualified canvas and resource budget.
    if (!start || !output || !encode || capacity <= 0 || width != 32 || height != 32 || frames != 5) {
        return 0;
    }
    const auto pixels = width * height * 3;
    try {
        sd::Tensor<float> first({width, height, 3, 1}, std::vector<float>(start, start + pixels));
        const auto last = end ? sd::Tensor<float>({width, height, 3, 1}, std::vector<float>(end, end + pixels))
                              : sd::Tensor<float>{};
        const auto result = wan_vace::encode_anchors(first, last, frames, [&](const sd::Tensor<float>& source) {
            const int depth = static_cast<int>(source.shape()[2]);
            sd::Tensor<float> latent({width / 8, height / 8, (depth - 1) / 4 + 1, 16, 1});
            if (!encode(source.data(), width, height, depth, latent.data(), static_cast<int>(latent.numel()))) {
                return sd::Tensor<float>{};
            }
            return latent;
        }, [] { return false; });
        if (!result || result->context.numel() != capacity) {
            return 0;
        }
        std::copy_n(result->context.data(), capacity, output);
        return result->trim_latent_frames;
    } catch (const std::exception&) {
        return 0;
    }
}
