#version 450
// Frog Ferry pond floor — fragment stage.
// Baked sand/grass/rock albedo, analytic sun + hemisphere lighting animated
// caustic filaments, sun-projected boat/pad shadows and distance fog.

layout(location = 0) in vec3 vWorldPos;
layout(location = 1) in vec3 vNormal;
layout(location = 2) in vec2 vUV;
layout(location = 0) out vec4 outColor;

layout(binding = 0) uniform FrameUBO {
    mat4 viewProj;
    mat4 lightVP0;
    mat4 lightVP1;
    vec4 camPos;
    vec4 params;
    vec4 cascade;
    vec4 fogColor;
    vec4 fogParams;
} frame;

layout(binding = 2) uniform UserUBO {
    vec4 uTime;       // x time, y caustics intensity, z day progress, w 0
    vec4 uSunDir;     // xyz sun direction
    vec4 uSunColor;   // rgb sun colour, w intensity
    vec4 uHemiSky;    // rgb sky colour, w intensity
    vec4 uHemiGround; // rgb ground bounce
    vec4 uBoatXZ;     // xy boat position, zw boat forward
    vec4 uCaustics;   // scale1, scale2, warp, filament width
    vec4 uCaustics2;  // soft glow, patch min, deep fade, floor strength
    vec4 uWaterTint;  // rgb underwater absorption tint
    vec4 uFog;        // near, far, mode, 0
    vec4 uFogColor;
} user;

layout(binding = 3) uniform sampler2D uAlbedo;
layout(binding = 4) uniform sampler2D uPondMap;

const float WORLD_SIZE = 120.0;
const float SCALE = 1.52;
const float HALF_LEN = 1.76 * SCALE;

float hash21(vec2 p) {
    p = fract(p * vec2(127.1, 311.7));
    p += dot(p, p + 34.23);
    return fract(p.x * p.y);
}

float vnoise(vec2 p) {
    vec2 i = floor(p);
    vec2 f = fract(p);
    vec2 u = f * f * (3.0 - 2.0 * f);
    float a = hash21(i);
    float b = hash21(i + vec2(1.0, 0.0));
    float c = hash21(i + vec2(0.0, 1.0));
    float d = hash21(i + vec2(1.0, 1.0));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// Classic animated caustic web (three iterations is plenty at pond scale).
float causticWeb(vec2 p, float t) {
    vec2 i = p;
    float c = 0.0;
    float inten = 0.005;
    for (int n = 0; n < 3; n++) {
        float tt = t * (1.0 - (3.5 / float(n + 1)));
        i = p + vec2(cos(tt - i.x) + sin(tt + i.y), sin(tt - i.y) + cos(tt + i.x));
        c += 1.0 / length(vec2(p.x / (sin(i.x + tt) / inten), p.y / (cos(i.y + tt) / inten)));
    }
    c /= 3.0;
    c = 1.17 - pow(c, 1.4);
    return pow(abs(c), 8.0);
}

void main() {
    float t = user.uTime.x;
    vec3 albedo = texture(uAlbedo, vUV).rgb;
    vec3 N = normalize(vNormal);
    vec3 sDir = normalize(user.uSunDir.xyz);

    // Sun-projected shadows: lift the floor point to the water plane along the
    // sun ray, then test the lily-pad mask and the boat footprint there.
    float padShad = 0.0;
    float boatShad = 0.0;
    if (vWorldPos.y < 0.05) {
        float lift = (0.0 - vWorldPos.y) / max(sDir.y, 0.30);
        vec2 shWp = vWorldPos.xz + sDir.xz * lift;
        vec2 shUv = clamp(shWp / WORLD_SIZE + 0.5, vec2(0.001), vec2(0.999));
        padShad = texture(uPondMap, shUv).b;
        vec2 toBoat = shWp - user.uBoatXZ.xy;
        vec2 boatFwd = normalize(user.uBoatXZ.zw + vec2(1e-5, 0.0));
        vec2 boatRight = vec2(boatFwd.y, -boatFwd.x);
        float lx = dot(toBoat, boatRight);
        float lz = dot(toBoat, boatFwd);
        float bSpread = 1.0 + max(-vWorldPos.y, 0.0) * 0.22;
        vec2 bNorm = vec2(lx / (bSpread * 1.08 * SCALE), lz / (bSpread * 1.94 * SCALE));
        boatShad = exp(-dot(bNorm, bNorm) * 1.35);
    }
    float shadow = clamp(max(padShad * 0.72, boatShad * 0.85), 0.0, 1.0);

    float sunDiff = max(dot(N, sDir), 0.0);
    float hemi = 0.5 + 0.5 * N.y;
    vec3 ambient = mix(user.uHemiGround.rgb, user.uHemiSky.rgb, hemi) * user.uHemiSky.w;
    vec3 direct = user.uSunColor.rgb * user.uSunColor.w * sunDiff;
    vec3 light = ambient + direct * (1.0 - shadow);

    vec3 col = albedo * light;

    // Caustics: bright filaments dancing on the submerged sand.
    float under = smoothstep(0.02, -0.30, vWorldPos.y);
    if (under > 0.0) {
        vec2 cp = vWorldPos.xz * 0.12 + vec2(t * 0.02, t * -0.015);
        float c1 = causticWeb(cp * user.uCaustics.x * 3.2, t * 0.55);
        float c2 = causticWeb(cp * user.uCaustics.y * 3.6 + 17.3, t * 0.47);
        float caust = max(c1, c2);
        float depthFade = exp(-max(-vWorldPos.y, 0.0) * user.uCaustics2.z);
        caust = clamp(caust * user.uCaustics2.w * depthFade * user.uTime.y, 0.0, 1.6);
        vec3 caustColor = mix(user.uSunColor.rgb, vec3(0.55, 1.0, 0.98), 0.35);
        col += caustColor * caust * 0.34 * under;
    }

    // Underwater absorption tint on the sand itself.
    float submerged = smoothstep(0.02, -1.55, vWorldPos.y);
    col = mix(col, col * user.uWaterTint.rgb, submerged * 0.55);

    // Distance fog (custom shaders own their own fog).
    float dist = length(vWorldPos - frame.camPos.xyz);
    float fogAmt = 0.0;
    if (user.uFog.z > 1.5) {
        fogAmt = 1.0 - exp(-pow(dist * user.uFog.z, 2.0));
    } else if (user.uFog.z > 0.5) {
        fogAmt = smoothstep(user.uFog.x, user.uFog.y, dist);
    }
    col = mix(col, user.uFogColor.rgb, clamp(fogAmt, 0.0, 1.0));

    outColor = vec4(col, 1.0);
}