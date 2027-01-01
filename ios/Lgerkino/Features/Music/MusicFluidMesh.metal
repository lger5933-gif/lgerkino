#include <metal_stdlib>
using namespace metal;

struct KinoFluidUniforms {
    float time;
    float aspect;
    float2 tilt;
    float4 audio; // bass, mid, high, beatPulse
    float4 c0;
    float4 c1;
    float4 c2;
    float4 c3;
};

struct KinoFluidVertexOut {
    float4 position [[position]];
    float2 uv;
};

vertex KinoFluidVertexOut fluid_mesh_vertex(uint vid [[vertex_id]]) {
    float2 positions[3] = {
        float2(-1.0, -1.0),
        float2( 3.0, -1.0),
        float2(-1.0,  3.0)
    };
    KinoFluidVertexOut out;
    out.position = float4(positions[vid], 0.0, 1.0);
    out.uv = positions[vid] * 0.5 + 0.5;
    out.uv.y = 1.0 - out.uv.y;
    return out;
}

static inline float smoothBasis(float x) {
    x = clamp(x, 0.0, 1.0);
    return x * x * (3.0 - 2.0 * x);
}

// Refine extracted pigments into deep, rich velvet-silk tones with a strict luminance ceiling
// so the ambient canvas never washes out lyrics or causes glare.
static inline float3 deepVelvetColor(float3 c, float boost) {
    float luma = dot(c, float3(0.299, 0.587, 0.114));
    float3 sat = mix(float3(luma), c, 1.24);
    float3 lifted = max(sat * boost, float3(0.024, 0.022, 0.032));
    float newLuma = dot(lifted, float3(0.299, 0.587, 0.114));
    float maxLuma = 0.34;
    if (newLuma > maxLuma) {
        lifted *= (maxLuma / newLuma);
    }
    return clamp(lifted, 0.0, 0.58);
}

fragment float4 fluid_mesh_fragment(KinoFluidVertexOut in [[stage_in]], constant KinoFluidUniforms &u [[buffer(0)]]) {
    float2 uv = in.uv;
    float t = u.time * 0.58;
    float bass = u.audio.x;
    float mid  = u.audio.y;
    float high = u.audio.z;
    float beat = u.audio.w;

    // Calm gyro parallax + slow, silky liquid domain warp
    float2 p = uv + u.tilt * 0.042;
    float warpAmp = 0.11 + bass * 0.055 + beat * 0.030;
    float2 warp1 = float2(
        sin(p.y * 2.6 + t * 0.82) * warpAmp + cos(p.x * 2.1 - t * 0.64) * (warpAmp * 0.55),
        cos(p.x * 2.5 - t * 0.72) * warpAmp + sin(p.y * 2.3 + t * 0.60) * (warpAmp * 0.52)
    );
    float2 q = p + warp1;
    float2 warp2 = float2(
        sin(q.y * 4.0 - t * 0.95 + mid * 0.9) * (0.042 + mid * 0.024),
        cos(q.x * 3.8 + t * 0.85 + high * 0.8) * (0.042 + high * 0.024)
    );
    float2 wp = clamp(q + warp2, 0.0, 1.0);

    float3 anchor = float3(0.028, 0.027, 0.036);
    float3 col0 = deepVelvetColor(u.c0.rgb, 1.05 + beat * 0.12);
    float3 col1 = deepVelvetColor(u.c1.rgb, 1.00 + mid * 0.10);
    float3 col2 = deepVelvetColor(u.c2.rgb, 1.08 + high * 0.10);
    float3 col3 = deepVelvetColor(u.c3.rgb, 0.82 + bass * 0.08);

    // Smooth 3x3 velvet control lattice
    float3 g00 = mix(col0, col1, 0.35 + 0.25 * sin(t * 0.62));
    float3 g10 = mix(col1, col2, 0.38 + 0.25 * cos(t * 0.54));
    float3 g20 = mix(col2, anchor, 0.36 + 0.20 * sin(t * 0.58 + 1.2));

    float3 g01 = mix(col2, col1, 0.40 + 0.22 * cos(t * 0.52 + 0.7));
    float3 g11 = mix(col0, col2, 0.48 + 0.24 * sin(t * 0.48 + 1.9)) * (1.04 + beat * 0.08);
    float3 g21 = mix(col1, col3, 0.44 + 0.20 * cos(t * 0.58 + 1.5));

    float3 g02 = mix(col3, anchor, 0.52);
    float3 g12 = mix(col3, anchor, 0.64);
    float3 g22 = anchor;

    float u0 = (1.0 - wp.x) * (1.0 - wp.x);
    float u1 = 2.0 * wp.x * (1.0 - wp.x);
    float u2 = wp.x * wp.x;

    float v0 = (1.0 - wp.y) * (1.0 - wp.y);
    float v1 = 2.0 * wp.y * (1.0 - wp.y);
    float v2 = wp.y * wp.y;

    float3 row0 = g00 * u0 + g10 * u1 + g20 * u2;
    float3 row1 = g01 * u0 + g11 * u1 + g21 * u2;
    float3 row2 = g02 * u0 + g12 * u1 + g22 * u2;
    float3 meshColor = row0 * v0 + row1 * v1 + row2 * v2;

    // Aspect-normalized coordinates for soft atmospheric pools (no harsh rings or glare)
    float2 aspectScale = u.aspect >= 1.0 ? float2(1.0, u.aspect) : float2(1.0 / max(0.35, u.aspect), 1.0);

    float2 poolA = float2(0.28 + 0.20 * sin(t * 0.65), 0.26 + 0.14 * cos(t * 0.55));
    float2 poolB = float2(0.72 + 0.18 * cos(t * 0.58), 0.36 + 0.16 * sin(t * 0.62));
    float dA = length((uv - poolA) * aspectScale);
    float dB = length((uv - poolB) * aspectScale);

    meshColor += col0 * exp(-dA * dA * 2.8) * (0.20 + bass * 0.10);
    meshColor += col1 * exp(-dB * dB * 3.0) * (0.16 + mid * 0.08);

    // Deep legibility floor for lyrics & transport controls (portrait bottom / landscape right)
    if (u.aspect >= 1.0) {
        float bottomScrim = smoothBasis((uv.y - 0.42) / 0.48);
        meshColor = mix(meshColor, anchor * 0.92 + col3 * 0.10, bottomScrim * 0.78);
    } else {
        float rightScrim = smoothBasis((uv.x - 0.42) / 0.45);
        meshColor = mix(meshColor, anchor * 0.92 + col3 * 0.10, rightScrim * 0.74);
    }

    // Soft cinema vignette
    float2 centered = (uv - 0.5) * float2(1.10, 1.0);
    float vig = 1.0 - dot(centered, centered) * 0.46;
    meshColor *= clamp(vig, 0.54, 1.02);

    // Micro triangular dither to eliminate 8-bit OLED banding
    float dither = fract(sin(dot(in.position.xy, float2(12.9898, 78.233))) * 43758.5453) - 0.5;
    meshColor += dither / 255.0;

    return float4(clamp(meshColor, 0.0, 0.68), 1.0);
}

#include <SwiftUI/SwiftUI_Metal.h>

// A travelling envelope bends the outer emulsion while the central subject stays sharp.
// All distances are in points. The maximum displacement stays within the 8pt sample apron.
[[ stitchable ]] half4 kinoEmulsion(float2 position, SwiftUI::Layer layer, float4 bounds,
                                     float4 motion, float4 spectrum) {
    float2 size = max(bounds.zw, float2(1.0));
    float2 uv = (position - bounds.xy) / size;
    float2 p = uv - 0.5;
    float time = motion.x;
    float gain = motion.y;
    float2 origin = motion.zw * 0.07;
    float r = length(p - origin);
    float edge = smoothstep(0.13, 0.54, r);
    float wave = sin(23.0*r - time*2.1 + 1.15*sin(6.0*p.y + time*0.55));
    float fold = sin(p.x*7.0 + time*0.72 + 1.6*cos(p.y*4.0 - time*0.53));
    float2 drift = float2(wave, fold) * edge * gain * (0.95 + 2.7*spectrum.x);
    // A shallow rounded lens around the very edge. Refract the existing sample
    // instead of creating a second blurred layer or moving the entire album.
    float2 edgeDistance = min(uv, 1.0 - uv) * size;
    float inset = min(edgeDistance.x, edgeDistance.y);
    float bevel = 1.0 - smoothstep(0.0, 11.0, inset);
    float2 normal = sign(p) * (1.0 - smoothstep(float2(0.0), float2(11.0), edgeDistance));
    float2 bend = -normal * (2.1 + 0.9 * spectrum.x) * min(gain, 1.0);
    float2 delta = clamp(drift + bend, float2(-7.5), float2(7.5));
    float2 samplePos = clamp(position + delta, bounds.xy + 0.5, bounds.xy + size - 0.5);
    half4 pixel = layer.sample(samplePos);
    float ribbon = p.y + 0.29*fold + 0.13*wave + 0.27*cos(time*0.44);
    float veil = exp(-ribbon*ribbon*88.0) * (0.24 + edge*0.76);
    float crest = pow(saturate(0.5 + 0.5*wave), 12.0) * edge;
    float3 tint = mix(float3(0.48,0.84,1.0), float3(1.0,0.74,0.44), 0.5 + 0.5*fold);
    float light = veil*(0.12 + spectrum.y*0.24) + crest*(0.05 + spectrum.w*0.21);
    float azimuth = time * 0.42 + motion.z * 0.85;
    float facing = dot(normal, float2(cos(azimuth), sin(azimuth)));
    float reflection = bevel * (0.06 + 0.26 * saturate(facing) + 0.12 * spectrum.z);
    float3 rgb = float3(pixel.rgb);
    rgb += (float(pixel.a) - rgb) * tint * saturate((light + reflection) * gain);
    return half4(half3(rgb), pixel.a);
}

// Grazing light on printed artwork. Derive the surface normal from the print
// itself, never displace the sampled photo, faces, or lettering.
[[ stitchable ]] half4 kinoPosterLight(float2 position, SwiftUI::Layer layer,
                                        float4 bounds, float travel, float angle, float energy) {
    float2 uv = (position - bounds.xy) / max(bounds.zw, float2(1.0));
    half4 ink = layer.sample(position);
    const half3 luminance = half3(0.2126h, 0.7152h, 0.0722h);
    half l = dot(ink.rgb, luminance);
    half dx = dot(layer.sample(position + float2(1.25, 0.0)).rgb, luminance) - l;
    half dy = dot(layer.sample(position + float2(0.0, 1.25)).rgb, luminance) - l;
    float d = uv.x + (uv.y - 0.5) * angle - travel;
    half beam = half(exp2(-d*d*10.0));
    half rim = half(exp2(-d*d*54.0));
    half relief = clamp(3.0h * dx + half(angle) * dy, -0.32h, 0.42h);
    half3 warmth = half3(1.0h, 0.88h, 0.70h);
    half3 fill = half3(0.56h, 0.76h, 1.0h);
    half3 sheen = warmth * (beam * 0.115h + rim * (0.038h + relief * 0.48h))
                + fill * half(smoothstep(0.18, 0.8, -d)) * 0.045h;
    half3 result = ink.rgb + sheen * half(energy) * (0.19h + l) * max(half3(0.0h), ink.a - ink.rgb);
    return half4(result, ink.a);
}
