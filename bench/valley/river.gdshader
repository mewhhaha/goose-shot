shader_type spatial;
render_mode cull_disabled;

uniform float elapsed = 0.0;

void fragment() {
    float x = UV.x * 36.0;
    float t = UV.y * 8.0 - elapsed * 1.6;
    float wave = sin(t + 1.1 * cos(x * 0.7 + t * 0.31)) + 0.4 * cos(x + t * 1.8);
    float edge = smoothstep(0.23, 0.5, abs(UV.x - 0.5));
    float foam = smoothstep(0.84, 1.36, wave) * (0.12 + 0.7 * edge);
    vec3 current = mix(vec3(0.028, 0.16, 0.19), vec3(0.13, 0.34, 0.32), edge);
    ALBEDO = current + vec3(0.42, 0.53, 0.48) * foam;
    EMISSION = vec3(0.008, 0.047, 0.052);
    ROUGHNESS = 0.18 + edge * 0.17;
    vec3 ripple = vec3(cos(t + x * 0.8), 0.0, wave);
    NORMAL = normalize(NORMAL + (VIEW_MATRIX * vec4(ripple * 0.082, 0.0)).xyz);
}
