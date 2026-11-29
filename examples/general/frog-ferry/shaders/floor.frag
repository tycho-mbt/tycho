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

// Distance to the nearest Voronoi cell wall (F2 - F1): small on the walls,
// large inside cells. Warping the input makes the web drift organically.
float voronoiEdge(vec2 p) {
    vec2 i = floor(p);
    vec2 f = fract(p);
    float f1 = 8.0;
    float f2 = 8.0;
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            vec2 g = vec2(float(x), float(y));
            vec2 o = vec2(hash21(i + g), hash21(i + g + 17.17));
            vec2 r = g + o - f;
            float d = dot(r, r);
            if (d < f1) {
                f2 = f1;
                f1 = d;
            } else if (d < f2) {
                f2 = d;
            }
        }
    }
    return sqrt(f2) - sqrt(f1);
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

    // Caustics: soft warped filaments (two domain-warped noise ridges) rather
    // than a periodic lattice, matching the reference's softFilaments style.
    float under = smoothstep(0.02, -0.30, vWorldPos.y);
    if (under > 0.0) {
        vec2 cp = vWorldPos.xz * 0.30 + vec2(t * 0.03, t * -0.02);
        vec2 w1 = vec2(vnoise(cp * 0.55 + t * 0.06), vnoise(cp * 0.55 + 7.7 - t * 0.05)) - 0.5;
        vec2 q1 = (cp + w1 * user.uCaustics.z) * user.uCaustics.x * 2.0;
        vec2 rot = vec2(cp.x * 0.84 + cp.y * 0.54, cp.x * -0.54 + cp.y * 0.84);
        vec2 q2 = (rot + w1 * 1.1) * user.uCaustics.y * 2.0;
        float e1 = voronoiEdge(q1 + vec2(t * 0.10, t * 0.07));
        float e2 = voronoiEdge(q2 + vec2(-t * 0.08, t * 0.09));
        float w = user.uCaustics.w;
        float fil = (1.0 - smoothstep(w * 0.4, w * 1.6, e1)) * 0.75 +
                    (1.0 - smoothstep(w * 0.4, w * 1.6, e2)) * 0.55;
        fil += (1.0 - smoothstep(w * 1.2, w * 3.0, e1)) * user.uCaustics2.x * 0.30;
        float depthFade = exp(-max(-vWorldPos.y, 0.0) * user.uCaustics2.z);
        float caust = clamp(fil * user.uCaustics2.w * depthFade * user.uTime.y, 0.0, 1.4);
        vec3 caustColor = mix(user.uSunColor.rgb, vec3(0.55, 1.0, 0.98), 0.35);
        col += caustColor * caust * 0.45 * under;
    }

    // Underwater absorption tint on the sand itself: deeper = darker teal.
    float submerged = smoothstep(0.02, -1.55, vWorldPos.y);
    float deepness = smoothstep(-0.6, -3.2, vWorldPos.y);
    vec3 absorbed = col * user.uWaterTint.rgb * mix(vec3(1.0), vec3(0.45, 0.75, 0.80), deepness);
    col = mix(col, absorbed, submerged * 0.75);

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