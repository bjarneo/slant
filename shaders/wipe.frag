#version 440

// The desktop preview in the panel. It shows two neighbouring themes with a
// skewed line between them. Both images move slower than the line does.

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float slant;
    float dpr;
    float progress;   // 0 shows only `before`, 1 shows only `after`.
    vec2 size;
    vec4 beforeRect;  // The scale in xy and the offset in zw.
    vec4 afterRect;
    vec4 beforeTint;
    vec4 afterTint;
    vec4 line;
    float border;
    float beforeMix;
    float afterMix;
};

layout(binding = 1) uniform sampler2D before;
layout(binding = 2) uniform sampler2D after;

void main() {
    vec2 p = qt_TexCoord0 * size;
    float toNormal = size.y / length(vec2(slant, size.y));
    float inner = size.x - slant;
    // The distance from the left edge, along a row.
    float along = p.x - slant * (1.0 - qt_TexCoord0.y);
    float left = along * toNormal;
    float right = (inner - along) * toNormal;
    float edge = min(min(left, right), min(p.y, size.y - p.y));
    float cover = clamp(edge * dpr + 0.5, 0.0, 1.0);

    // The dividing line starts past the right edge and ends past the left one.
    float divide = (along - mix(inner + border, -border, progress)) * toNormal;
    vec2 shift = vec2(0.22, 0.0);
    vec2 beforeUv = (qt_TexCoord0 + shift * progress) * beforeRect.xy + beforeRect.zw;
    vec2 afterUv = (qt_TexCoord0 - shift * (1.0 - progress)) * afterRect.xy + afterRect.zw;
    vec3 a = mix(beforeTint.rgb, texture(before, beforeUv).rgb, beforeMix);
    vec3 b = mix(afterTint.rgb, texture(after, afterUv).rgb, afterMix);
    vec3 color = mix(a, b, clamp(divide * dpr + 0.5, 0.0, 1.0));

    float onLine = clamp((border - min(edge, abs(divide))) * dpr + 0.5, 0.0, 1.0);
    color = mix(color, line.rgb, onLine);
    fragColor = vec4(color, 1.0) * (cover * qt_Opacity);
}
