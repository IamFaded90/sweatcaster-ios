#include "fastwan_engine.h"
#include "stable-diffusion.h"
#include <filesystem>
#include <fstream>
#include <iostream>
#include <memory>
#include <string>
int main(int argc, char **argv) {
    if (argc != 3 && argc != 6) return 2;
    const int width = argc == 6 ? std::stoi(argv[3]) : 848;
    const int height = argc == 6 ? std::stoi(argv[4]) : 480;
    const int frames = argc == 6 ? std::stoi(argv[5]) : 33;
    sd_set_log_callback([](sd_log_level_t level, const char *text, void *) {
        if (level >= SD_LOG_INFO) std::cerr << text;
    }, nullptr);
    const std::filesystem::path root(argv[1]), output(argv[2]);
    std::filesystem::create_directories(output);
    auto deleter = [](fw_job *job) { fw_job_free(job); };
    std::unique_ptr<fw_job, decltype(deleter)> job(fw_job_create(), deleter);
    auto quantized = root / "fastwan-vsa-Q8_0.gguf";
    if (!std::filesystem::exists(quantized)) {
        std::cout << "Preparing actual FastWan weights" << std::endl;
        if (fw_video_prepare(job.get(), (root / "fastwan-original.safetensors").c_str(), quantized.c_str())) {
            std::cerr << fw_video_error() << std::endl; return 3;
        }
    }
    std::cout << "Generating actual " << frames << "-frame " << width << "x" << height
              << " smoke clip (not an iPhone benchmark)" << std::endl;
    fw_video *clip = nullptr;
    auto code = fw_video_generate(job.get(), quantized.c_str(), (root / "umt5-xxl-encoder-Q4_K_S.gguf").c_str(),
        (root / "wan_2.1_vae.safetensors").c_str(),
        "A small red toy car rolls slowly from left to right on a wooden table, fixed camera, natural daylight.",
        width, height, frames, 42, [](int step, int total, void *) { std::cout << "Step " << step << "/" << total << std::endl; },
        nullptr, &clip);
    if (code || !clip) { std::cerr << fw_video_error() << std::endl; return 4; }
    const size_t bytes = size_t(clip->width) * clip->height * 3;
    for (int i = 0; i < clip->count; ++i) {
        std::ofstream frame(output / ("frame-" + std::to_string(i) + ".ppm"), std::ios::binary);
        frame << "P6\n" << clip->width << " " << clip->height << "\n255\n";
        frame.write(reinterpret_cast<char *>(clip->pixels + size_t(i) * bytes), bytes);
    }
    std::cout << "Decoded " << clip->count << " actual RGB frames" << std::endl;
    fw_video_free(clip);
}
