#version 450

layout(location = 0) in vec3 inPos;
layout(location = 1) in vec3 inNormal;
layout(location = 2) in vec2 inUv;

layout(set = 0, binding = 0) uniform SceneUBO {
    mat4 viewProj;
    vec4 lightDir;     // xyz: normalized direction TOWARD light, w: intensity
    vec4 lightColor;   // rgb: directional color, a: lit flag (1.0=diffuse, 0.0=unlit)
    vec4 ambientColor; // rgb: ambient color, a: unused
} uScene;

layout(push_constant) uniform PushConstants {
    mat4 model;
    vec4 baseColor;
    vec4 materialParams; // x: lit_factor (1.0=diffuse, 0.0=unlit)
} pc;

layout(location = 0) out vec3 fragNormal;
layout(location = 1) out vec2 fragUv;
layout(location = 2) out vec4 fragBaseColor;
layout(location = 3) out float fragLitFactor;

void main() {
    gl_Position = uScene.viewProj * pc.model * vec4(inPos, 1.0);
    fragNormal = mat3(pc.model) * inNormal;
    fragUv = inUv;
    fragBaseColor = pc.baseColor;
    fragLitFactor = pc.materialParams.x;
}
