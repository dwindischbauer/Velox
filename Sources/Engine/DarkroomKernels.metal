#include <metal_stdlib>
using namespace metal;

#include <CoreImage/CoreImage.h>

static inline float3 linear_to_perceptual(float3 c) {
    float3 clamped = max(c, float3(0.0f));
    return pow(clamped, float3(1.0f / 2.2f));
}

static inline float3 perceptual_to_linear(float3 c) {
    float3 clamped = max(c, float3(0.0f));
    return pow(clamped, float3(2.2f));
}

static inline float3 rgb_to_hsl(float3 c) {
    float maxC = max(c.r, max(c.g, c.b));
    float minC = min(c.r, min(c.g, c.b));
    float l = 0.5f * (maxC + minC);
    float d = maxC - minC;

    if (d < 1e-5f) {
        return float3(0.0f, 0.0f, l);
    }

    float s = (l > 0.5f) ? (d / max(2.0f - maxC - minC, 1e-5f)) : (d / max(maxC + minC, 1e-5f));
    float h = 0.0f;
    if (maxC == c.r) {
        h = (c.g - c.b) / d + (c.g < c.b ? 6.0f : 0.0f);
    } else if (maxC == c.g) {
        h = (c.b - c.r) / d + 2.0f;
    } else {
        h = (c.r - c.g) / d + 4.0f;
    }
    h /= 6.0f;
    return float3(h, s, l);
}

static inline float hue_to_rgb(float p, float q, float t) {
    float tt = t;
    if (tt < 0.0f) tt += 1.0f;
    if (tt > 1.0f) tt -= 1.0f;
    if (tt < 1.0f / 6.0f) return p + (q - p) * 6.0f * tt;
    if (tt < 0.5f) return q;
    if (tt < 2.0f / 3.0f) return p + (q - p) * (2.0f / 3.0f - tt) * 6.0f;
    return p;
}

static inline float3 hsl_to_rgb(float3 hsl) {
    float h = hsl.x;
    float s = clamp(hsl.y, 0.0f, 1.0f);
    float l = clamp(hsl.z, 0.0f, 1.0f);

    if (s < 1e-5f) {
        return float3(l);
    }
    float q = (l < 0.5f) ? (l * (1.0f + s)) : (l + s - l * s);
    float p = 2.0f * l - q;
    return float3(
        hue_to_rgb(p, q, h + 1.0f / 3.0f),
        hue_to_rgb(p, q, h),
        hue_to_rgb(p, q, h - 1.0f / 3.0f)
    );
}

static inline float band_weight(float hueDeg, float centerDeg, float widthDeg) {
    float diff = fabs(hueDeg - centerDeg);
    if (diff > 180.0f) diff = 360.0f - diff;
    float t = clamp(1.0f - diff / widthDeg, 0.0f, 1.0f);
    return t * t * (3.0f - 2.0f * t);
}

extern "C" {
namespace coreimage {

float4 darkroom_tonal_shaping(sample_t s, float whites, float blacks, float dehaze) {
    float3 p = linear_to_perceptual(s.rgb);
    float luma = dot(p, float3(0.2126f, 0.7152f, 0.0722f));

    // Smooth Whites & Blacks rolloff
    float hiMask = smoothstep(0.55f, 1.0f, luma);
    float loMask = 1.0f - smoothstep(0.0f, 0.35f, luma);

    p += whites * 0.28f * hiMask;
    p += blacks * 0.22f * loMask;

    // Dehaze increases local micro-contrast and deepens haze floor
    if (fabs(dehaze) > 0.001f) {
        float pivot = 0.48f;
        float contrastGain = 1.0f + dehaze * 0.35f;
        float3 dehazed = (p - pivot) * contrastGain + pivot - dehaze * 0.05f;
        p = mix(p, dehazed, 0.85f);
    }

    float3 outRGB = perceptual_to_linear(clamp(p, 0.0f, 1.6f));
    return float4(outRGB, s.a);
}

float4 darkroom_hsl_mixer(
    sample_t s,
    float4 h0_3,
    float4 h4_7,
    float4 s0_3,
    float4 s4_7,
    float4 l0_3,
    float4 l4_7
) {
    float3 p = clamp(linear_to_perceptual(s.rgb), 0.0f, 1.0f);
    float3 hsl = rgb_to_hsl(p);

    if (hsl.y < 0.01f) {
        return s;
    }

    float hueDeg = hsl.x * 360.0f;

    float w0 = band_weight(hueDeg,   0.0f, 32.0f); // Red
    float w1 = band_weight(hueDeg,  30.0f, 30.0f); // Orange
    float w2 = band_weight(hueDeg,  60.0f, 34.0f); // Yellow
    float w3 = band_weight(hueDeg, 120.0f, 52.0f); // Green
    float w4 = band_weight(hueDeg, 180.0f, 45.0f); // Aqua
    float w5 = band_weight(hueDeg, 225.0f, 48.0f); // Blue
    float w6 = band_weight(hueDeg, 275.0f, 42.0f); // Purple
    float w7 = band_weight(hueDeg, 320.0f, 40.0f); // Magenta

    float wSum = max(w0 + w1 + w2 + w3 + w4 + w5 + w6 + w7, 1e-4f);

    float dH = (w0 * h0_3.x + w1 * h0_3.y + w2 * h0_3.z + w3 * h0_3.w +
                w4 * h4_7.x + w5 * h4_7.y + w6 * h4_7.z + w7 * h4_7.w) / wSum;
    float dS = (w0 * s0_3.x + w1 * s0_3.y + w2 * s0_3.z + w3 * s0_3.w +
                w4 * s4_7.x + w5 * s4_7.y + w6 * s4_7.z + w7 * s4_7.w) / wSum;
    float dL = (w0 * l0_3.x + w1 * l0_3.y + w2 * l0_3.z + w3 * l0_3.w +
                w4 * l4_7.x + w5 * l4_7.y + w6 * l4_7.z + w7 * l4_7.w) / wSum;

    hsl.x = fract(hsl.x + dH * (30.0f / 360.0f));
    hsl.y = clamp(hsl.y * (1.0f + dS), 0.0f, 1.0f);
    hsl.z = clamp(hsl.z + dL * 0.25f * hsl.y, 0.0f, 1.0f);

    float3 adjusted = hsl_to_rgb(hsl);
    return float4(perceptual_to_linear(adjusted), s.a);
}

float4 darkroom_color_grade(
    sample_t s,
    float4 shadowTint,
    float4 highlightTint,
    float balance
) {
    float3 p = clamp(linear_to_perceptual(s.rgb), 0.0f, 1.0f);
    float luma = dot(p, float3(0.2126f, 0.7152f, 0.0722f));

    float splitPoint = clamp(0.5f - balance * 0.25f, 0.15f, 0.85f);
    float shadowMask = 1.0f - smoothstep(0.0f, splitPoint + 0.2f, luma);
    float highlightMask = smoothstep(splitPoint - 0.2f, 1.0f, luma);

    float3 shadowColor = mix(float3(1.0f), shadowTint.rgb, shadowTint.a * 0.45f);
    float3 hiColor = mix(float3(1.0f), highlightTint.rgb, highlightTint.a * 0.45f);

    p = mix(p, p * shadowColor, shadowMask * shadowTint.a);
    p = mix(p, p * hiColor + (hiColor - 1.0f) * 0.08f, highlightMask * highlightTint.a);

    return float4(perceptual_to_linear(clamp(p, 0.0f, 1.0f)), s.a);
}

float4 darkroom_film_grain(
    sample_t s,
    float amount,
    float sizeParam,
    destination dest
) {
    float2 coord = floor(dest.coord() / max(sizeParam, 1.0f));
    float n = fract(sin(dot(coord, float2(12.9898f, 78.233f))) * 43758.5453f);
    float n2 = fract(sin(dot(coord + float2(17.13f, 3.71f), float2(39.346f, 11.135f))) * 24634.6345f);
    float grain = ((n + n2) * 0.5f) - 0.5f;

    float3 p = clamp(linear_to_perceptual(s.rgb), 0.0f, 1.0f);
    float luma = dot(p, float3(0.2126f, 0.7152f, 0.0722f));
    // Midtone-weighted organic grain (drops gently in pure black and pure white)
    float lumaMask = smoothstep(0.02f, 0.22f, luma) * (1.0f - smoothstep(0.75f, 1.0f, luma));
    float strength = amount * 0.14f * mix(0.35f, 1.0f, lumaMask);

    p = clamp(p + float3(grain * strength), 0.0f, 1.0f);
    return float4(perceptual_to_linear(p), s.a);
}

float4 darkroom_lut_blend(sample_t base, sample_t graded, float intensity) {
    return mix(base, graded, clamp(intensity, 0.0f, 1.0f));
}

} // namespace coreimage
} // extern "C"
