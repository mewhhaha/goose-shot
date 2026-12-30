shader_type spatial;
render_mode cull_disabled;

// All four CUSTOM channels must be available as RGBA float attributes.
// The bend leaves COLOR, UV, UV2 and material texture channels untouched.
uniform vec2 wind_direction;
uniform vec2 wind_origin;
uniform float wind_phase;
uniform float wind_speed;
uniform float wind_width;
uniform float wind_strength;
uniform float wind_turbulence;
uniform float wind_period;
uniform float wind_time;
uniform float wind_response = 1.0;

uniform vec4 base_color : source_color = vec4(1.0);
uniform sampler2D base_map : source_color, hint_default_white;
uniform bool painted;
uniform float cutoff;
uniform float surface_roughness = 1.0;
uniform float surface_metallic = 0.0;
uniform sampler2D rough_map : hint_default_white;
uniform sampler2D metal_map : hint_default_white;
uniform sampler2D occlusion : hint_default_white;
uniform bool occlusion_uv2;
uniform sampler2D normal_map : hint_normal;
uniform float normal_depth;
uniform vec2 tile_scale = vec2(1.0);
uniform vec2 tile_offset;

vec3 wind_rotate(vec3 p, vec3 axis, float turn) {
    float c = cos(turn);
    return p*c + cross(axis,p)*sin(turn) + axis*dot(axis,p)*(1.0-c);
}

void wind_hinge(inout vec3 p, inout vec3 n, inout vec3 tangent, inout vec3 binormal,
                vec4 socket, vec3 axis, float amplitude) {
    if (socket.w != 0.0) {
        float turn = socket.w * amplitude;
        p = socket.xyz + wind_rotate(p-socket.xyz,axis,turn);
        n = wind_rotate(n,axis,turn);
        tangent = wind_rotate(tangent,axis,turn);
        binormal = wind_rotate(binormal,axis,turn);
    }
}

void vertex() {
    vec2 p = MODEL_MATRIX[3].xz - wind_origin;
    vec2 side = vec2(-wind_direction.y,wind_direction.x);
    float t = wind_time;
    if (wind_period > 0.0) { t = mod(t,wind_period); }
    float front = dot(p,wind_direction)-wind_speed*t;
    if (wind_period > 0.0) {
        float span = wind_speed*wind_period;
        front -= floor(front/span+0.5)*span;
    }
    float u = front/wind_width;
    if (abs(u) < 1.0 && wind_strength*wind_response > 0.0) {
        float wave = dot(p,side)*1.73+front*2.37+wind_phase;
        vec2 dir = normalize(wind_direction+side*wind_turbulence*sin(wave));
        vec3 axis = normalize(transpose(mat3(MODEL_MATRIX))*vec3(dir.y,0.0,-dir.x));
        float amp = wind_strength*wind_response*(1.0-u*u)*(1.0-u*u);
        float rate = wind_period > 0.0 ? 43.982297/wind_period : 8.0;
        vec4 tip = CUSTOM3;
        if (tip.w != 0.0) { tip.w = 1.1*sin(tip.w+wind_phase+t*rate); }
        wind_hinge(VERTEX,NORMAL,TANGENT,BINORMAL,tip,axis,amp);
        wind_hinge(VERTEX,NORMAL,TANGENT,BINORMAL,CUSTOM2,axis,amp);
        wind_hinge(VERTEX,NORMAL,TANGENT,BINORMAL,CUSTOM1,axis,amp);
        wind_hinge(VERTEX,NORMAL,TANGENT,BINORMAL,CUSTOM0,axis,amp);
    }
    UV = UV*tile_scale+tile_offset;
}

void fragment() {
    vec4 albedo = base_color*texture(base_map,UV);
    if (painted) { albedo *= COLOR; }
    if (albedo.a < cutoff) { discard; }
    ALBEDO = albedo.rgb;
    ROUGHNESS = surface_roughness*texture(rough_map,UV).g;
    METALLIC = surface_metallic*texture(metal_map,UV).b;
    AO = texture(occlusion,occlusion_uv2 ? UV2 : UV).r;
    if (normal_depth > 0.0) {
        NORMAL_MAP = texture(normal_map,UV).rgb;
        NORMAL_MAP_DEPTH = normal_depth;
    }
}
