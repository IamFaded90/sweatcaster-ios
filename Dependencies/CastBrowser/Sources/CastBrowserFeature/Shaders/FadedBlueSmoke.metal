// Adapted from Inferno's AnimatedGradientFill.metal (MIT).
// Copyright (c) 2023 Paul Hudson and other authors. See Licenses/Inferno.txt.
// Upstream: a40c7a0bdec03aae1bd0b96c41d6a75451bafd2c
// FadedAI: blue-only palette, low contrast, long period, soft ribbons.
#include <metal_stdlib>
using namespace metal;

[[ stitchable ]] half4 fadedBlueSmoke(float2 position, half4 color, float2 size, float time, float light) {
    float2 uv = position / max(size, float2(1.0));
    float2 rp = uv * 2.0 - 1.0;
    float phase = fmod(time * 0.045, 6.2831853);
    float angle = atan2(rp.y, rp.x) + phase;
    // Retain Inferno's angle-based gradient, using it only as a faint blue glow.
    float glow = abs(sin(angle)) * (1.0 - smoothstep(0.1, 1.3, length(rp)));
    float smoke = 0.0;
    for (int i = 0; i < 3; i++) {
        float band = 0.20 + float(i) * 0.30;
        float bend = sin(uv.x * 4.0 + phase + float(i) * 1.7) * 0.13;
        float distance = abs(uv.y - band - bend + uv.x * 0.15);
        smoke += exp(-distance * distance * 95.0) * 0.29;
    }
    half3 ink = mix(half3(0.18h, 0.40h, 0.76h), half3(0.66h, 0.79h, 0.98h), half(smoke));
    half alpha = half(clamp(smoke * 0.23 + glow * 0.07, 0.0, 0.26) * (light > 0.5 ? 0.55 : 1.0));
    return half4(ink * alpha, alpha) * color.a;
}
