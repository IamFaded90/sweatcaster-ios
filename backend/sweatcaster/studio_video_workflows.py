"""Fixed ComfyUI graphs for Creative Studio and Lumi."""

from dataclasses import dataclass
from math import sqrt


@dataclass(frozen=True)
class VideoMode:
    id: str
    title: str
    photos: int
    models: tuple
    vace: bool = False
    distilled: bool = False
    hybrid: bool = False


LTX = (
    ("CheckpointLoaderSimple", "ckpt_name", "ltx-video-2b-v0.9.5.safetensors"),
    ("CLIPLoader", "clip_name", "t5xxl_fp16.safetensors"),
)
LTX_DISTILLED = (
    ("CheckpointLoaderSimple", "ckpt_name", "ltxv-2b-0.9.8-distilled-fp8.safetensors"),
    ("CLIPLoader", "clip_name", "t5xxl_fp8_e4m3fn_scaled.safetensors"),
)
WAN = (
    ("CLIPLoader", "clip_name", "umt5_xxl_fp8_e4m3fn_scaled.safetensors"),
    ("VAELoader", "vae_name", "wan_2.1_vae.safetensors"),
)
CLIP_VISION = ("CLIPVisionLoader", "clip_name", "clip_vision_h.safetensors")
WAN22 = (
    ("UNETLoader", "unet_name", "wan2.2_ti2v_5B_fp16.safetensors"),
    ("CLIPLoader", "clip_name", "umt5_xxl_fp8_e4m3fn_scaled.safetensors"),
    ("VAELoader", "vae_name", "wan2.2_vae.safetensors"),
)
MODES = (
    VideoMode("ltx-text", "Hurtig video · LTX 0.9.8 · 4 sek.", 0, LTX_DISTILLED, distilled=True),
    VideoMode("ltx-image", "Fra billede · LTX 0.9.8 · 4 sek.", 1, LTX_DISTILLED, distilled=True),
    VideoMode("wan22-text", "Større video fra tekst · Wan 2.2 5B", 0, WAN22, hybrid=True),
    VideoMode("wan22-image", "Større video fra billede · Wan 2.2 5B", 1, WAN22, hybrid=True),
    VideoMode("wan-text", "Høj kvalitet · Wan", 0,
              WAN + (("UNETLoader", "unet_name", "wan2.1_t2v_14B_fp8_e4m3fn.safetensors"),)),
    VideoMode("wan-image", "Høj kvalitet fra billede · Wan", 1,
              WAN + (("UNETLoader", "unet_name", "wan2.1_i2v_480p_14B_fp8_e4m3fn.safetensors"), CLIP_VISION)),
    VideoMode("wan-frames", "Fra start til slutbillede · Wan", 2,
              WAN + (("UNETLoader", "unet_name", "wan2.1_flf2v_720p_14B_fp8_e4m3fn.safetensors"), CLIP_VISION)),
    VideoMode("animatediff", "Giv et billede liv · AnimateDiff", 1,
              (("CheckpointLoaderSimple", "ckpt_name", "v1-5-pruned-emaonly.safetensors"),
               ("ADE_AnimateDiffLoaderGen1", "model_name", "mm_sd_v15_v2.ckpt"))),
)
WAN_VACE = WAN + (("UNETLoader", "unet_name", "wan2.1_vace_1.3B_fp16.safetensors"),)
WAN_FALLBACKS = {
    "wan-text": VideoMode("wan-text", "Fra tekst · Wan 1,3B", 0, WAN_VACE, vace=True),
    "wan-image": VideoMode("wan-image", "Fra billede · Wan 1,3B", 1, WAN_VACE, vace=True),
    "wan-frames": VideoMode("wan-frames", "Fra start til slutbillede · Wan 1,3B", 2, WAN_VACE, vace=True),
}
MODE_FALLBACKS = WAN_FALLBACKS | {
    "ltx-text": VideoMode("ltx-text", "Ældre hurtig prøve · LTX 0.9.5", 0, LTX),
    "ltx-image": VideoMode("ltx-image", "Ældre prøve fra billede · LTX 0.9.5", 1, LTX),
}

LUMI_VIDEO_FPS = 16
LUMI_VIDEO_FRAMES = 129


def reference_dimensions(width, height):
    scale = 512 / max(width, height)
    return tuple(max(64, round(side * scale / 16) * 16) for side in (width, height))


def quality_dimensions(width, height):
    # The 5B model produced colored artifacts at 512x320. Keep roughly the
    # tested 832x480 pixel budget, adapting orientation without a square stretch.
    scale = min(sqrt(832 * 480 / (width * height)), 832 / max(width, height))
    return tuple(max(480, min(832, round(side * scale / 32) * 32)) for side in (width, height))


def studio_dimensions(mode, width, height):
    if mode.hybrid:
        return quality_dimensions(width, height)
    # Keep portrait and landscape previews within the same inference budget. LTX
    # floors its latent dimensions to 32-pixel blocks, so align the canvas first.
    multiple = 32 if mode.id.startswith("ltx-") else 16
    scale = min(512 / max(width, height), sqrt(512 * 320 / (width * height)))
    return tuple(max(64, round(side * scale / multiple) * multiple) for side in (width, height))


def _node(graph, key, kind, **inputs):
    graph[key] = {"class_type": kind, "inputs": inputs}
    return [key, 0]


def _wan_vace_control(graph, stills, size):
    if not stills:
        return {}
    dimensions = {axis: size[axis] for axis in ("width", "height")}
    anchors = [
        _node(graph, f"anchor-{index}", "ImageScale", image=image,
              upscale_method="bicubic", crop="center", **dimensions)
        for index, image in enumerate(stills)
    ]
    # VACE's controls use a batch of images and a mask: black holds an anchor,
    # white lets the model generate the frames between anchors.
    held = _node(graph, "held", "EmptyImage", batch_size=1, color=0, **dimensions)
    free = _node(graph, "free", "EmptyImage", batch_size=size["length"] - len(anchors),
                 color=0xFFFFFF, **dimensions)
    unknown = _node(graph, "unknown", "EmptyImage", batch_size=size["length"] - len(anchors),
                    color=0x808080, **dimensions)
    images = _node(graph, "control-frames", "ImageBatch", image1=anchors[0], image2=unknown)
    mask_images = _node(graph, "control-coverage", "ImageBatch", image1=held, image2=free)
    if len(anchors) == 2:
        images = _node(graph, "control-end", "ImageBatch", image1=images, image2=anchors[1])
        mask_images = _node(graph, "control-end-mask", "ImageBatch", image1=mask_images, image2=held)
    masks = _node(graph, "control-mask", "ImageToMask", image=mask_images, channel="red")
    return {"control_video": images, "control_masks": masks, "reference_image": anchors[0]}


def sampler_profile(mode):
    # Return the values the actual studio recipe uses, including checkpoint fallbacks.
    if mode.distilled:
        return {"steps": 8, "cfg": 1.0, "adjustable": False}
    transition = mode.id == "wan-frames" and not mode.vace
    if mode.id.startswith("ltx-"):
        steps, cfg = 20, 3.0
    elif mode.id.startswith(("wan-", "wan22-")):
        steps = 20 if mode.hybrid or transition else 30 if mode.vace else 24
        cfg = 5.0 if mode.hybrid else 3.0 if transition else 6.0
    else:
        steps, cfg = 20, 6.0
    return {"steps": steps, "cfg": cfg, "adjustable": True}


def workflow(mode, prompt, photos, job_id, seed, *, frame_count=None, dimensions=None, studio=False,
             sampling_steps=None, sampling_cfg=None):
    graph = {}
    ltx = mode.id.startswith("ltx-")
    wan = mode.id.startswith(("wan-", "wan22-"))
    for node, field, filename in mode.models:
        extras = {
            "UNETLoader": {"weight_dtype": "default"},
            "CLIPLoader": {"type": "ltxv" if ltx else "wan", "device": "default"},
            "ADE_AnimateDiffLoaderGen1": {"model": ["CheckpointLoaderSimple", 0], "beta_schedule": "autoselect"},
        }.get(node, {})
        _node(graph, node, node, **{field: filename, **extras})
    clip = ["CLIPLoader", 0] if ltx or wan else ["CheckpointLoaderSimple", 1]
    vae = ["VAELoader", 0] if wan else ["CheckpointLoaderSimple", 2]
    positive = _node(graph, "positive", "CLIPTextEncode", text=prompt, clip=clip)
    negative_text = ("low quality, blurry, noisy, glitch, colorful stripes, oversaturated, duplicate objects, jitter, watermark"
                     if mode.hybrid else "blurry, jitter, watermark")
    if studio:
        negative_text = ("temporal flicker, jitter, colored scan lines, corrupted frames, digital noise, "
                         "compression artifacts, watermark")
    negative = _node(graph, "negative", "CLIPTextEncode", clip=clip, text=negative_text)
    stills = [_node(graph, f"photo-{index}", "LoadImage", image=filename)
              for index, filename in enumerate(photos)]
    width, height = dimensions or ((832, 480) if mode.hybrid else (512, 288) if mode.vace else (512, 320))
    size = dict(width=width, height=height, length=25, batch_size=1)
    if studio and (ltx or wan) and not mode.vace:
        # Feed the exact same framing to the VAE and the vision encoder. The
        # latter used to see a square crop of the unaligned source image.
        stills = [_node(graph, f"fit-{index}", "ImageScale", image=image, width=width, height=height,
                        upscale_method="bicubic", crop="center") for index, image in enumerate(stills)]
    fps = 12.0
    if ltx:
        fps = 24.0
        # LTX temporal compression expects 8n+1 frames. Never discard an explicit duration.
        length = frame_count if frame_count is not None else (97 if mode.distilled else 49)
        if length < 9 or length > 193 or (length - 1) % 8:
            raise ValueError("LTX frame count must be 8n+1, between 9 and 193")
        size = dict(width=width, height=height, length=length, batch_size=1)
        if stills:
            _node(graph, "reference", "LTXVImgToVideo", positive=positive, negative=negative,
                  vae=vae, image=stills[0], strength=1.0, **size)
            positive, negative, latent = (["reference", index] for index in range(3))
        else:
            latent = _node(graph, "latent", "EmptyLTXVLatentVideo", **size)
        condition = _node(graph, "frames", "LTXVConditioning", positive=positive, negative=negative, frame_rate=fps)
        sampler = _node(graph, "sampler", "KSamplerSelect", sampler_name="euler" if mode.distilled else "res_multistep")
        if mode.distilled:
            # The manufacturer's distilled 8-step schedule; CFG>1 harms this checkpoint.
            sigmas = _node(graph, "sigmas", "ManualSigmas",
                           sigmas="1.0,0.9937,0.9875,0.9812,0.9750,0.9094,0.7250,0.4219,0.0")
        else:
            sigmas = _node(graph, "sigmas", "LTXVScheduler", steps=20, max_shift=2.05,
                           base_shift=0.95, stretch=True, terminal=0.1, latent=latent)
        sample = _node(graph, "sample", "SamplerCustom", model=["CheckpointLoaderSimple", 0],
                       positive=condition, negative=["frames", 1], latent_image=latent,
                       sampler=sampler, sigmas=sigmas, noise_seed=seed, add_noise=True, cfg=1.0 if mode.distilled else 3.0)
    elif wan:
        model = _node(graph, "shift", "ModelSamplingSD3", model=["UNETLoader", 0], shift=8.0)
        if mode.hybrid:
            if not all(480 <= side <= 832 and side % 32 == 0 for side in (width, height)):
                raise ValueError("Wan 2.2 requires the validated 480-832 pixel canvas")
            length = frame_count if frame_count is not None else 97
            if not 5 <= length <= 193 or (length - 1) % 4:
                raise ValueError("Wan 2.2 frame count must be 4n+1, between 5 and 193")
            fps = 24.0
            latent = _node(graph, "reference" if stills else "latent", "Wan22ImageToVideoLatent",
                           vae=vae, width=width, height=height, length=length, batch_size=1,
                           **({"start_image": stills[0]} if stills else {}))
        elif mode.vace:
            size = dict(width=width, height=height, length=frame_count or 81, batch_size=1)
            fps = 16.0
            _node(graph, "reference", "WanVaceToVideo", positive=positive, negative=negative,
                  vae=vae, strength=1.0, **size, **_wan_vace_control(graph, stills, size))
            positive, negative, latent = (["reference", index] for index in range(3))
        elif stills:
            vision = [_node(graph, f"clip-vision-{index}", "CLIPVisionEncode",
                            clip_vision=["CLIPVisionLoader", 0], image=image, crop="center")
                      for index, image in enumerate(stills)]
            if len(stills) == 2:
                _node(graph, "reference", "WanFirstLastFrameToVideo", positive=positive, negative=negative,
                      vae=vae, start_image=stills[0], end_image=stills[1],
                      clip_vision_start_image=vision[0], clip_vision_end_image=vision[1], **size)
            else:
                _node(graph, "reference", "WanImageToVideo", positive=positive, negative=negative,
                      vae=vae, start_image=stills[0], clip_vision_output=vision[0], **size)
            positive, negative, latent = (["reference", index] for index in range(3))
        else:
            latent = _node(graph, "latent", "EmptyHunyuanLatentVideo", **size)
        transition = studio and mode.id == "wan-frames" and not mode.vace
        sample = _node(graph, "sample", "KSampler", model=model, positive=positive, negative=negative,
                       latent_image=latent, seed=seed,
                       steps=20 if mode.hybrid or transition else 30 if mode.vace else 24,
                       cfg=5.0 if mode.hybrid else 3.0 if transition else 6.0,
                       sampler_name="uni_pc",
                       scheduler="simple", denoise=1.0)
    else:
        fps = 8.0
        scaled = _node(graph, "resize", "ImageScale", image=stills[0], width=width, height=height,
                       upscale_method="bicubic", crop="center")
        encoded = _node(graph, "encode", "VAEEncode", pixels=scaled, vae=vae)
        latent = _node(graph, "latent", "RepeatLatentBatch", samples=encoded, amount=16)
        sample = _node(graph, "sample", "KSampler", model=["ADE_AnimateDiffLoaderGen1", 0],
                       positive=positive, negative=negative, latent_image=latent, seed=seed,
                       steps=20, cfg=6.0, sampler_name="euler", scheduler="normal", denoise=0.58)
    if sampling_steps is not None or sampling_cfg is not None:
        if not studio or not sampler_profile(mode)["adjustable"]:
            raise ValueError("Sampler controls are fixed for this recipe")
        if sampling_steps is not None:
            graph["sigmas" if ltx else "sample"]["inputs"]["steps"] = sampling_steps
        if sampling_cfg is not None:
            graph["sample"]["inputs"]["cfg"] = sampling_cfg
    if wan or ltx:
        if mode.vace and stills:
            sample = _node(graph, "trim", "TrimVideoLatent", samples=sample, trim_amount=["reference", 3])
        # The untiled Wan decode exceeded the available VRAM on the Windows PC.
        frames = _node(graph, "decode", "VAEDecodeTiled", samples=sample, vae=vae,
                       tile_size=512 if mode.hybrid else 192, overlap=64 if mode.hybrid else 32,
                       temporal_size=32 if mode.hybrid else 16 if ltx else 8,
                       temporal_overlap=8 if mode.hybrid or ltx else 4)
    else:
        frames = _node(graph, "decode", "VAEDecode", samples=sample, vae=vae)
    video = _node(graph, "video", "CreateVideo", images=frames, fps=fps)
    _node(graph, "save", "SaveVideo", video=video, filename_prefix=f"FadedAI_Studio/{job_id}",
          **{"format": "mp4", "format.codec": "h264"})
    return graph


def lumi_reference_workflow(prompt, reference_name, output_prefix, seed, *, reference_size=None):
    mode = WAN_FALLBACKS["wan-image"]
    dimensions = reference_dimensions(*reference_size) if reference_size else (512, 288)
    graph = workflow(mode, prompt, [reference_name + " [temp]"], "lumi", seed,
                     frame_count=LUMI_VIDEO_FRAMES, dimensions=dimensions)
    del graph["video"], graph["save"]
    _node(graph, "10", "SaveWEBM", images=["decode", 0], filename_prefix=output_prefix,
          codec="vp9", fps=LUMI_VIDEO_FPS, crf=20)
    return graph, mode.models


def lumi_distilled_workflow(mode, prompt, reference_name, output_prefix, seed, *, reference_size=None):
    dimensions = None
    if reference_size:
        if mode.hybrid:
            dimensions = quality_dimensions(*reference_size)
        else:
            scale = 512 / max(reference_size)
            dimensions = tuple(max(64, round(side * scale / 32) * 32) for side in reference_size)
    photos = [reference_name + " [temp]"] if reference_name else []
    graph = workflow(mode, prompt, photos, "lumi", seed, frame_count=193, dimensions=dimensions)
    del graph["video"], graph["save"]
    _node(graph, "10", "SaveWEBM", images=["decode", 0], filename_prefix=output_prefix,
          codec="vp9", fps=24, crf=18)
    return graph, mode.models


def lumi_text_workflow(prompt, output_prefix, seed, model, clip, vae):
    models = (("UNETLoader", "unet_name", model), ("CLIPLoader", "clip_name", clip),
              ("VAELoader", "vae_name", vae))
    graph = {}
    unet = _node(graph, "1", "UNETLoader", unet_name=model, weight_dtype="default")
    shifted = _node(graph, "2", "ModelSamplingSD3", model=unet, shift=8)
    text = _node(graph, "3", "CLIPLoader", clip_name=clip, type="wan", device="default")
    positive = _node(graph, "4", "CLIPTextEncode", text=prompt, clip=text)
    negative = _node(graph, "5", "CLIPTextEncode", text="low quality, blurry, static, watermark", clip=text)
    decode = _node(graph, "6", "VAELoader", vae_name=vae)
    latent = _node(graph, "7", "EmptyHunyuanLatentVideo", width=512, height=288, length=LUMI_VIDEO_FRAMES, batch_size=1)
    sample = _node(graph, "8", "KSampler", seed=seed, steps=30, cfg=6, sampler_name="uni_pc",
                   scheduler="simple", denoise=1, model=shifted, positive=positive, negative=negative,
                   latent_image=latent)
    frames = _node(graph, "9", "VAEDecodeTiled", samples=sample, vae=decode, tile_size=192,
                   overlap=32, temporal_size=8, temporal_overlap=4)
    _node(graph, "10", "SaveWEBM", images=frames, filename_prefix=output_prefix, codec="vp9", fps=LUMI_VIDEO_FPS, crf=20)
    return graph, models
