#version 450
// Reference custom-shader vertex stage (see 3d/custom.mbt for the contract):
// shared 48-byte P3/N3/UV2/T4 layout, FrameUBO at binding 0, object records
// at binding 1 indexed by gl_InstanceIndex (firstInstance carries the base).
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

layout(location = 0) out vec3 vWorldPos;

void main() {
    ObjectGpu o = objects[gl_InstanceIndex];
    vec4 wp = o.model * vec4(inPos, 1.0);
    vWorldPos = wp.xyz;
    gl_Position = frame.viewProj * wp;
}