shader_type spatial;
render_mode cull_disabled;

uniform sampler2D pose_positions : filter_nearest, repeat_disable;
uniform sampler2D pose_normals : filter_nearest, repeat_disable;
uniform int texture_width;
uniform int vertex_count;
uniform int frame_a;
uniform int frame_b;
uniform float frame_weight;
uniform vec4 base_color : source_color = vec4(0.82, 0.19, 0.075, 1.0);
uniform float surface_roughness : hint_range(0.0, 1.0) = 0.48;

ivec2 location(int frame, int vertex_id) {
    int linear_index = frame * vertex_count + vertex_id;
    return ivec2(linear_index % texture_width, linear_index / texture_width);
}

void vertex() {
    ivec2 a = location(frame_a, VERTEX_ID);
    ivec2 b = location(frame_b, VERTEX_ID);
    VERTEX = mix(texelFetch(pose_positions, a, 0).xyz,
                 texelFetch(pose_positions, b, 0).xyz, frame_weight);
    vec3 n = texelFetch(pose_normals, a, 0).xyz;
    vec3 blended = mix(n, texelFetch(pose_normals, b, 0).xyz, frame_weight);
    NORMAL = dot(blended, blended) > 1e-12 ? normalize(blended) : n;
}

void fragment() {
    ALBEDO = base_color.rgb;
    ROUGHNESS = surface_roughness;
}
