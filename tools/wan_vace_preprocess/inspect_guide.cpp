#include "anchor_guide.hpp"

#include <charconv>
#include <iostream>
#include <string_view>

using wan_vace::AnchorGuide;
using wan_vace::FrameSource;
using wan_vace::GuideFrame;

namespace {

bool parse_integer(const std::string_view text, int& value) {
    const auto parsed = std::from_chars(text.data(), text.data() + text.size(), value);
    return parsed.ec == std::errc{} && parsed.ptr == text.data() + text.size();
}

// A synthetic grayscale pixel represents each endpoint. Different values make
// dropped, repeated or rearranged source frames visible to the PC oracle.
std::uint8_t sample_pixel(FrameSource source) {
    switch (source) {
        case FrameSource::start_photo: return 19;
        case FrameSource::end_photo: return 211;
        case FrameSource::generated: return GuideFrame::generated_rgb;
    }
    return 0;
}

} // namespace

int main(int argc, char** argv) {
    int frames = 0;
    int photos = 0;
    if (argc != 3 || !parse_integer(argv[1], frames) || !parse_integer(argv[2], photos)) {
        return 2;
    }
    const auto guide = AnchorGuide::make(frames, photos);
    if (!guide) {
        return 2;
    }
    if (guide->frame(-1) || guide->frame(frames) || guide->latent_mask(-1) ||
        guide->latent_mask(guide->conditioning_latent_frames())) {
        return 3;
    }

    std::cout << "{\"trim\":" << guide->reference_latent_frames() << ",\"frames\":[";
    for (int index = 0; index < guide->video_frames(); ++index) {
        if (index > 0) {
            std::cout << ',';
        }
        const GuideFrame frame = guide->frame(index).value();
        const int pixel = sample_pixel(frame.source);
        const float color = static_cast<float>(pixel) / 255.f;
        std::cout << '[' << pixel << ',' << static_cast<int>(frame.generation_mask()) << ','
                  << frame.inactive(color) << ',' << frame.reactive(color) << ']';
    }
    std::cout << "],\"latentMask\":[";
    for (int index = 0; index < guide->conditioning_latent_frames(); ++index) {
        if (index > 0) {
            std::cout << ',';
        }
        std::cout << guide->latent_mask(index).value();
    }
    std::cout << "]}\n";
}
