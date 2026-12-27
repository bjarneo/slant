#version 440

// One slice of the deck: a parallelogram that shows part of a wallpaper.
// The skewed edges are cut here, so a slice needs no mask and no layer.

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float slant;      // How far the top edge leans to the right.
    float dpr;
    float light;      // 1 for the selected slice, less for the others.
    vec2 size;
    vec2 uvScale;
    vec2 uvOffset;
    vec4 tint;        // What shows through a dimmed or unloaded image.
    float lowMix;
    float highMix;
};

layout(binding = 1) uniform sampler2D low;
layout(binding = 2) uniform sampler2D high;

void main() {
    vec2 p = qt_TexCoord0 * size;
    float toNormal = size.y / length(vec2(slant, size.y));
    float left = (p.x - slant * (1.0 - qt_TexCoord0.y)) * toNormal;
    float right = (size.x - slant * qt_TexCoord0.y - p.x) * toNormal;
    float cover = clamp(min(left, right) * dpr + 0.5, 0.0, 1.0);

    // Past its edge the image mirrors. Only a slice in motion gets there.
    vec2 uv = qt_TexCoord0 * uvScale + uvOffset;
    uv.x = 1.0 - abs(1.0 - abs(uv.x));
    vec3 image = mix(texture(low, uv).rgb, texture(high, uv).rgb, highMix);
    vec3 color = mix(tint.rgb, image, light * max(lowMix, highMix));
    fragColor = vec4(color, 1.0) * (cover * qt_Opacity);
}
