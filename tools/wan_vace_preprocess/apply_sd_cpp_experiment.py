"""Add opt-in VACE anchors to a disposable copy of the native sd.cpp source."""

import argparse
from pathlib import Path
import shutil


SUPPORT = Path(__file__).resolve().parent


def replace_once(text, old, new):
    if text.count(old) != 1:
        raise ValueError(f"Native VACE experiment expected exactly one matching source anchor: {old[:80]!r}")
    return text.replace(old, new, 1)


def patch(source):
    public_header = source / "include/stable-diffusion.h"
    pipeline = source / "src/pipeline/video.cpp"
    copy_to = source / "src/faded_vace_experiment"
    header = public_header.read_text(encoding="utf-8")
    video = pipeline.read_text(encoding="utf-8")
    if "faded_vace_frame_anchors" in header or copy_to.exists():
        raise ValueError("The experiment is already present. Start with a fresh scratch copy.")

    # Recompile the SDK and its test callers together. This C API field is
    # deliberately absent from the bundled FastWan framework's ABI.
    header = replace_once(header, "    float vace_strength;\n",
                          "    float vace_strength;\n    bool faded_vace_frame_anchors;\n")
    video = replace_once(video, '#include "generation.h"\n',
                         '#include "generation.h"\n#include "faded_vace_experiment/sd_cpp_conditioning.hpp"\n')
    video = replace_once(video, '''        if (sd_version_is_minimax_h3(sd->version)) {
            if (sd_vid_gen_params->ref_images_count < 0''', '''        if (sd_vid_gen_params->faded_vace_frame_anchors &&
            (sd->diffusion_model->get_desc() != "Wan2.1-VACE-1.3B" || start_image.empty() ||
             (sd_vid_gen_params->end_image.data && end_image.empty()) ||
             sd_vid_gen_params->control_frames_size != 0 || sd_vid_gen_params->ref_images_count != 0 ||
             sd_vid_gen_params->ref_videos_count != 0 || sd_vid_gen_params->ref_audios_count != 0 ||
             sd_vid_gen_params->hires.enabled)) {
            LOG_ERROR("FadedAI sparse anchors require Wan2.1 VACE 1.3B and a start image, without other controls");
            return std::nullopt;
        }

        if (sd_version_is_minimax_h3(sd->version)) {
            if (sd_vid_gen_params->ref_images_count < 0''')
    video = replace_once(video, '''        } else if (sd->diffusion_model->get_desc() == "Wan2.1-VACE-1.3B" ||''',
                         '''        } else if (sd_vid_gen_params->faded_vace_frame_anchors) {
            auto conditioning = wan_vace::encode_anchors(start_image, end_image, request->frames,
                [sd](const auto& pixels) { return sd->encode_first_stage(pixels); },
                [sd] { return sd->get_cancel_flag() == SD_CANCEL_ALL; });
            if (!conditioning) {
                LOG_ERROR("Could not prepare FadedAI sparse VACE anchors or preparation was cancelled");
                return std::nullopt;
            }
            request->frames = conditioning->sampling_frames;
            latents.ref_image_num = conditioning->trim_latent_frames;
            latents.vace_context = std::move(conditioning->context);
        } else if (sd->diffusion_model->get_desc() == "Wan2.1-VACE-1.3B" ||''')

    copy_to.mkdir()
    for name in ("anchor_guide.hpp", "sd_cpp_conditioning.hpp"):
        shutil.copyfile(SUPPORT / name, copy_to / name)
    public_header.write_text(header, encoding="utf-8", newline="\n")
    pipeline.write_text(video, encoding="utf-8", newline="\n")


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("scratch_source", type=Path, help="A disposable sd.cpp source copy, never the active iOS workspace")
    patch(cli.parse_args().scratch_source.resolve(strict=True))
