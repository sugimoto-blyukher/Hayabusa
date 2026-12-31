#version 450

layout(set = 0, binding = 0) uniform SceneUBO {
    mat4 viewProj;
    vec4 lightDir;     // xyz: normalized direction TOWARD light, w: intensity
    vec4 lightColor;   // rgb: directional color, a: lit flag (1.0=diffuse, 0.0=unlit)
    vec4 ambientColor; // rgb: ambient color, a: unused
} uScene;

layout(set = 0, binding = 1) uniform sampler2D uAlbedo;

layout(location = 0) in vec3 fragNormal;
layout(location = 1) in vec2 fragUv;
layout(location = 2) in vec4 fragBaseColor;
layout(location = 3) in float fragLitFactor;

layout(location = 0) out vec4 outColor;

void main() {
    vec4 texColor = texture(uAlbedo, fragUv) * fragBaseColor;
    vec3 n = normalize(fragNormal);
    vec3 l = normalize(uScene.lightDir.xyz);
    float ndotl = max(dot(n, l), 0.0) * uScene.lightDir.w;
    vec3 lit = uScene.ambientColor.rgb + uScene.lightColor.rgb * ndotl;
    float litFactor = clamp(uScene.lightColor.a * fragLitFactor, 0.0, 1.0);
    vec3 rgb = mix(texColor.rgb, texColor.rgb * lit, litFactor);
    outColor = vec4(rgb, texColor.a);
}
