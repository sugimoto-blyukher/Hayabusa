#version 450

layout(location = 0) in vec2 inPos;
layout(location = 1) in vec2 inUv;
layout(location = 2) in vec4 inColor;

layout(push_constant) uniform PushConstants {
    mat4 ortho;
} pc;

layout(location = 0) out vec2 fragUv;
layout(location = 1) out vec4 fragColor;

void main() {
    gl_Position = pc.ortho * vec4(inPos, 0.0, 1.0);
    fragUv = inUv;
    fragColor = inColor;
}
