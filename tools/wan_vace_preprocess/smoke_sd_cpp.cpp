// Compile against the disposable SDK patched by apply_sd_cpp_experiment.py.
#include "stable-diffusion.h"

#include <algorithm>
#include <array>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <memory>
#include <mutex>
#include <optional>
#include <string_view>
#include <thread>
#include <vector>

#if defined(_WIN32)
#define NOMINMAX
#include <windows.h>
#include <psapi.h>
#elif defined(__APPLE__)
#include <mach/mach.h>
#endif

namespace {

constexpr int canvas = 128;
constexpr int colors = 3;
using Photo = std::array<std::uint8_t, canvas * canvas * colors>;
using FrameDigests = std::vector<std::uint64_t>;

enum class Phase { load, condition, sample, decode, finish };

struct Footprint {
    std::uint64_t resident = 0;
    std::uint64_t private_bytes = 0;
    std::uint64_t physical = 0;
};

Footprint read_footprint() {
#if defined(_WIN32)
    PROCESS_MEMORY_COUNTERS_EX counters{};
    counters.cb = sizeof(counters);
    if (K32GetProcessMemoryInfo(GetCurrentProcess(), reinterpret_cast<PROCESS_MEMORY_COUNTERS*>(&counters),
                              sizeof(counters))) {
        return {counters.WorkingSetSize, counters.PrivateUsage, 0};
    }
#elif defined(__APPLE__)
    task_vm_info_data_t info{};
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, reinterpret_cast<task_info_t>(&info), &count) == KERN_SUCCESS &&
        count >= TASK_VM_INFO_REV1_COUNT) {
        return {info.resident_size, 0, info.phys_footprint};
    }
#endif
    return {};
}

class FootprintProbe {
public:
    FootprintProbe() : worker_([this] {
        std::unique_lock lock(mutex_);
        while (!wake_.wait_for(lock, std::chrono::milliseconds(100), [this] { return done_; })) {
            sample_locked();
        }
    }) {}

    ~FootprintProbe() {
        {
            std::lock_guard lock(mutex_);
            sample_locked();
            done_ = true;
        }
        wake_.notify_one();
        worker_.join();
        constexpr std::array phases{"load", "condition", "sample", "decode", "finish"};
        for (std::size_t i = 0; i < phases.size(); ++i) {
            const auto peak = peaks_[i];
            std::fprintf(stderr, "memory_phase %s resident=%llu private=%llu physical=%llu\n", phases[i],
                         static_cast<unsigned long long>(peak.resident),
                         static_cast<unsigned long long>(peak.private_bytes),
                         static_cast<unsigned long long>(peak.physical));
        }
    }

    void set_phase(Phase next) {
        std::lock_guard lock(mutex_);
        sample_locked();
        phase_ = next;
        sample_locked();
    }

private:
    void sample_locked() {
        const auto now = read_footprint();
        auto& peak = peaks_[static_cast<std::size_t>(phase_)];
        peak.resident = (std::max)(peak.resident, now.resident);
        peak.private_bytes = (std::max)(peak.private_bytes, now.private_bytes);
        peak.physical = (std::max)(peak.physical, now.physical);
    }

    std::mutex mutex_;
    std::condition_variable wake_;
    bool done_ = false;
    Phase phase_ = Phase::load;
    std::array<Footprint, 5> peaks_{};
    std::thread worker_;
};

Photo photo(int center_x, std::array<std::uint8_t, colors> color) {
    Photo pixels;
    pixels.fill(220);
    for (int y = 0; y < canvas; ++y) {
        for (int x = 0; x < canvas; ++x) {
            const int dx = x - center_x, dy = y - canvas / 2;
            if (dx * dx + dy * dy > 18 * 18) {
                continue;
            }
            for (int channel = 0; channel < colors; ++channel) {
                pixels[(y * canvas + x) * colors + channel] = color[channel];
            }
        }
    }
    return pixels;
}

struct GeneratedFrames {
    sd_image_t* images = nullptr;
    int count = 0;

    ~GeneratedFrames() {
        for (int i = 0; images && i < count; ++i) {
            std::free(images[i].data);
        }
        std::free(images);
    }
};

std::optional<FrameDigests> render(sd_ctx_t* context, Photo& start, Photo& end, int frames, bool tile) {
    sd_vid_gen_params_t request;
    sd_vid_gen_params_init(&request);
    request.faded_vace_frame_anchors = true;
    request.prompt = "A painted ball rolls slowly across a plain table, fixed camera.";
    request.width = canvas;
    request.height = canvas;
    request.video_frames = frames;
    request.seed = 7;
    request.init_image = {canvas, canvas, colors, start.data()};
    request.end_image = {canvas, canvas, colors, end.data()};
    request.sample_params.sample_steps = 2;
    request.sample_params.guidance.txt_cfg = 1.f;
    request.sample_params.sample_method = EULER_SAMPLE_METHOD;
    request.sample_params.scheduler = DISCRETE_SCHEDULER;
    request.sample_params.flow_shift = 3.f;
    if (tile) {
        request.vae_tiling_params.enabled = true;
        request.vae_tiling_params.temporal_tiling = true;
        request.vae_tiling_params.tile_size_w = 96;
        request.vae_tiling_params.tile_size_h = 96;
        request.vae_tiling_params.target_overlap = 0.25f;
        request.vae_tiling_params.extra_tiling_args = "temporal_tile_frames=1,temporal_tile_overlap=0";
    }

    GeneratedFrames result;
    if (!generate_video(context, &request, &result.images, &result.count, nullptr, nullptr) ||
        !result.images || result.count != frames) {
        return std::nullopt;
    }
    FrameDigests digests(static_cast<std::size_t>(frames));
    for (int index = 0; index < result.count; ++index) {
        const auto& frame = result.images[index];
        if (!frame.data || frame.width != canvas || frame.height != canvas || frame.channel != colors) {
            return std::nullopt;
        }
        std::uint64_t hash = 14695981039346656037ull;
        for (std::size_t offset = 0; offset < start.size(); ++offset) {
            hash = (hash ^ frame.data[offset]) * 1099511628211ull;
        }
        digests[index] = hash;
    }
    return digests;
}

} // namespace

int main(int argc, char** argv) {
    auto usage = [] {
        std::fprintf(stderr, "Usage: smoke_sd_cpp VACE_TRANSFORMER UMT5_ENCODER WAN_VAE "
                             "[--load-only|--single] [--clip] [--buffered] [--staged] [--tile] [--metal] [--verbose]\n");
        return 2;
    };
    if (argc < 4) return usage();
    bool load_only = false, single = false, buffered = false, staged = false, tile = false, verbose = false,
         metal = false;
    int frames = 5;
    for (int i = 4; i < argc; ++i) {
        const auto option = std::string_view(argv[i]);
        if (option == "--load-only") load_only = true;
        else if (option == "--single") single = true;
        else if (option == "--clip") frames = 33;
        else if (option == "--buffered") buffered = true;
        else if (option == "--staged") staged = true;
        else if (option == "--tile") tile = true;
        else if (option == "--metal") metal = true;
        else if (option == "--verbose") verbose = true;
        else return usage();
    }
    if (load_only && single) return usage();
    FootprintProbe footprint;
    struct LogContext {
        FootprintProbe& footprint;
        bool verbose;
    } log_context{footprint, verbose};
    sd_set_log_callback([](sd_log_level_t level, const char* text, void* context) {
        const auto& log = *static_cast<LogContext*>(context);
        const auto message = std::string_view(text);
        if (message.find("get_learned_condition completed") != std::string_view::npos)
            log.footprint.set_phase(Phase::sample);
        else if (message.find("generating latent video completed") != std::string_view::npos)
            log.footprint.set_phase(Phase::decode);
        if (level >= SD_LOG_INFO || log.verbose) {
            std::fputs(text, stderr);
        }
    }, &log_context);
    sd_ctx_params_t settings;
    sd_ctx_params_init(&settings);
    settings.diffusion_model_path = argv[1];
    settings.t5xxl_path = argv[2];
    settings.vae_path = argv[3];
    settings.n_threads = 4;
    settings.enable_mmap = !buffered;
    settings.backend = metal ? "all=cpu,diffusion=metal" : "cpu";
    settings.params_backend = staged ? "all=disk" : "all=cpu,te=disk";
    settings.disable_prefetch = staged;
    settings.conditioning_cache_size = 1;

    const std::unique_ptr<sd_ctx_t, decltype(&free_sd_ctx)> context(new_sd_ctx(&settings), free_sd_ctx);
    if (!context) {
        std::fprintf(stderr, "Could not load the local Wan VACE model\n");
        return 1;
    }
    if (load_only) {
        std::puts("Native model context loaded successfully.");
        return 0;
    }
    auto start = photo(30, {40, 100, 235});
    auto right = photo(96, {40, 100, 235});
    auto render_with_profile = [&](Photo& end) {
        footprint.set_phase(Phase::condition);
        auto result = render(context.get(), start, end, frames, tile);
        footprint.set_phase(Phase::finish);
        return result;
    };
    const auto first = render_with_profile(right);
    if (!first || first->front() == first->back()) {
        std::fprintf(stderr, "The VACE smoke failed video integrity verification\n");
        return 1;
    }
    if (single) {
        std::printf("%d native %dx%d RGB frames generated (first=%016llx, last=%016llx).\n", frames, canvas,
                    canvas, static_cast<unsigned long long>(first->front()), static_cast<unsigned long long>(first->back()));
        return 0;
    }
    auto different_end = photo(96, {235, 70, 40});
    const auto repeat = render_with_profile(right);
    const auto changed = render_with_profile(different_end);
    if (!repeat || !changed || *first != *repeat || first->back() == changed->back()) {
        std::fprintf(stderr, "The VACE smoke failed clip integrity, repeatability or changed-endpoint verification\n");
        return 1;
    }
    std::printf("%d native frames generated with a repeatable seed; changing the endpoint changed the last frame.\n",
                frames);
}
