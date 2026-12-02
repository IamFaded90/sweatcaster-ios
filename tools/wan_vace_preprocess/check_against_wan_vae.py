"""Compare native VACE tensors with a local ComfyUI Wan 2.1 VAE checkpoint on CPU."""

import argparse
import ctypes
from pathlib import Path
import sys

import numpy as np
import torch
import torch.nn.functional as functional
from safetensors.torch import load_file


CANVAS = 32
FRAMES = 5
FLOAT_PTR = ctypes.POINTER(ctypes.c_float)
COUNT = ctypes.c_int
VAE_CALLBACK = ctypes.CFUNCTYPE(COUNT, FLOAT_PTR, COUNT, COUNT, COUNT, FLOAT_PTR, COUNT)


def load_encoder(comfy_root, weights):
    sys.path.insert(0, str(comfy_root.resolve(strict=True)))
    from comfy.latent_formats import Wan21
    from comfy.ldm.wan.vae import WanVAE

    torch.set_num_threads(2)
    vae = WanVAE(dim=96, z_dim=16, temperal_downsample=[False, True, True]).eval()
    vae.load_state_dict(load_file(str(weights.resolve(strict=True)), device="cpu"))
    latent_format = Wan21()

    @torch.inference_mode()
    def encode(pixels):
        return latent_format.process_in(vae.encode(2 * pixels - 1))

    return encode


def reference_conditioning(encode, start, end):
    control = torch.full((1, 3, FRAMES, CANVAS, CANVAS), 128 / 255)
    mask = torch.ones((1, 1, FRAMES, CANVAS, CANVAS))
    control[:, :, :1] = start
    mask[:, :, :1] = 0
    if end is not None:
        control[:, :, -1:] = end
        mask[:, :, -1:] = 0
    inactive = encode((control - 0.5) * (1 - mask) + 0.5)
    reactive = encode((control - 0.5) * mask + 0.5)
    ref = encode(start)

    latent_canvas = CANVAS // 8
    depth = (FRAMES - 1) // 4 + 1
    mask = mask[:, 0].reshape(1, FRAMES, latent_canvas, 8, latent_canvas, 8)
    mask = mask.permute(0, 3, 5, 1, 2, 4).reshape(1, 64, FRAMES, latent_canvas, latent_canvas)
    mask = functional.interpolate(mask, size=(depth, latent_canvas, latent_canvas), mode="nearest-exact")
    return torch.cat((torch.cat((ref, inactive), dim=2),
                      torch.cat((torch.zeros_like(ref), reactive), dim=2),
                      torch.cat((torch.zeros_like(mask[:, :, :1]), mask), dim=2)), dim=1)


def load_native_probe(path, encode):
    library = ctypes.CDLL(str(path.resolve(strict=True)))
    probe = library.faded_vace_probe
    probe.argtypes = [FLOAT_PTR, FLOAT_PTR, COUNT, COUNT, COUNT, FLOAT_PTR, COUNT, VAE_CALLBACK]
    probe.restype = COUNT

    @VAE_CALLBACK
    def encode_callback(source, width, height, depth, output, capacity):
        pixels = np.ctypeslib.as_array(source, shape=(width * height * 3 * depth,)).copy()
        latent = encode(torch.from_numpy(pixels).reshape(1, 3, depth, height, width)).contiguous().numpy().reshape(-1)
        if latent.size != capacity:
            return 0
        np.ctypeslib.as_array(output, shape=(capacity,))[:] = latent
        return 1

    def native_conditioning(start, end, shape):
        start_pixels = start.contiguous().numpy()
        end_pixels = end.contiguous().numpy() if end is not None else None
        output = np.empty(shape, dtype=np.float32)
        end_pointer = end_pixels.ctypes.data_as(FLOAT_PTR) if end_pixels is not None else None
        trim = probe(start_pixels.ctypes.data_as(FLOAT_PTR), end_pointer, CANVAS, CANVAS, FRAMES,
                     output.ctypes.data_as(FLOAT_PTR), output.size, encode_callback)
        if trim != 1:
            raise AssertionError(f"Expected a single prepended latent, got {trim}")
        return output

    return native_conditioning


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("native_library", type=Path, help="Compiled real_wan_vae_bridge shared library")
    cli.add_argument("comfy_root", type=Path, help="Existing ComfyUI checkout")
    cli.add_argument("vae_weights", type=Path, help="Existing Wan 2.1 VAE safetensors")
    args = cli.parse_args()
    encode = load_encoder(args.comfy_root, args.vae_weights)
    native = load_native_probe(args.native_library, encode)

    start = torch.linspace(0.125, 0.875, CANVAS * CANVAS * 3).reshape(1, 3, 1, CANVAS, CANVAS)
    end = start.flip(4).contiguous()
    outputs = []
    for label, last in (("one photo", None), ("first and last photos", end), ("changed last photo", 1 - end)):
        expected = reference_conditioning(encode, start, last).numpy()
        result = native(start, last, expected.shape)
        np.testing.assert_allclose(result, expected, rtol=0, atol=1e-6, equal_nan=False)
        outputs.append(result)
        print(f"{label}: native conditioning matches the local Wan VAE reference", flush=True)
    np.testing.assert_array_equal(outputs[1][:, :, :1], outputs[2][:, :, :1])
    change = float(np.max(np.abs(outputs[1] - outputs[2])))
    if change <= 1e-3:
        raise AssertionError("Changing the last photo did not reach VACE conditioning")
    print(f"Last photo changed the VACE tensor by {change:.8g} with the prepended reference unchanged")


if __name__ == "__main__":
    main()
