shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;

// Input is linear integrated radiance and transmittance. Premultiplied
// blending computes C + T * background, including purely additive light.
uniform sampler2D volume_layer : filter_linear, repeat_disable;

void fragment() {
    vec4 ct = texture(volume_layer, UV);
    COLOR = vec4(ct.rgb, 1.0 - ct.a);
}
