#include "sd_cpp_conditioning.hpp"

#include <cmath>
#include <cstdlib>
#include <iostream>

namespace {

void require(bool condition, const char* message) {
    if (!condition) {
        std::cerr << message << '\n';
        std::exit(1);
    }
}

void near(float actual, float expected) {
    require(std::abs(actual - expected) < 1e-6f, "VACE conditioning tensor value differs");
}

// Adapter test: exercise the exact real sd.cpp tensor layout, but inject
// labeled latents in place of model execution to expose any axis mixups.
void check_clip(int frames, bool has_end) {
    constexpr int width = 32, height = 16;
    const auto start = sd::Tensor<float>::full({width, height, 3, 1}, 0.25f);
    const auto end = has_end ? sd::Tensor<float>::full({width, height, 3, 1}, 0.875f) : sd::Tensor<float>{};
    const float gray = 128.f / 255.f;
    int encodes = 0;
    auto encode = [&](const sd::Tensor<float>& input) {
        ++encodes;
        const auto source_depth = encodes == 1 ? 1 : frames;
        require(input.shape() == std::vector<std::int64_t>{width, height, source_depth, 3, 1}, "wrong pixel tensor shape");
        const auto depth = (source_depth - 1) / 4 + 1;
        auto result = sd::Tensor<float>::zeros({width / 8, height / 8, depth, 16, 1});
        for (int time = 0; time < source_depth; ++time) {
            const bool anchored = time == 0 || (has_end && time == source_depth - 1);
            const float photo = time == 0 ? 0.25f : 0.875f;
            const float expected = encodes == 1 ? 0.25f : encodes == 2 ? (anchored ? photo : 0.5f) : (anchored ? 0.5f : gray);
            near(input.index(width - 1, height - 1, time, 2, 0), expected);
        }
        for (int channel = 0; channel < 16; ++channel) {
            for (int time = 0; time < depth; ++time) {
                const float value = static_cast<float>(encodes * 1000 + channel * 100 + time * 10);
                result.index(3, 1, time, channel, 0) = value;
            }
        }
        return result;
    };
    const auto result = wan_vace::encode_anchors(start, end, frames, encode, [] { return false; });
    require(result.has_value(), "valid anchor context rejected");
    require(encodes == 3 && result->sampling_frames == frames + 4 && result->trim_latent_frames == 1, "wrong reference lifecycle");
    const int depth = (frames - 1) / 4 + 2;
    require(result->context.shape() == std::vector<std::int64_t>{4, 2, depth, 96, 1}, "wrong VACE context shape");
    for (int channel = 0; channel < 16; ++channel) {
        near(result->context.index(3, 1, 0, channel, 0), static_cast<float>(1000 + channel * 100));
        near(result->context.index(3, 1, 0, 16 + channel, 0), 0.f);
        for (int time = 1; time < depth; ++time) {
            const int offset = channel * 100 + (time - 1) * 10;
            near(result->context.index(3, 1, time, channel, 0), static_cast<float>(2000 + offset));
            near(result->context.index(3, 1, time, 16 + channel, 0), static_cast<float>(3000 + offset));
        }
    }
    for (int channel = 32; channel < 96; ++channel) {
        near(result->context.index(3, 1, 0, channel, 0), 0.f);
        for (int time = 1; time < depth; ++time) {
            near(result->context.index(3, 1, time, channel, 0), 1.f);
        }
    }

    encodes = 0;
    require(!wan_vace::encode_anchors(start, end, frames, encode, [&] { return encodes == 1; }), "ignored cancellation after VAE");
    require(encodes == 1, "cancellation reached a second VAE call");
    require(!wan_vace::encode_anchors(start, sd::Tensor<float>::zeros({16, 32, 3, 1}), frames, encode, [] { return false; }),
            "accepted different endpoint dimensions");
    require(!wan_vace::encode_anchors(start, end, frames, [](const auto&) { return sd::Tensor<float>{}; }, [] { return false; }),
            "accepted missing VAE latents");
}

} // namespace

int main() {
    for (int frames : {5, 17, 33, 49, 81, 193}) {
        check_clip(frames, false);
        check_clip(frames, true);
    }
    std::cout << "12 native Wan VACE conditioning cases passed\n";
}
