#include <metal_stdlib>
using namespace metal;

// All dimensions in this block are logical display points. The edge pass renders
// premultiplied color for compositing directly onto the desktop.
struct EffectUniforms {
    float4 geometry;    // width, height, integrated motion, display scale
    float4 rhythm;      // sub bass, bass, low mids, mids
    float4 detail;      // high mids, treble, beat, transient
    float4 light;       // energy, brightness, intensity, softness
    float4 paint;       // thickness, preset, edge motion, animated gradient
    float4 primary;
    float4 secondary;
};

struct Raster {
    float4 position [[position]];
    float2 uv;
};

static Raster vertexAt(float2 uv) {
    Raster out;
    out.position = float4(uv.x * 2.0 - 1.0, 1.0 - uv.y * 2.0, 0.0, 1.0);
    out.uv = uv;
    return out;
}

static float edgeReach(constant EffectUniforms& u) {
    return u.paint.x * (1.1 + 1.65 * u.light.w);
}

// Four strips leave the center untouched and do not overlap in the corners.
vertex Raster edgeVertex(uint i [[vertex_id]], constant EffectUniforms& u [[buffer(0)]]) {
    constexpr float2 corners[] = {float2(0,0),float2(1,0),float2(0,1),
                                  float2(0,1),float2(1,0),float2(1,1)};
    float2 inset = min(float2(0.499), edgeReach(u) / max(u.geometry.xy, 1.0));
    float4 rect;
    switch (i / 6) {
        case 0: rect = float4(0,0,1,inset.y); break;
        case 1: rect = float4(0,1-inset.y,1,1); break;
        case 2: rect = float4(0,inset.y,inset.x,1-inset.y); break;
        default: rect = float4(1-inset.x,inset.y,1,1-inset.y); break;
    }
    return vertexAt(mix(rect.xy, rect.zw, corners[i % 6]));
}

fragment float4 edgeFragment(Raster in [[stage_in]], constant EffectUniforms& u [[buffer(0)]]) {
    float2 margins = min(in.uv, 1.0 - in.uv) * u.geometry.xy;
    float dist = min(margins.x, margins.y);
    float phase = u.geometry.z * u.paint.w;
    float2 p = 2.0 * in.uv - 1.0;
    float angle = atan2(p.y, p.x);
    float energetic = float(u.paint.y == 1.0);
    float minimal = float(u.paint.y == 2.0);
    float spread = u.paint.x * (0.21 + 0.53 * u.light.w + u.rhythm.x * 0.14);
    float bloom = exp2(-2.8 * dist / max(1.0, spread));
    float diffusion = exp2(-2.5 * dist / max(1.0, spread * 2.65));
    float falloff = 1.0 - smoothstep(0.65, 1.0, dist / edgeReach(u));
    float orbit = float(u.paint.z == 1.0);
    float ripples = float(u.paint.z == 2.0);
    float travel = angle * (2.0 + energetic) - phase * (0.55 + energetic * 0.27 + orbit * 0.52);
    float fold = sin(angle * 3.0 + phase * 0.37) * (0.32 + 0.64 * u.rhythm.w);
    float aurora = 0.5 + 0.5 * cos(travel + fold);
    float runner = smoothstep(0.12, 0.94, 0.5 + 0.5 * cos(angle - phase * 1.08));
    float twin = 0.5 + 0.5 * cos(2.0 * angle + phase * 0.62);
    float pool = mix(aurora, runner, orbit);
    pool = mix(pool, 0.33 + 0.67 * twin, ripples);
    float bass = smoothstep(0.02, 0.82, 0.45*u.rhythm.x + 0.55*u.rhythm.y);
    float veilDepth = spread * (0.38 + 0.66 * pool + 0.5 * bass);
    float veil = exp2(-3.0 * abs(dist - veilDepth) / max(2.0,spread));
    float ripple = pow(0.5 + 0.5*cos(4.0*angle-phase*0.76+fold-dist/max(2.0,spread)),4.0);
    float drift = 0.5 + 0.5 * sin(angle + 0.92 * sin(angle * 2.0 - phase * 0.24) + phase * 0.18);
    float mixAmount = smoothstep(0.07, 0.95, drift);
    float3 col = mix(u.primary.rgb, u.secondary.rgb, mixAmount);
    col = mix(col, float3(1), (0.075 * u.detail.x + 0.15 * ripples * ripple * u.detail.y) * bloom);
    float activity = saturate(u.light.x * 1.62 + u.rhythm.y * 0.38 + u.detail.z * (0.09 + 0.14 * energetic));
    float alpha = ((0.65+0.27*bass)*bloom + 0.31*diffusion + veil*(0.21+0.24*energetic+0.16*orbit)*(1.0-0.78*minimal) + ripple*u.detail.y*(0.16+0.92*ripples)*diffusion) * falloff * (0.20 + 0.80 * pool);
    alpha *= activity * u.light.z * u.light.y * (0.75 + 0.24 * energetic - 0.35 * minimal);
    alpha = saturate(alpha);
    return float4(col * alpha, alpha);
}
