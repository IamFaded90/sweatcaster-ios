// SPDX-License-Identifier: Apache-2.0
#include "fastwan_engine.h"
#include "stable-diffusion.h"
#include "adapter.hpp"
#include "json.hpp"
#include <array>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <mutex>
#include <memory>
#include <new>
#include <regex>
#include <string>
#include <vector>
#if defined(__APPLE__)
#include <TargetConditionals.h>
#endif

struct fw_job { std::atomic<bool> cancelled{false}; };
namespace {
std::mutex run_mutex, context_mutex;
sd_ctx_t *current_context = nullptr;
fw_job *current_job = nullptr;
thread_local std::string last_error;
int fail(const char *message) { last_error = message; return 1; }
void progress_callback(int step, int total, float, void *pointer) {
    auto pair = static_cast<std::pair<fw_progress, void *> *>(pointer);
    // The SDK also reports tensor loading and VAE batches through this hook.
    // Only the three denoising steps belong in the app's generation counter.
    if (pair->first && total == 3 && step >= 0 && step <= total) pair->first(step, total, pair->second);
}
std::string rename_weight(std::string name) {
    const std::pair<const char *, const char *> mappings[] = {
        {"condition_embedder.text_embedder.linear_1.", "text_embedding.0."},
        {"condition_embedder.text_embedder.linear_2.", "text_embedding.2."},
        {"condition_embedder.time_embedder.linear_1.", "time_embedding.0."},
        {"condition_embedder.time_embedder.linear_2.", "time_embedding.2."},
        {"condition_embedder.time_proj.", "time_projection.1."},
        {".attn1.", ".self_attn."}, {".attn2.", ".cross_attn."},
        {".to_q.", ".q."}, {".to_k.", ".k."}, {".to_v.", ".v."}, {".to_out.0.", ".o."},
        {".to_gate_compress.", ".self_attn.gate."},
        {".ffn.net.0.proj.", ".ffn.0."}, {".ffn.net.2.", ".ffn.2."},
        {".norm2.", ".norm3."}, {".scale_shift_table", ".modulation"}
    };
    if (name == "scale_shift_table") name = "head.modulation";
    else if (name.rfind("proj_out.", 0) == 0) name.replace(0, 9, "head.head.");
    for (auto mapping : mappings) {
        auto pos = name.find(mapping.first);
        if (pos != std::string::npos) name.replace(pos, std::strlen(mapping.first), mapping.second);
    }
    return "model.diffusion_model." + name;
}
}

extern "C" const char *fw_video_error() { return last_error.c_str(); }
extern "C" int fw_video_port_version() { return 1; }
#ifdef FADEDAI_VACE_PROBE
extern "C" int fw_vace_probe_version() { return 2; }
#else
extern "C" int fw_vace_probe_version() { return 0; }
#endif
extern "C" fw_job *fw_job_create() { return new (std::nothrow) fw_job(); }
extern "C" void fw_job_free(fw_job *job) { delete job; }
extern "C" void fw_job_cancel(fw_job *job) {
    if (!job) return;
    job->cancelled.store(true);
    std::lock_guard<std::mutex> lock(context_mutex);
    if (current_job == job) {
        fastwan_native_cancelled.store(true);
        if (current_context) sd_cancel_generation(current_context, SD_CANCEL_ALL);
    }
}
extern "C" void fw_video_free(fw_video *video) {
    if (video) { std::free(video->pixels); delete video; }
}

extern "C" int fw_video_prepare(fw_job *job, const char *original, const char *destination) {
    std::unique_lock<std::mutex> exclusive(run_mutex, std::try_to_lock);
    if (!exclusive || !job || !original || !destination) return fail("Video engine busy or invalid model path");
    last_error.clear();
    const std::filesystem::path target(destination), staging = target.string() + ".renamed.safetensors", partial = target.string() + ".partial.gguf";
    auto cleanup = [&] { std::error_code ec; std::filesystem::remove(staging, ec); std::filesystem::remove(partial, ec); };
    try {
        std::ifstream source(original, std::ios::binary);
        uint64_t length = 0;
        source.read(reinterpret_cast<char *>(&length), 8);
        if (!source || length < 2 || length > 4 * 1024 * 1024) return fail("Invalid FastWan safetensors header");
        std::string header(length, '\0'); source.read(header.data(), length);
        if (!source) return fail("Incomplete FastWan header");
        auto input = nlohmann::json::parse(header), renamed = nlohmann::json::object();
        int gates = 0, tensors = 0;
        for (auto it = input.begin(); it != input.end(); ++it) {
            if (it.key() == "__metadata__") continue;
            const auto mapped = rename_weight(it.key());
            if (renamed.contains(mapped)) return fail("Duplicate FastWan tensor mapping");
            if (mapped.find(".self_attn.gate.") != std::string::npos) {
                ++gates;
                const auto shape = it.value().at("shape").get<std::vector<int>>();
                if (shape != std::vector<int>{1536} && shape != std::vector<int>{1536, 1536}) return fail("Wrong FastWan compression-gate shape");
            }
            renamed[mapped] = it.value(); ++tensors;
        }
        if (gates != 60 || tensors != 885) return fail("Expected the complete official FastWan 1.3B checkpoint");
        header = renamed.dump(); while (header.size() % 8) header += ' ';
        length = header.size();
        std::ofstream output(staging, std::ios::binary | std::ios::trunc);
        output.write(reinterpret_cast<const char *>(&length), 8); output.write(header.data(), header.size());
        std::vector<char> buffer(1024 * 1024);
        while (source) {
            if (job->cancelled.load()) { output.close(); cleanup(); return 3; }
            source.read(buffer.data(), buffer.size()); output.write(buffer.data(), source.gcount());
            if (!output) { output.close(); cleanup(); return fail("Not enough storage to prepare video model"); }
        }
        output.close(); source.close();
        const bool ok = convert_with_components(staging.string().c_str(), "", "", "", "", "",
            partial.string().c_str(), SD_TYPE_Q8_0, "", false, 2, nullptr, 0);
        if (!ok || job->cancelled.load()) { cleanup(); return fail("FastWan quantization failed or was stopped"); }
        std::filesystem::rename(partial, target); cleanup(); return 0;
    } catch (const std::exception &) { cleanup(); return fail("FastWan model preparation failed"); }
}

extern "C" int fw_video_generate(fw_job *job, const char *dit, const char *t5, const char *vae, const char *prompt,
                                  int width, int height, int frames, int64_t seed,
                                  fw_progress progress, void *userdata, fw_video **out) {
    if (out) *out = nullptr;
    std::unique_lock<std::mutex> exclusive(run_mutex, std::try_to_lock);
    if (!exclusive || !job || !out || !dit || !t5 || !vae || !prompt || !*prompt ||
        width < 256 || height < 256 || width > 848 || height > 848 || width % 16 || height % 16 ||
        frames < 5 || frames > 49 || frames % 4 != 1) return fail("Invalid video request or engine busy");
    try {
    if (job->cancelled.load()) return 3;
    last_error.clear(); fastwan_native_error.store(0); fastwan_native_cancelled.store(false);
    fastwan_native_detected.store(false);
#if defined(__APPLE__) && TARGET_OS_IPHONE
    setenv("GGML_METAL_N_CB", "32", 0);
#endif
    sd_ctx_params_t settings; sd_ctx_params_init(&settings);
    settings.diffusion_model_path = dit; settings.t5xxl_path = t5; settings.vae_path = vae;
    settings.backend = "te=cpu,vae=cpu,controlnet=cpu";
    settings.params_backend = "all=cpu,te=disk";
    settings.enable_mmap = true; settings.diffusion_flash_attn = true; settings.diffusion_conv_direct = true;
    sd_ctx_t *context = new_sd_ctx(&settings);
    if (!context) return fail("Native FastWan model could not be loaded");
    { std::lock_guard<std::mutex> lock(context_mutex); current_context = context; current_job = job;
      if (job->cancelled.load()) { fastwan_native_cancelled.store(true); sd_cancel_generation(context, SD_CANCEL_ALL); } }
    auto release = [&] {
        { std::lock_guard<std::mutex> lock(context_mutex); current_context = nullptr; current_job = nullptr; }
        fastwan_native_output_frames.store(0);
        sd_set_progress_callback(nullptr, nullptr); free_sd_ctx(context);
    };
    auto release_context = [&](sd_ctx_t *) { release(); };
    std::unique_ptr<sd_ctx_t, decltype(release_context)> ownership(context, release_context);
    if (!fastwan_native_detected.load() || fastwan_native_cancelled.load()) {
        return fail("Checkpoint is not the supported FastWan VSA 1.3B model, or was stopped");
    }
    sd_vid_gen_params_t request; sd_vid_gen_params_init(&request);
    // DMD was trained at 81 frames. Keep that temporal context, but let the
    // causal decoder process only the requested prefix to bound RAM and work.
    fastwan_native_output_frames.store(frames);
    float sigmas[] = {1.f, .757f, .522f, 0.f};
    request.prompt = prompt; request.negative_prompt = "";
    request.width = width; request.height = height; request.video_frames = 81;
    request.seed = seed; request.fps = 16;
    request.sample_params.sample_steps = 3;
    request.sample_params.sample_method = EULER_SAMPLE_METHOD; // dispatched by explicit FastWan flag below
    request.sample_params.custom_sigmas = sigmas; request.sample_params.custom_sigmas_count = 4;
    request.sample_params.flow_shift = 1.f;
    request.sample_params.guidance.txt_cfg = 1.f;
    request.sample_params.extra_sample_args = "fastwan_dmd=1";
    request.vae_tiling_params.enabled = true;
    request.vae_tiling_params.temporal_tiling = true;
    request.vae_tiling_params.tile_size_w = 256;
    request.vae_tiling_params.tile_size_h = 256;
    request.vae_tiling_params.target_overlap = .25f;
    std::pair<fw_progress, void *> handler(progress, userdata);
    sd_set_progress_callback(progress_callback, &handler);
    sd_image_t *images = nullptr; int count = 0;
    const bool success = generate_video(context, &request, &images, &count, nullptr, nullptr);
    const bool cancelled = fastwan_native_cancelled.load();
    const int kernel_error = fastwan_native_error.load();
    // Drop model ownership before copying/exporting frames.
    ownership.reset();
    auto free_images = [&] { if (images) { for (int i = 0; i < count; ++i) std::free(images[i].data); std::free(images); } };
    if (!success || cancelled || kernel_error || count != frames || !images) {
        free_images(); return fail("FastWan inference failed or was stopped");
    }
    auto clip = new (std::nothrow) fw_video{nullptr, width, height, count, 3};
    if (!clip) { free_images(); return fail("Insufficient memory for video metadata"); }
    const size_t frame_bytes = size_t(width) * height * 3;
    clip->pixels = static_cast<uint8_t *>(std::malloc(frame_bytes * count));
    if (!clip->pixels) { delete clip; free_images(); return fail("Insufficient memory for video frames"); }
    for (int i = 0; i < count; ++i) {
        if (images[i].width != unsigned(width) || images[i].height != unsigned(height) || images[i].channel != 3 || !images[i].data) {
            fw_video_free(clip); free_images(); return fail("Invalid FastWan decoded frame");
        }
        std::memcpy(clip->pixels + size_t(i) * frame_bytes, images[i].data, frame_bytes);
    }
    free_images(); *out = clip; return 0;
    } catch (const std::exception &) { return fail("Native video failed to allocate or process its resources"); }
      catch (...) { return fail("Native video failed"); }
}

#ifdef FADEDAI_VACE_PROBE
extern "C" int fw_vace_probe(fw_job *job, const char *dit, const char *t5, const char *vae, const char *prompt,
    const uint8_t *start_rgb, size_t start_bytes, const uint8_t *end_rgb, size_t end_bytes,
    int frames, int64_t seed, fw_video **out) {
    if (out) *out = nullptr;
    constexpr int side = 128, channels = 3;
    constexpr size_t frame_bytes = side * side * channels;
    std::unique_lock<std::mutex> exclusive(run_mutex, std::try_to_lock);
    if (!exclusive || !job || !out || !dit || !t5 || !vae || !prompt || !*prompt || !start_rgb ||
        (frames != 5 && frames != 33) || start_bytes != frame_bytes ||
        (end_rgb ? end_bytes != frame_bytes : end_bytes != 0)) {
        return fail("Invalid reference video request or engine busy");
    }

    try {
        if (job->cancelled.load()) return 3;
        last_error.clear();
        fastwan_native_detected.store(false);
        fastwan_native_cancelled.store(false);
        fastwan_native_output_frames.store(0);

        sd_ctx_params_t settings;
        sd_ctx_params_init(&settings);
        settings.diffusion_model_path = dit;
        settings.t5xxl_path = t5;
        settings.vae_path = vae;
        settings.n_threads = 4;
        settings.backend = "cpu";
        // Load one stage's weights at a time without retaining mapped copies.
        settings.params_backend = "all=disk";
        settings.enable_mmap = false;
        settings.disable_prefetch = true;
        auto release = [](sd_ctx_t *context) {
            {
                std::lock_guard<std::mutex> lock(context_mutex);
                current_context = nullptr;
                current_job = nullptr;
            }
            free_sd_ctx(context);
        };
        std::unique_ptr<sd_ctx_t, decltype(release)> context(new_sd_ctx(&settings), release);
        if (!context) return fail("VACE model could not be loaded");
        {
            std::lock_guard<std::mutex> lock(context_mutex);
            if (job->cancelled.load()) return 3;
            current_context = context.get();
            current_job = job;
        }

        // sd.cpp takes mutable image pointers. Copy the small, borrowed rasters.
        std::array<uint8_t, frame_bytes> start, end;
        std::memcpy(start.data(), start_rgb, frame_bytes);
        if (end_rgb) std::memcpy(end.data(), end_rgb, frame_bytes);
        sd_vid_gen_params_t request;
        sd_vid_gen_params_init(&request);
        request.faded_vace_frame_anchors = true;
        request.init_image = {side, side, channels, start.data()};
        if (end_rgb) request.end_image = {side, side, channels, end.data()};
        request.prompt = prompt;
        request.width = side;
        request.height = side;
        request.video_frames = frames;
        request.fps = 16;
        request.seed = seed;
        request.sample_params.sample_steps = 2;
        request.sample_params.sample_method = EULER_SAMPLE_METHOD;
        request.sample_params.scheduler = DISCRETE_SCHEDULER;
        request.sample_params.guidance.txt_cfg = 1.f;
        request.sample_params.flow_shift = 3.f;

        struct Frames {
            sd_image_t *images = nullptr;
            int count = 0;
            ~Frames() {
                for (int i = 0; images && i < count; ++i) std::free(images[i].data);
                std::free(images);
            }
        } decoded;
        const bool ok = generate_video(context.get(), &request, &decoded.images, &decoded.count, nullptr, nullptr);
        context.reset();
        if (job->cancelled.load()) return 3;
        if (!ok || !decoded.images || decoded.count != frames) return fail("VACE returned an incomplete video");
        for (int i = 0; i < frames; ++i) {
            const auto &image = decoded.images[i];
            if (!image.data || image.width != side || image.height != side || image.channel != channels) {
                return fail("Invalid VACE decoded frame");
            }
        }
        std::unique_ptr<fw_video, decltype(&fw_video_free)> clip(
            new (std::nothrow) fw_video{nullptr, side, side, frames, channels}, fw_video_free);
        if (!clip) return fail("Insufficient memory for video metadata");
        clip->pixels = static_cast<uint8_t *>(std::malloc(frame_bytes * frames));
        if (!clip->pixels) return fail("Insufficient memory for video frames");
        for (int i = 0; i < frames; ++i) {
            std::memcpy(clip->pixels + size_t(i) * frame_bytes, decoded.images[i].data, frame_bytes);
        }
        *out = clip.release();
        return 0;
    } catch (...) {
        return fail("VACE could not allocate or render video");
    }
}
#else
extern "C" int fw_vace_probe(fw_job *, const char *, const char *, const char *, const char *,
    const uint8_t *, size_t, const uint8_t *, size_t, int, int64_t, fw_video **out) {
    if (out) *out = nullptr;
    return fail("The VACE probe is not part of this native build");
}
#endif
