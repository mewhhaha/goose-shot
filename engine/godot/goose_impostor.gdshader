shader_type spatial;
render_mode cull_disabled, diffuse_lambert, specular_disabled;

// The PNG layers have no automatic mip chain. Fetch neighbors explicitly
// so invisible texels never contribute RGB, normals or depth.
uniform sampler2D color_map : source_color, filter_nearest, repeat_disable;
uniform sampler2D normal_map : filter_nearest, repeat_disable;
uniform sampler2D depth_map : filter_nearest, repeat_disable;
uniform bool use_depth;
uniform bool relight;
uniform vec2 depth_range;
uniform vec3 bounds;
uniform vec2 pivot_uv;
uniform float span;
uniform mat3 facing;
uniform mat3 normal_to_world;
uniform vec4 weights;
uniform vec4 rects[4];
uniform vec3 source_right[4];
uniform vec3 source_up[4];
// xyz is the direction from the pivot to the camera. w is axial distance.
uniform vec4 source_eye[4];

vec2 project_view(vec3 p, int i) {
    return pivot_uv + vec2(dot(p, source_right[i]), -dot(p, source_up[i])) / span;
}

float decode_z(vec2 rg) {
    float z = dot(rg, vec2(65280.0,255.0))/65535.0;
    return mix(depth_range.x,depth_range.y,z);
}

ivec2 cell_pixel(vec2 uv, vec4 cell) {
    return ivec2(cell.xy + clamp(floor(uv*cell.zw),vec2(0.0),cell.zw-1.0));
}

// Solve for the signed displacement along the current viewing ray. Each
// fetched depth describes a parallel plane in its source camera basis.
bool reproject(int i, vec3 plane, float seed, out vec2 uv, out float travel) {
    vec4 eye = source_eye[i];
    float cosine = dot(eye.xyz,facing[2]);
    if (cosine < 0.05) { return false; }
    float origin = eye.w-dot(plane,eye.xyz);
    travel = seed;
    for (int step_i = 0; step_i < 4; step_i++) {
        uv = project_view(plane + facing[2]*travel, i);
        vec4 sample_z = texelFetch(depth_map,cell_pixel(uv,rects[i]),0);
        if (sample_z.a == 0.0) {
            // Search toward the camera if the first plane missed the
            // silhouette. A miss after correction is a disocclusion.
            if (step_i != 0) { return false; }
            travel = seed+0.12*span;
        } else {
            float next_z = (origin-decode_z(sample_z.rg))/cosine;
            float delta = abs(next_z-travel);
            travel = next_z;
            if (delta < 0.5*span/rects[i].z) { break; }
        }
    }
    uv = project_view(plane+facing[2]*travel, i);
    return all(greaterThanEqual(uv, vec2(0.0))) && all(lessThanEqual(uv, vec2(1.0)));
}

vec4 read_view(int i, vec2 uv, vec3 plane, float travel, out vec3 n) {
    vec4 cell = rects[i];
    vec2 p = uv*cell.zw-0.5;
    vec2 f = fract(p);
    vec4 result = vec4(0.0);
    n = vec3(0.0);
    float expected = source_eye[i].w-dot(plane+facing[2]*travel,source_eye[i].xyz);
    for (int tap = 0; tap < 4; tap++) {
        vec2 shift = vec2(float(tap%2),float(tap/2));
        vec2 weights_xy = mix(1.0-f,f,shift);
        ivec2 q = ivec2(cell.xy + clamp(floor(p)+shift,vec2(0.0),cell.zw-1.0));
        vec4 c = texelFetch(color_map,q,0);
        float w = c.a*weights_xy.x*weights_xy.y;
        if (w == 0.0) { continue; }
        if (use_depth) {
            float z = decode_z(texelFetch(depth_map,q,0).rg);
            if (abs(z-expected) > max(0.022,2.25/cell.z)*span) { continue; }
            n += (texelFetch(normal_map,q,0).xyz*2.0-1.0)*w;
        }
        result += vec4(c.rgb,1.0)*w;
    }
    return result;
}

void fragment() {
    vec2 local = (UV-pivot_uv)*span;
    vec3 plane = facing[0]*local.x-facing[1]*local.y;
    float seed = 0.0;
    if (use_depth) {
        // Trim empty corners of the square and begin near the middle
        // of a prop with a pivot on the ground.
        vec3 center = vec3(0.0,0.5*(bounds.x+bounds.y),0.0);
        vec3 radius = vec3(bounds.z,0.5*(bounds.y-bounds.x),bounds.z)+span/rects[0].z;
        if (abs(dot(plane-center,facing[0])) > dot(radius,abs(facing[0])) ||
            abs(dot(plane-center,facing[1])) > dot(radius,abs(facing[1]))) { discard; }
        seed = dot(center,facing[2]);
    }
    vec4 samples[4];
    vec3 normals[4];
    float distances[4];
    float nearest = -1.e20;
    float coverage = 0.0;
    for (int i = 0; i < 4; i++) {
        samples[i] = vec4(0.0);
        normals[i] = vec3(0.0);
        distances[i] = 0.0;
        if (weights[i] <= 0.00001) { continue; }
        vec2 uv = UV;
        float z = 0.0;
        if (use_depth) {
            if (!reproject(i,plane,seed,uv,z)) { continue; }
        }
        vec3 n;
        vec4 c = read_view(i,uv,plane,z,n);
        samples[i] = c * weights[i];
        normals[i] = n * weights[i];
        distances[i] = z;
        coverage += samples[i].a;
        if (samples[i].a > 0.04) { nearest = max(nearest,z); }
    }
    // One silhouette test after the blend avoids multiple alpha edges.
    // When the camera sits on a known view, use its 50% contour. Between
    // captures, a surface may be hidden in some neighbors. Give the
    // remaining depth-consistent samples more weight at those transitions.
    float dominant = max(max(weights.x,weights.y),max(weights.z,weights.w));
    float threshold = use_depth ? mix(0.26,0.5,smoothstep(0.55,0.95,dominant)) : 0.5;
    if (coverage < threshold) { discard; }
    vec4 mixed = vec4(0.0);
    vec3 normal_sum = vec3(0.0);
    float travel = 0.0;
    for (int i = 0; i < 4; i++) {
        if (use_depth && distances[i] < nearest-0.07*span) { continue; }
        mixed += samples[i];
        normal_sum += normals[i];
        travel += distances[i]*samples[i].a;
    }
    if (mixed.a < 0.001) { discard; }
    vec3 color = mixed.rgb / mixed.a;
    DEPTH = FRAGCOORD.z;
    if (use_depth) {
        vec3 n = dot(normal_sum,normal_sum) > 0.000001 ? normal_sum : facing[2];
        NORMAL = normalize(mat3(VIEW_MATRIX)*normal_to_world*n);
        // Restore the front surface in the depth buffer. Godot's
        // Compatibility renderer uses the OpenGL [-1,1] clip range.
        vec3 shift = (VIEW_MATRIX*MODEL_MATRIX*vec4(0.0,0.0,travel/mixed.a,0.0)).xyz;
        vec4 clip = PROJECTION_MATRIX*vec4(VERTEX+shift,1.0);
        float z = clip.z/clip.w;
        DEPTH = clamp(CLIP_SPACE_FAR == -1.0 ? 0.5*z+0.5 : z,0.0,1.0);
    }
    ALBEDO = relight ? color : vec3(0.0);
    EMISSION = relight ? vec3(0.0) : color;
    ROUGHNESS = 1.0;
    SPECULAR = 0.0;
}
