#version 450
// Reference custom-shader fragment stage: a flat HDR colour from the user
// uniform block at binding 2. User textures would occupy bindings 3+.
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
    vec4 color;
} user;

layout(location = 0) in vec3 vWorldPos;
layout(location = 0) out vec4 outColor;

void main() {
    outColor = user.color;
}