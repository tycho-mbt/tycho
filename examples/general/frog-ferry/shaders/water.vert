#version 450
// Frog Ferry water surface — vertex stage.
// Gentle swell + ripple-heightfield lift, attenuated near the shoreline so the
// mesh never pokes through the beach.

layout(location = 0) in vec3 inPos;
layout(location = 1) in vec3 inNormal;
layout(location = 2) in vec2 inUV;
layout(location = 3) in vec4 inTangent;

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

struct ObjectGpu {
    mat4 model;
    mat4 normalMat;
    vec4 bounds;
    vec4 extra;
    vec4 tint;
};
layout(std430, binding = 1) readonly buffer ObjectBuf { ObjectGpu objects[]; };

layout(binding = 2) uniform UserUBO {
    vec4 uTime;
    vec4 uBoatXZ;
    vec4 uSunDir;
    vec4 uShallow;
    vec4 uMid;
    vec4 uDeep;
    vec4 uShallowK;
    vec4 uMidK;
    vec4 uDeepK;
    vec4 uSkyGlint;
    vec4 uFoam;
    vec4 uWake;
    vec4 uPadTint;
    vec4 uBoatTint;
    vec4 uPadContact;
    vec4 uDepth;
    vec4 uAlpha;
    vec4 uMisc;
    vec4 uSheen;
} user;

layout(binding = 3) uniform sampler2D uPondMap;
layout(binding = 4) uniform sampler2D uRipples;

layout(location = 0) out vec3 vWorldPos;
layout(location = 1) out vec3 vNormal;
layout(location = 2) out float vWaveHeight;

void main() {
    ObjectGpu o = objects[gl_InstanceIndex];
    vec4 wp = o.model * vec4(inPos, 1.0);

    float t = user.uTime.x;
    vec2 pondUv = clamp(wp.xz / 120.0 + 0.5, vec2(0.001), vec2(0.999));
    float floorY = textureLod(uPondMap, pondUv, 0.0).r;
    float depth = max(0.0, wp.y - floorY);
    float shoreAtten = smoothstep(0.05, 0.85, depth);

    float w1 = sin(wp.x * 0.42 + wp.z * 0.28 + t * 1.35) * 0.016;
    float w2 = cos(wp.x * 0.31 - wp.z * 0.49 + t * 1.05) * 0.012;
    float w3 = sin((wp.x + wp.z) * 0.85 - t * 1.9) * 0.005;
    float wave = (w1 + w2 + w3) * shoreAtten;

    vec2 rippleUv = wp.xz / 104.0 + 0.5;
    float inBounds = step(0.01, rippleUv.x) * step(rippleUv.x, 0.99) *
                     step(0.01, rippleUv.y) * step(rippleUv.y, 0.99);
    float rippleH = textureLod(uRipples, clamp(rippleUv, vec2(0.001), vec2(0.999)), 0.0).r * inBounds;

    float lift = wave + rippleH * 0.052 * shoreAtten;
    wp.y += lift;

    vWorldPos = wp.xyz;
    vNormal = mat3(o.normalMat) * inNormal;
    vWaveHeight = lift;
    gl_Position = frame.viewProj * wp;
}