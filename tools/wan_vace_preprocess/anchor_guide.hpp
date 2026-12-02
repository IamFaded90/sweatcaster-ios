#pragma once

#include <cstdint>
#include <optional>

namespace wan_vace {

enum class FrameSource { start_photo, generated, end_photo };

struct GuideFrame {
    FrameSource source;
    static constexpr std::uint8_t generated_rgb = 128;

    bool generates_pixels() const { return source == FrameSource::generated; }
    std::uint8_t generation_mask() const { return generates_pixels() ? 255 : 0; }

    // Both VAE input streams use normalized color. The unselected stream is
    // exactly neutral (0.5); the PC graph supplies RGB 128 for unknown frames.
    float inactive(float normalized_rgb) const { return generates_pixels() ? 0.5f : normalized_rgb; }
    float reactive(float normalized_rgb) const { return generates_pixels() ? normalized_rgb : 0.5f; }
};

// First-frame or first/last-frame guidance as used by FadedAI's Wan VACE PC
// graph. One plan covers the whole clip without allocating an RGB or mask video.
// The caller supplies already oriented and resized photos to the VAE streams.
class AnchorGuide {
public:
    static std::optional<AnchorGuide> make(int frames, int photos) {
        if (frames < 5 || frames > 193 || frames % 4 != 1 || (photos != 1 && photos != 2)) {
            return std::nullopt;
        }
        return AnchorGuide(frames, photos == 2);
    }

    int video_frames() const { return frames_; }

    // The PC graph also sends the first photo as a reference. Its one latent
    // frame precedes the output clip and is trimmed after diffusion.
    int reference_latent_frames() const { return 1; }
    int conditioning_latent_frames() const { return video_latent_frames() + reference_latent_frames(); }

    std::optional<GuideFrame> frame(int index) const {
        if (index < 0 || index >= frames_) {
            return std::nullopt;
        }
        if (index == 0) {
            return GuideFrame{FrameSource::start_photo};
        }
        if (has_end_ && index == frames_ - 1) {
            return GuideFrame{FrameSource::end_photo};
        }
        return GuideFrame{FrameSource::generated};
    }

    // WanVaceToVideo uses nearest-exact on the temporal dimension. Each value
    // is shared by the 64 spatial mask channels because these masks cover the
    // entire frame. The VAE inputs above still carry the pixel-level anchors
    // even when temporal downsampling samples only frames between the anchors.
    std::optional<float> latent_mask(int index) const {
        if (index < 0 || index >= conditioning_latent_frames()) {
            return std::nullopt;
        }
        if (index < reference_latent_frames()) {
            return 0.f;
        }
        const int temporal_index = index - reference_latent_frames();
        const int pixel_index = ((2 * temporal_index + 1) * frames_) / (2 * video_latent_frames());
        return frame(pixel_index)->generates_pixels() ? 1.f : 0.f;
    }

private:
    AnchorGuide(int frames, bool has_end) : frames_(frames), has_end_(has_end) {}
    int video_latent_frames() const { return (frames_ - 1) / 4 + 1; }

    int frames_;
    bool has_end_;
};

} // namespace wan_vace
