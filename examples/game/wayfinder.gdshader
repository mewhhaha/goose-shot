// Optional Godot material_overlay pass. Keep the GLB albedo, normal and
// packed metallic/roughness maps in the existing StandardMaterial3D.
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_back;

uniform vec3 rim_tint = vec3(0.17, 1.28, 1.74);
uniform float width : hint_range(0.0, 1.0) = 0.87;

void fragment() {
    float edge = 1.0 - clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
    ALBEDO = rim_tint * pow(edge, 0.82 + 6.0 * (1.0 - width));
    ALPHA = 1.0;
}
