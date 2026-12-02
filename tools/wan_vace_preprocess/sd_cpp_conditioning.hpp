#pragma once

#include "anchor_guide.hpp"
#include "core/tensor.hpp"

#include <algorithm>
#include <cstdint>
#include <optional>
#include <utility>
#include <vector>

namespace wan_vace {

struct AnchorConditioning {
    sd::Tensor<float> context;
    int sampling_frames;
    int trim_latent_frames;
};

// Compose the actual Wan2.1 VACE tensor in sd.cpp's [W,H,T,C,B] order.
// Input images are normalized, resized RGB in [W,H,C,1]. The encoder supplies
// diffusion-normalized Wan 2.1 latents, as StableDiffusionGGML::encode_first_stage does.
// Both VAE input streams are built and released one at a time.
template <typename Encode, typename Cancelled>
std::optional<AnchorConditioning> encode_anchors(const sd::Tensor<float>& start,
                                                 const sd::Tensor<float>& end,
                                                 int frames,
                                                 Encode&& encode,
                                                 Cancelled&& cancelled) {
    constexpr int stride = 8;
    constexpr int latent_channels = 16;
    constexpr int mask_channels = stride * stride;
    const auto guide = AnchorGuide::make(frames, end.empty() ? 1 : 2);
    if (!guide || start.dim() != 4 || start.shape()[2] != 3 || start.shape()[3] != 1 ||
        (!end.empty() && start.shape() != end.shape()) || cancelled()) {
        return std::nullopt;
    }
    const auto width = start.shape()[0], height = start.shape()[1];
    if (width < 16 || height < 16 || width > 1536 || height > 1536 || width % 16 || height % 16) {
        return std::nullopt;
    }
    const auto latent_width = width / stride, latent_height = height / stride;
    const int depth = guide->conditioning_latent_frames();
    const int trim = guide->reference_latent_frames();
    const int video_depth = depth - trim;
    const auto pixels_per_frame = width * height;

    auto encode_stream = [&](bool inactive) {
        const float neutral = inactive ? 0.5f : static_cast<float>(GuideFrame::generated_rgb) / 255.f;
        auto stream = sd::full<float>({width, height, frames, 3, 1}, neutral);
        for (int frame = 0; frame < frames; ++frame) {
            const auto part = guide->frame(frame).value();
            if (part.generates_pixels()) {
                continue;
            }
            const auto& photo = part.source == FrameSource::start_photo ? start : end;
            for (int channel = 0; channel < 3; ++channel) {
                auto* target = stream.data() + (channel * frames + frame) * pixels_per_frame;
                if (inactive) {
                    std::copy_n(photo.data() + channel * pixels_per_frame, pixels_per_frame, target);
                } else {
                    std::fill_n(target, pixels_per_frame, 0.5f);
                }
            }
        }
        return encode(stream);
    };

    const auto reference = encode(start.reshape({width, height, trim, 3, 1}));
    if (reference.shape() != std::vector<std::int64_t>{latent_width, latent_height, trim, latent_channels, 1} || cancelled()) {
        return std::nullopt;
    }
    const std::vector<std::int64_t> video_shape = {latent_width, latent_height, video_depth, latent_channels, 1};
    const auto inactive = encode_stream(true);
    if (inactive.shape() != video_shape || cancelled()) {
        return std::nullopt;
    }
    const auto reactive = encode_stream(false);
    if (reactive.shape() != video_shape || cancelled()) {
        return std::nullopt;
    }

    // One output allocation. Each channel is contiguous across all timesteps.
    // The extra reference frame contributes only to the inactive channels.
    auto context = sd::zeros<float>({latent_width, latent_height, depth, 2 * latent_channels + mask_channels, 1});
    const auto latent_plane = latent_width * latent_height;
    const auto video_slice = video_depth * latent_plane;
    const auto channel_slice = depth * latent_plane;
    for (int channel = 0; channel < latent_channels; ++channel) {
        auto* const inactive_target = context.data() + channel * channel_slice;
        auto* const reactive_target = context.data() + (latent_channels + channel) * channel_slice;
        std::copy_n(reference.data() + channel * trim * latent_plane, trim * latent_plane, inactive_target);
        std::copy_n(inactive.data() + channel * video_slice, video_slice, inactive_target + trim * latent_plane);
        std::copy_n(reactive.data() + channel * video_slice, video_slice, reactive_target + trim * latent_plane);
    }
    for (int channel = 2 * latent_channels; channel < 2 * latent_channels + mask_channels; ++channel) {
        for (int frame = 0; frame < depth; ++frame) {
            const float mask = guide->latent_mask(frame).value();
            std::fill_n(context.data() + channel * channel_slice + frame * latent_plane, latent_plane, mask);
        }
    }
    if (cancelled()) {
        return std::nullopt;
    }
    return AnchorConditioning{std::move(context), frames + 4 * trim, trim};
}

} // namespace wan_vace
