// WebGL port of the native edge pass in Sources/Visuals/PulseEffects.metal.
const uniforms = `#version 300 es
precision highp float;
struct EffectUniforms {
  vec4 geometry;
  vec4 rhythm;
  vec4 detail;
  vec4 light;
  vec4 paint;
  vec4 primary;
  vec4 secondary;
};
uniform EffectUniforms u;
float edgeReach() { return u.paint.x * (1.1 + 1.65 * u.light.w); }
`;

export const glowVertex =
  uniforms +
  `
out vec2 vUV;
const vec2 corners[6] = vec2[](vec2(0,0), vec2(1,0), vec2(0,1),
                               vec2(0,1), vec2(1,0), vec2(1,1));
void main() {
  vec2 inset = min(vec2(0.499), edgeReach() / max(u.geometry.xy, vec2(1.0)));
  vec4 rect;
  switch (gl_VertexID / 6) {
    case 0: rect = vec4(0, 0, 1, inset.y); break;
    case 1: rect = vec4(0, 1.0 - inset.y, 1, 1); break;
    case 2: rect = vec4(0, inset.y, inset.x, 1.0 - inset.y); break;
    default: rect = vec4(1.0 - inset.x, inset.y, 1, 1.0 - inset.y); break;
  }
  vUV = mix(rect.xy, rect.zw, corners[gl_VertexID % 6]);
  gl_Position = vec4(vUV.x * 2.0 - 1.0, 1.0 - vUV.y * 2.0, 0.0, 1.0);
}
`;

export const glowFragment =
  uniforms +
  `
in vec2 vUV;
out vec4 outColor;
float saturate(float x) { return clamp(x, 0.0, 1.0); }
void main() {
    vec2 margins = min(vUV, vec2(1.0) - vUV) * u.geometry.xy;
    float dist = min(margins.x, margins.y);
    float phase = u.geometry.z * u.paint.w;
    vec2 p = 2.0 * vUV - 1.0;
    float angle = atan(p.y, p.x);
    float energetic = float(u.paint.y == 1.0);
    float minimal = float(u.paint.y == 2.0);
    float spread = u.paint.x * (0.21 + 0.53 * u.light.w + u.rhythm.x * 0.14);
    float bloom = exp2(-2.8 * dist / max(1.0, spread));
    float diffusion = exp2(-2.5 * dist / max(1.0, spread * 2.65));
    float falloff = 1.0 - smoothstep(0.65, 1.0, dist / edgeReach());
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
    vec3 col = mix(u.primary.rgb, u.secondary.rgb, mixAmount);
    col = mix(col, vec3(1), (0.075 * u.detail.x + 0.15 * ripples * ripple * u.detail.y) * bloom);
    float activity = saturate(u.light.x * 1.62 + u.rhythm.y * 0.38 + u.detail.z * (0.09 + 0.14 * energetic));
    float alpha = ((0.65+0.27*bass)*bloom + 0.31*diffusion + veil*(0.21+0.24*energetic+0.16*orbit)*(1.0-0.78*minimal) + ripple*u.detail.y*(0.16+0.92*ripples)*diffusion) * falloff * (0.20 + 0.80 * pool);
    alpha *= activity * u.light.z * u.light.y * (0.75 + 0.24 * energetic - 0.35 * minimal);
    alpha = saturate(alpha);
    outColor = vec4(col * alpha, alpha);
}
`;
