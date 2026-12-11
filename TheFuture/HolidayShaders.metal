#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// Light effects for holiday art (HolidayArt.swift), used as fill shaders in a Canvas.
// Both return premultiplied color. Ported from the holiday art sandbox.

// Integer hash (sin hashes streak on iPhone).
static float hash1(float n) {
    uint x = uint(int(floor(n)) + 1000000);
    x ^= x >> 16; x *= 0x7feb352du; x ^= x >> 15; x *= 0x846ca68bu; x ^= x >> 16;
    return float(x) / 4294967295.0;
}

static float vnoise(float x) {
    float i = floor(x), f = fract(x);
    f = f * f * (3.0 - 2.0 * f);
    return mix(hash1(i), hash1(i + 1.0), f);
}

// Signed distance to a capsule whose radius runs from r1 at the bottom to r2 at height h.
static float sdUnevenCapsule(float2 p, float r1, float r2, float h) {
    p.x = abs(p.x);
    float b = (r1 - r2) / h;
    float a = sqrt(1.0 - b * b);
    float k = dot(p, float2(-b, a));
    if (k < 0.0) return length(p) - r1;
    if (k > a * h) return length(p - float2(0.0, h)) - r2;
    return dot(p, float2(a, b)) - r1;
}

/// A candle flame standing on `tip` (the wick's top), `size` points across its base unit:
/// blue at the root, orange body, white-hot core, a soft warm halo; flickers and sways.
[[ stitchable ]] half4 holidayFlame(float2 pos, float2 tip, float size, float t, float phase, float dark) {
    float fh = 1.0 + 0.36 * (vnoise(t * 9.0 + phase) - 0.5) + 0.08 * sin(t * 23.0 + phase);
    float2 q = (pos - tip) / size;
    q.y = -q.y;
    float u = clamp(q.y / 1.6, 0.0, 1.0);
    q.x -= (vnoise(t * 3.0 + phase) - 0.5) * 0.5 * u * u + sin(t * 11.0 + phase) * 0.04 * u;
    q.y /= fh;
    float d = sdUnevenCapsule(q - float2(0.0, 0.28), 0.26, 0.03, 1.1);
    float body = smoothstep(0.06, -0.06, d);
    float core = smoothstep(0.02, -0.16, d + 0.05 + u * 0.1);
    float3 c = mix(float3(1.0, 0.38, 0.06), float3(1.0, 0.72, 0.25), smoothstep(-0.02, -0.14, d));
    c = mix(c, float3(1.0, 0.97, 0.85), core);
    c = mix(c, float3(0.35, 0.45, 1.0), smoothstep(0.25, 0.0, q.y) * 0.55 * body * (1.0 - core));
    float2 hq = q - float2(0.0, 0.5);
    float halo = exp(-dot(hq, hq) * 0.55) * (dark > 0.5 ? 0.5 : 0.32) * fh;
    float3 col = c * body;
    float a = body;
    col += float3(1.0, 0.6, 0.2) * halo * (1.0 - a);
    a += halo * (1.0 - a) * 0.9;
    return half4(half3(min(col, float3(1.0))), half(clamp(a, 0.0, 1.0)));
}

/// A light bulb's glow around `center`: a soft colored halo plus a hot pinpoint, both
/// scaled by `bright` (0 to 1).
[[ stitchable ]] half4 holidayGlow(float2 pos, float2 center, float radius, float bright, half4 color, float dark) {
    float d = length(pos - center);
    float g = exp(-d * d / (radius * radius)) * bright * (dark > 0.5 ? 0.85 : 0.55);
    float pin = exp(-d * d / (radius * radius * 0.08)) * bright * bright * 0.9;
    float3 c = float3(color.rgb);
    float3 col = c * g + mix(c, float3(1.0), 0.6) * pin;
    float a = clamp(g + pin * (1.0 - g), 0.0, 1.0);
    return half4(half3(min(col, float3(1.0))), half(a));
}

// A light seen through a lens: soft colored halo, hot pinpoint, and thin
// diffraction spikes (a bright cross plus fainter diagonals) whose length
// grows with brightness. Spikes stay screen-aligned like a camera's.
[[ stitchable ]] half4 holidaySpike(float2 pos, float2 center, float radius, float bright, half4 color, float dark) {
    float2 v = pos - center;
    float d = length(v);
    float g = exp(-d * d / (radius * radius)) * bright * (dark > 0.5 ? 0.6 : 0.4);
    float pin = exp(-d * d / (radius * radius * 0.05)) * bright * 0.95;
    float len = radius * (1.4 + 2.2 * bright * bright);
    float w = 0.28;
    float cross = exp(-v.y * v.y / (w * w)) * exp(-abs(v.x) / len)
                + exp(-v.x * v.x / (w * w)) * exp(-abs(v.y) / len);
    float2 r = float2(v.x + v.y, v.y - v.x) * 0.70710678;
    float diag = exp(-r.y * r.y / (w * w)) * exp(-abs(r.x) / (len * 0.45))
               + exp(-r.x * r.x / (w * w)) * exp(-abs(r.y) / (len * 0.45));
    float s = (cross + 0.35 * diag) * bright * (dark > 0.5 ? 0.9 : 0.7);
    float3 c = float3(color.rgb);
    float3 white = mix(c, float3(1.0), 0.65);
    float3 col = c * g + white * (pin + s);
    float a = clamp(g + (pin + s) * (1.0 - g), 0.0, 1.0);
    return half4(half3(min(col, float3(1.0))), half(a));
}
