shader_type sky;

uniform sampler2D panorama : filter_linear, repeat_enable;
uniform vec3 to_sun;
uniform vec3 disk_radiance;
uniform float edge_cos;

void sky() {
    vec2 uv = vec2(0.5 + atan(EYEDIR.x, -EYEDIR.z) / TAU,
                   0.5 - asin(clamp(EYEDIR.y, -1.0, 1.0)) / PI);
    float edge = 0.5 / float(textureSize(panorama, 0).y);
    uv.y = clamp(uv.y, edge, 1.0 - edge);
    COLOR = texture(panorama, uv).rgb;
    // Keep the solar disk out of sky pre-filtering. The scene's
    // DirectionalLight3D contributes the direct reflection.
    if (!AT_CUBEMAP_PASS && dot(EYEDIR, to_sun) >= edge_cos) {
        COLOR += disk_radiance;
    }
}
