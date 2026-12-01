"""Apply the native FastWan model/sampler port to the pinned sd.cpp source.

Run only against a fresh 9caad4d6c59f46615c21962fc349d67877c9213d checkout.
Exact anchors fail closed on upstream changes. No app build or network access.
"""
from pathlib import Path
import argparse
import shutil

ROOT = Path(__file__).resolve().parents[1]


def replace(text, old, new):
    if text.count(old) != 1:
        raise ValueError(f"Native patch anchor changed or already patched: {old[:90]!r}")
    return text.replace(old, new, 1)


def patch(root: Path):
    wan = root / "src/model/diffusion/wan.hpp"
    text = wan.read_text(encoding="utf-8")
    text = replace(text, '#include "model_loader.h"', '#include "model_loader.h"\n#include "fastwan/adapter.hpp"')
    text = replace(text, '    struct WanConfig {', '    struct WanConfig {\n        bool fastwan_vsa = false;')
    text = replace(text, '                size_t pos = name.find("vace_blocks.");',
        '                if (name.find(".self_attn.gate.") != std::string::npos) config.fastwan_vsa = true;\n                size_t pos = name.find("vace_blocks.");')
    text = replace(text, '        int64_t head_dim;\n', '        int64_t head_dim;\n        bool fastwan_vsa = false;\n        FastWanGeometry fastwan_geometry{};\n')
    text = replace(text, '                         float eps    = 1e-6)\n            : num_heads(num_heads) {',
        '                         float eps    = 1e-6, bool vsa = false)\n            : num_heads(num_heads), fastwan_vsa(vsa) {')
    text = replace(text, '            head_dim    = dim / num_heads;',
        '            if (vsa) blocks["gate"] = std::shared_ptr<GGMLBlock>(new Linear(dim, dim));\n            head_dim    = dim / num_heads;')
    text = replace(text, '            x = Rope::attention(ctx, q, k, v, pe, mask);  // [N, n_token, dim]', '''            if (fastwan_vsa) {
                GGML_ASSERT(N == 1 && mask == nullptr);
                auto gate = std::dynamic_pointer_cast<Linear>(blocks["gate"])->forward(ctx, x);
                q = Rope::apply_rope(ctx, q, pe);
                k = Rope::apply_rope(ctx, k, pe);
                q = ggml_cont(ctx->ggml_ctx, ggml_permute(ctx->ggml_ctx, ggml_reshape_4d(ctx->ggml_ctx, q, head_dim, n_token, num_heads, N), 0, 2, 1, 3));
                k = ggml_cont(ctx->ggml_ctx, ggml_permute(ctx->ggml_ctx, ggml_reshape_4d(ctx->ggml_ctx, k, head_dim, n_token, num_heads, N), 0, 2, 1, 3));
                v = ggml_cont(ctx->ggml_ctx, v);
                gate = ggml_reshape_4d(ctx->ggml_ctx, gate, head_dim, num_heads, n_token, N);
                ggml_tensor *args[] = {q, k, v, gate};
                x = ggml_custom_4d(ctx->ggml_ctx, GGML_TYPE_F32, head_dim, num_heads, n_token, N,
                                   args, 4, fastwan_attention_callback, 1, &fastwan_geometry);
                x = ggml_reshape_3d(ctx->ggml_ctx, x, head_dim * num_heads, n_token, N);
            } else {
                x = Rope::attention(ctx, q, k, v, pe, mask);
            }''')
    text = replace(text, '                          float eps            = 1e-6)\n            : dim(dim) {',
        '                          float eps            = 1e-6, bool vsa = false)\n            : dim(dim) {')
    text = replace(text, 'new WanSelfAttention(dim, num_heads, qk_norm, eps));',
        'new WanSelfAttention(dim, num_heads, qk_norm, eps, vsa));')
    text = replace(text, '                                                                                                         config.eps));',
        '                                                                                                         config.eps, config.fastwan_vsa));')
    text = replace(text, '            x = patch_embedding->forward(ctx, x);',
        '            x = patch_embedding->forward(ctx, x);\n            const FastWanGeometry fastwan_shape{int(x->ne[2]), int(x->ne[1]), int(x->ne[0])};')
    text = replace(text, '                x = block->forward(ctx, x, e0, pe, context, context_img_len);',
        '                std::dynamic_pointer_cast<WanSelfAttention>(block->get_block("self_attn"))->fastwan_geometry = fastwan_shape;\n                x = block->forward(ctx, x, e0, pe, context, context_img_len);')
    # The block accessor is deliberately local to WanAttentionBlock; do not
    # widen upstream GGMLBlock's visibility for the rest of the model families.
    text = replace(text, '        WanAttentionBlock(bool t2v_cross_attn,',
        '        std::shared_ptr<GGMLBlock> get_block(const std::string &name) { return blocks.at(name); }\n        WanAttentionBlock(bool t2v_cross_attn,')
    text = replace(text, '            wan = Wan(config);',
        '            if (config.fastwan_vsa && config.num_layers == 30 && config.dim == 1536 && config.in_dim == 16) fastwan_native_detected.store(true);\n            wan = Wan(config);')
    wan.write_text(text, encoding="utf-8", newline="\n")

    denoiser = root / "src/runtime/denoiser.hpp"
    text = denoiser.read_text(encoding="utf-8")
    text = replace(text, '    SamplerExtraArgs extra_args = parse_key_value_args(extra_sample_args, "extra sample arg");', '''    if (extra_sample_args && std::string(extra_sample_args) == "fastwan_dmd=1") {
        if (!is_flow_denoiser || sigmas.size() != 4 || std::abs(sigmas[0] - 1.f) > 1e-5f ||
            std::abs(sigmas[1] - .757f) > 1e-5f || std::abs(sigmas[2] - .522f) > 1e-5f || sigmas[3] != 0.f) return {};
        for (int i = 0; i < 3; ++i) {
            auto prediction = model(x, sigmas[i], i + 1);
            if (prediction.pred.empty() || fastwan_native_error.load() != 0) return {};
            // The guider uses sigma=t/1000 to feed the exact model timestep.
            // Rebase x0 onto the nearest shift=8 training sigma, as the
            // official pred_noise_to_pred_video/add_noise helpers do.
            const float ratio = float(fw_dmd_training_sigma(i) / sigmas[i]);
            auto clean = x + (prediction.pred - x) * ratio;
            if (i == 2) return clean;
            auto noise = sd::Tensor<float>::randn(x.shape(), rng);
            const float next = float(fw_dmd_training_sigma(i + 1));
            x = clean * (1.f - next) + noise * next;
        }
        return {};
    }
    SamplerExtraArgs extra_args = parse_key_value_args(extra_sample_args, "extra sample arg");''')
    text = '#include "fastwan/adapter.hpp"\n' + text
    denoiser.write_text(text, encoding="utf-8", newline="\n")
    video = root / "src/pipeline/video.cpp"
    text = video.read_text(encoding="utf-8")
    text = replace(text, "        sd::Tensor<float> video_latent = final_latent;", """        sd::Tensor<float> video_latent = final_latent;
        const int fastwan_frames = fastwan_native_output_frames.load();
        if (fastwan_native_detected.load() && request.frames == 81 && fastwan_frames > 0) {
            const int latent_frames = 1 + (fastwan_frames - 1) / 4;
            if (latent_frames > video_latent.shape()[2]) return nullptr;
            // Wan VAE is causal. A prefix decodes identically without retaining
            // decoded frames that are not part of the requested clip.
            video_latent = sd::ops::slice(video_latent, 2, 0, latent_frames);
        }""")
    video.write_text('#include "fastwan/adapter.hpp"\n' + text, encoding="utf-8", newline="\n")
    target = root / "src/fastwan"
    target.mkdir(exist_ok=True)
    for name in ["adapter.hpp", "engine.cpp", "fastwan_engine.h"]:
        shutil.copyfile(ROOT / "Dependencies/FastWanNative" / name, target / name)
    kernels = ROOT / "Dependencies/FastWanKernels/Sources/CFastWan"
    shutil.copyfile(kernels / "fastwan.cpp", target / "fastwan.cpp")
    shutil.copyfile(kernels / "include/fastwan.h", target / "fastwan.h")
    cmake = root / "CMakeLists.txt"
    text = cmake.read_text(encoding="utf-8")
    text = replace(text, 'if(SD_BUILD_SHARED_LIBS)\n',
        'list(APPEND SD_LIB_SOURCES "src/fastwan/engine.cpp" "src/fastwan/fastwan.cpp")\nif(SD_BUILD_SHARED_LIBS)\n')
    cmake.write_text(text, encoding="utf-8", newline="\n")
    with cmake.open("a", encoding="utf-8") as file:
        file.write('\nif(APPLE)\n  target_link_libraries(stable-diffusion PRIVATE "-framework Accelerate")\nendif()\n')


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    args = parser.parse_args()
    patch(args.source.resolve())
    print("Patched FastWan VSA architecture, learned gates and re-noising DMD sampler")
