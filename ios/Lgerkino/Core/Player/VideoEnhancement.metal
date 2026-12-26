#include <metal_stdlib>
using namespace metal;

kernel void stillMotion(texture2d<float, access::read> prev [[texture(0)]],
                        texture2d<float, access::read> next [[texture(1)]],
                        texture2d<float, access::write> out [[texture(2)]],
                        constant float &threshold [[buffer(0)]],
                        uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= out.get_width() || gid.y >= out.get_height()) return;
    int2 last = int2(prev.get_width(), prev.get_height()) - 1;
    float d = 0.0;
    for (int dy = -1; dy <= 1; dy++) {
        for (int dx = -1; dx <= 1; dx++) {
            uint2 p = uint2(clamp(int2(gid) * 2 + int2(dx, dy) * 2, int2(0), last));
            d = max(d, abs(prev.read(p).r - next.read(p).r));
        }
    }
    out.write(float4(smoothstep(threshold, threshold * 2.5, d)), gid);
}
kernel void stillCompose(texture2d<float, access::read> prev [[texture(0)]],
                         texture2d<float, access::read> next [[texture(1)]],
                         texture2d<float, access::sample> made [[texture(2)]],
                         texture2d<float, access::sample> moving [[texture(3)]],
                         texture2d<float, access::write> out [[texture(4)]],
                         constant float &phase [[buffer(0)]],
                         uint2 gid [[thread_position_in_grid]]) {
    uint2 size = uint2(out.get_width(), out.get_height());
    if (gid.x >= size.x || gid.y >= size.y) return;
    constexpr sampler linear(filter::linear, coord::normalized, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5) / float2(size);
    float4 real = phase < 0.5 ? prev.read(gid) : next.read(gid);
    out.write(mix(real, made.sample(linear, uv), moving.sample(linear, uv).r), gid);
}


struct FlowParams {
    float2 analysisTexel;
    float2 fullTexel;
    float fullStep;
    float hasPrior;
};

kernel void downsampleLuma(texture2d<float, access::sample> src [[texture(0)]],
                           texture2d<float, access::write> dst [[texture(1)]],
                           uint2 gid [[thread_position_in_grid]]) {
    uint2 size = uint2(dst.get_width(), dst.get_height());
    if (gid.x >= size.x || gid.y >= size.y) return;
    constexpr sampler lin(filter::linear, coord::normalized, address::clamp_to_edge);
    float2 cell = 1.0 / float2(size);
    float2 origin = float2(gid) * cell;
    float sum = 0.0;
    for (int j = 0; j < 4; j++) {
        for (int i = 0; i < 4; i++) {
            float2 uv = origin + (float2(float(i), float(j)) + 0.5) * 0.25 * cell;
            sum += src.sample(lin, uv).r;
        }
    }
    dst.write(float4(sum * 0.0625, 0.0, 0.0, 1.0), gid);
}

static float blockCost(texture2d<float, access::sample> a,
                       texture2d<float, access::sample> b,
                       sampler s,
                       float2 uv,
                       float2 cand,
                       float2 tap) {
    float sad = 0.0;
    for (int by = -1; by <= 1; by++) {
        for (int bx = -1; bx <= 1; bx++) {
            float2 o = float2(float(bx), float(by)) * tap;
            sad += abs(a.sample(s, uv + o - cand * 0.5).r - b.sample(s, uv + o + cand * 0.5).r);
        }
    }
    return sad * (1.0 / 9.0);
}

kernel void estimateFlow(texture2d<float, access::sample> aPrev [[texture(0)]],
                         texture2d<float, access::sample> aNext [[texture(1)]],
                         texture2d<float, access::sample> fPrev [[texture(2)]],
                         texture2d<float, access::sample> fNext [[texture(3)]],
                         texture2d<float, access::read> prior [[texture(4)]],
                         texture2d<float, access::write> mvOut [[texture(5)]],
                         constant FlowParams &p [[buffer(0)]],
                         device atomic_uint *counters [[buffer(1)]],
                         uint2 gid [[thread_position_in_grid]]) {
    uint2 size = uint2(mvOut.get_width(), mvOut.get_height());
    if (gid.x >= size.x || gid.y >= size.y) return;
    constexpr sampler lin(filter::linear, coord::normalized, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5) / float2(size);
    float2 at = p.analysisTexel;
    float2 tap = at * 2.0;

    float staticDiff = 0.0;
    for (int dy = -1; dy <= 1; dy++) {
        for (int dx = -1; dx <= 1; dx++) {
            float2 o = float2(float(dx), float(dy)) * at;
            staticDiff = max(staticDiff, abs(aPrev.sample(lin, uv + o).r - aNext.sample(lin, uv + o).r));
        }
    }
    float movingMask = smoothstep(0.02, 0.06, staticDiff);
    if (movingMask < 0.01) {
        mvOut.write(float4(0.0), gid);
        return;
    }
    bool counted = movingMask > 0.5;
    if (counted) {
        atomic_fetch_add_explicit(&counters[0], 1u, memory_order_relaxed);
    }

    float2 pred = p.hasPrior > 0.5 ? prior.read(gid).xy : float2(0.0);
    const float lambda = 0.0004;

    float2 best = float2(0.0);
    float bestCost = blockCost(aPrev, aNext, lin, uv, float2(0.0), tap) * 0.92 + lambda * length(pred / at);
    if (p.hasPrior > 0.5) {
        float c = blockCost(aPrev, aNext, lin, uv, pred, tap) * 0.96;
        if (c < bestCost) {
            bestCost = c;
            best = pred;
        }
    }

    // Coarse 5x5 grid, step 6 analysis texels (about +-12 texels = +-45px @1080p, +-90px @4K)
    for (int sy = -2; sy <= 2; sy++) {
        for (int sx = -2; sx <= 2; sx++) {
            if (sx == 0 && sy == 0) continue;
            float2 cand = float2(float(sx), float(sy)) * 6.0 * at;
            float c = blockCost(aPrev, aNext, lin, uv, cand, tap) + lambda * length((cand - pred) / at);
            if (c < bestCost) {
                bestCost = c;
                best = cand;
            }
        }
    }

    // Rings at step 3 and step 1 around the running best
    float ringSteps[2] = {3.0, 1.0};
    for (int k = 0; k < 2; k++) {
        float2 center = best;
        for (int ry = -1; ry <= 1; ry++) {
            for (int rx = -1; rx <= 1; rx++) {
                if (rx == 0 && ry == 0) continue;
                float2 cand = center + float2(float(rx), float(ry)) * ringSteps[k] * at;
                float c = blockCost(aPrev, aNext, lin, uv, cand, tap) + lambda * length((cand - pred) / at);
                if (c < bestCost) {
                    bestCost = c;
                    best = cand;
                }
            }
        }
    }

    // Sub-texel refinement on full-resolution luma
    float2 ft = p.fullTexel;
    float2 refined = best;
    float fullCost = blockCost(fPrev, fNext, lin, uv, refined, tap);
    float fineSteps[2] = {p.fullStep, 1.0};
    for (int k = 0; k < 2; k++) {
        if (k == 0 && p.fullStep <= 1.01) continue;
        float2 center = refined;
        for (int ry = -1; ry <= 1; ry++) {
            for (int rx = -1; rx <= 1; rx++) {
                if (rx == 0 && ry == 0) continue;
                float2 cand = center + float2(float(rx), float(ry)) * fineSteps[k] * ft;
                float c = blockCost(fPrev, fNext, lin, uv, cand, tap);
                if (c < fullCost) {
                    fullCost = c;
                    refined = cand;
                }
            }
        }
    }

    float confidence = 1.0 - smoothstep(0.035, 0.10, fullCost);
    if (counted && confidence < 0.35) {
        atomic_fetch_add_explicit(&counters[1], 1u, memory_order_relaxed);
    }
    mvOut.write(float4(refined.x, refined.y, confidence, movingMask), gid);
}

kernel void smoothFlow(texture2d<float, access::read> mvIn [[texture(0)]],
                       texture2d<float, access::write> mvOut [[texture(1)]],
                       uint2 gid [[thread_position_in_grid]]) {
    uint2 size = uint2(mvOut.get_width(), mvOut.get_height());
    if (gid.x >= size.x || gid.y >= size.y) return;

    float4 center = mvIn.read(gid);
    if (center.a < 0.01) {
        mvOut.write(float4(0.0), gid);
        return;
    }

    int2 pos = int2(gid);
    int2 last = int2(size) - 1;
    float2 sumFlow = float2(0.0);
    float sumWeight = 0.0;
    for (int dy = -1; dy <= 1; dy++) {
        for (int dx = -1; dx <= 1; dx++) {
            uint2 q = uint2(clamp(pos + int2(dx, dy), int2(0), last));
            float4 n = mvIn.read(q);
            float w = max(0.02, n.z * n.a) * ((dx == 0 && dy == 0) ? 2.0 : 1.0);
            sumFlow += n.xy * w;
            sumWeight += w;
        }
    }
    float2 meanFlow = sumFlow / max(sumWeight, 1e-4);
    float divergence = length((center.xy - meanFlow) * float2(size));
    float coherence = 1.0 - smoothstep(0.5, 2.0, divergence);
    // Outliers adopt the neighbourhood vector; coherent vectors keep their own (crisp motion edges).
    float2 flow = mix(meanFlow, center.xy, coherence);
    float conf = center.z * coherence;
    mvOut.write(float4(flow.x, flow.y, conf, center.a), gid);
}

kernel void warpInterpolate(texture2d<float, access::sample> prev [[texture(0)]],
                            texture2d<float, access::sample> next [[texture(1)]],
                            texture2d<float, access::sample> mvField [[texture(2)]],
                            texture2d<float, access::sample> prevY [[texture(3)]],
                            texture2d<float, access::sample> nextY [[texture(4)]],
                            texture2d<float, access::write> out [[texture(5)]],
                            constant float &phase [[buffer(0)]],
                            uint2 gid [[thread_position_in_grid]]) {
    uint2 size = uint2(out.get_width(), out.get_height());
    if (gid.x >= size.x || gid.y >= size.y) return;

    constexpr sampler lin(filter::linear, coord::normalized, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5) / float2(size);
    float4 prevAt = prev.sample(lin, uv);
    float4 nextAt = next.sample(lin, uv);
    float4 nearest = phase < 0.5 ? prevAt : nextAt;

    // Match at the midpoint, then advect the field to this output phase.
    float2 predictor = mvField.sample(lin, uv).xy;
    float4 mv = mvField.sample(lin, uv + (0.5 - phase) * predictor);
    float movingMask = mv.a;
    if (movingMask < 0.01) {
        out.write(nearest, gid);
        return;
    }

    // Static pixels (subtitles, channel logos, still backgrounds) stay pixel-exact.
    float yP = prevY.sample(lin, uv).r;
    float yN = nextY.sample(lin, uv).r;
    if (abs(yP - yN) < 0.02) {
        out.write(nearest, gid);
        return;
    }

    float2 flow = mv.xy;
    float2 uvPrev = uv - flow * phase;
    float2 uvNext = uv + flow * (1.0 - phase);
    float yWP = prevY.sample(lin, uvPrev).r;
    float yWN = nextY.sample(lin, uvNext).r;
    float mcError = abs(yWP - yWN);
    float reliability = 1.0 - smoothstep(0.035, 0.10, mcError);
    float weight = clamp(movingMask * mv.z * reliability, 0.0, 1.0);

    // Temporal-distance weighted bidirectional blend: the nearer source frame dominates.
    // Lean on the temporally nearer source; averaging two slightly misaligned warps is what softens pans.
    float side = clamp((phase - 0.5) * 2.5 + 0.5, 0.0, 1.0);
    float4 warped = mix(prev.sample(lin, uvPrev), next.sample(lin, uvNext), side);
    // Near-binary choice: a pixel is either motion-compensated or the nearest real pixel. Partial alpha
    // mixes of warped and unwarped images (and prev/next blends) are what render as ghosting/double edges.
    // Pairs with too many unreliable blocks are already held whole by the reliability vote.
    float w = smoothstep(0.48, 0.90, weight);
    out.write(mix(nearest, warped, w), gid);
}


struct CinemaParams {
    // x: yOffset, y: yInvSpan, z: ySpan, w: yMin
    float4 yCodec;
    // x: yMax, y: shadowDepth, z: highlightKnee, w: clarityGain
    float4 yTone;
    // x: uvCenter, y: uvInvSpan, z: uvSpan, w: uvMin
    float4 uvCodec;
    // x: uvMax, y: vibrance, z: maxClarityDelta, w: maxClarityOvershoot
    float4 uvVib;
};

static inline float decodeY(float raw, float4 yCodec) {
    return clamp((raw - yCodec.x) * yCodec.y, 0.0f, 1.0f);
}

static inline float applyFilmicTone(float y, float shadowDepth, float highlightKnee) {
    float toned = y - shadowDepth * sin(6.2831853f * y);
    if (toned > highlightKnee) {
        float t = (toned - highlightKnee) / max(1.0f - highlightKnee, 1e-4f);
        float soft = t + 0.08f * t * (1.0f - t);
        toned = highlightKnee + (1.0f - highlightKnee) * min(soft, 1.0f);
    }
    return clamp(toned, 0.0f, 1.0f);
}

kernel void cinemaEnhance(texture2d<float, access::read> inY [[texture(0)]],
                          texture2d<float, access::read> inUV [[texture(1)]],
                          texture2d<float, access::write> outY [[texture(2)]],
                          texture2d<float, access::write> outUV [[texture(3)]],
                          constant CinemaParams &p [[buffer(0)]],
                          uint2 gid [[thread_position_in_grid]]) {
    uint2 uvSize = uint2(outUV.get_width(), outUV.get_height());
    if (gid.x >= uvSize.x || gid.y >= uvSize.y) return;

    uint2 ySize = uint2(outY.get_width(), outY.get_height());
    int2 yLast = int2(ySize) - 1;

    float ySum = 0.0f;
    float yCount = 0.0f;

    for (uint dy = 0; dy < 2; dy++) {
        for (uint dx = 0; dx < 2; dx++) {
            uint2 pos = gid * 2 + uint2(dx, dy);
            if (pos.x >= ySize.x || pos.y >= ySize.y) continue;

            int2 ipos = int2(pos);
            float c = decodeY(inY.read(pos).r, p.yCodec);
            float n = decodeY(inY.read(uint2(clamp(ipos + int2(0, -1), int2(0), yLast))).r, p.yCodec);
            float s = decodeY(inY.read(uint2(clamp(ipos + int2(0,  1), int2(0), yLast))).r, p.yCodec);
            float w = decodeY(inY.read(uint2(clamp(ipos + int2(-1, 0), int2(0), yLast))).r, p.yCodec);
            float e = decodeY(inY.read(uint2(clamp(ipos + int2( 1, 0), int2(0), yLast))).r, p.yCodec);

            // Noise-gated, contrast-adaptive halo-free micro-clarity
            float mn = min(c, min(min(n, s), min(w, e)));
            float mx = max(c, max(max(n, s), max(w, e)));
            float noiseGate = smoothstep(0.012f, 0.042f, mx - mn);
            float amp = sqrt(clamp(min(mn, 1.0f - mx) / max(mx, 1e-4f), 0.0f, 1.0f));
            float detail = c - 0.25f * (n + s + w + e);
            float delta = clamp(detail * p.yTone.w * noiseGate * amp, -p.uvVib.z, p.uvVib.z);
            float crisp = clamp(c + delta, mn - p.uvVib.w, mx + p.uvVib.w);
            crisp = clamp(crisp, 0.0f, 1.0f);

            // Filmic cinema tone curve (rich shadow depth + clean midtones + creamy highlight roll-off)
            float toned = applyFilmicTone(crisp, p.yTone.y, p.yTone.z);
            ySum += toned;
            yCount += 1.0f;

            float yEncoded = clamp(toned * p.yCodec.z + p.yCodec.x, p.yCodec.w, p.yTone.x);
            outY.write(float4(yEncoded, 0.0f, 0.0f, 1.0f), pos);
        }
    }

    // Natural cinema color vibrance with YCbCr skin-tone & deep-shadow protection
    float yAvg = ySum / max(yCount, 1.0f);
    float2 uvRaw = inUV.read(gid).rg;
    float2 uv = (uvRaw - p.uvCodec.x) * p.uvCodec.y;
    float sat = length(uv);
    float satRoll = smoothstep(0.09f, 0.38f, sat);
    float shadowGate = smoothstep(0.03f, 0.10f, yAvg);
    float skinCb = 1.0f - smoothstep(0.0f, 0.11f, abs(uv.x + 0.09f));
    float skinCr = 1.0f - smoothstep(0.0f, 0.11f, abs(uv.y - 0.11f));
    float skinMask = skinCb * skinCr;
    float gain = 1.0f + p.uvVib.y * (1.0f - satRoll) * shadowGate * (1.0f - 0.65f * skinMask);
    float2 uvEnhanced = clamp(uv * gain, float2(-0.5f), float2(0.5f));
    float2 uvEncoded = clamp(uvEnhanced * p.uvCodec.z + p.uvCodec.x, float2(p.uvCodec.w), float2(p.uvVib.x));
    outUV.write(float4(uvEncoded.x, uvEncoded.y, 0.0f, 1.0f), gid);
}

struct Params {
    float4 decode;
    float4 matrix;
    float4 row0, row1, row2;
    float4 curve;
};
static float oetf(float e) {
    const float a = 0.17883277, b = 0.28466892, c = 0.55991073;
    return e <= 1.0 / 12.0 ? sqrt(3.0 * e) : a * log(12.0 * e - b) + c;
}
kernel void sdrToHlg(texture2d<float, access::read> lumaIn [[texture(0)]],
                     texture2d<float, access::read> chromaIn [[texture(1)]],
                     texture2d<float, access::write> lumaOut [[texture(2)]],
                     texture2d<float, access::write> chromaOut [[texture(3)]],
                     constant Params &p [[buffer(0)]],
                     uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= chromaOut.get_width() || gid.y >= chromaOut.get_height()) return;
    float2 c = (chromaIn.read(gid).rg - p.decode.z) * p.decode.w;
    uint2 size = uint2(lumaOut.get_width(), lumaOut.get_height());
    float2 sum = float2(0.0);
    float count = 0.0;
    for (uint dy = 0; dy < 2; dy++) {
        for (uint dx = 0; dx < 2; dx++) {
            uint2 pos = gid * 2 + uint2(dx, dy);
            if (pos.x >= size.x || pos.y >= size.y) continue;
            float y = (lumaIn.read(pos).r - p.decode.x) * p.decode.y;
            float3 rgb = clamp(
                float3(y + p.matrix.x * c.y,
                       y - p.matrix.y * c.x - p.matrix.z * c.y,
                       y + p.matrix.w * c.x),
                float3(0.0), float3(1.0)
            );
            float3 light = pow(rgb, float3(2.4));
            light = max(float3(dot(p.row0.xyz, light), dot(p.row1.xyz, light), dot(p.row2.xyz, light)), float3(0.0));
            float lum = dot(float3(0.2627, 0.6780, 0.0593), light);
            float lift = max(0.0, (lum - p.curve.x) / (1.0 - p.curve.x));
            float target = p.curve.z * lum + (1.0 - p.curve.z) * p.curve.y * lift * lift;
            float3 scene = lum > 1e-5 ? light * (target / lum) * pow(max(target, 1e-5), -0.2 / 1.2) : float3(0.0);
            float peak = max(scene.r, max(scene.g, scene.b));
            if (peak > 1.0) scene /= peak;
            float3 e = float3(oetf(scene.r), oetf(scene.g), oetf(scene.b));
            float luma = dot(float3(0.2627, 0.6780, 0.0593), e);
            sum += float2((e.b - luma) / 1.8814, (e.r - luma) / 1.4746);
            count += 1.0;
            lumaOut.write(float4(round(clamp(64.0 + 876.0 * luma, 64.0, 940.0)) * 64.0 / 65535.0), pos);
        }
    }
    float2 chroma = sum / max(count, 1.0);
    chromaOut.write(float4(round(clamp(512.0 + 896.0 * chroma, 64.0, 960.0)) * 64.0 / 65535.0, 0.0, 1.0), gid);
}
