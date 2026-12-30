shader_type spatial;
render_mode cull_disabled;

// Raw linear images share one sheet. Each slot contains an integer
// origin and extent in pixels, excluding neighboring rows.
uniform sampler2D gs_sheet : filter_linear, repeat_disable;
uniform vec3 gs_color;
uniform vec3 gs_emission;
uniform vec2 gs_finish;
uniform vec4 gs_color_rect;
uniform vec4 gs_emission_rect;
uniform vec4 gs_orm_rect;
uniform int gs_count;
uniform vec4 gs_marks[96]; // 8 layers with 12 vec4s each
uniform int gs_preview : hint_range(0,5) = 0;
varying vec3 gs_point;
varying vec3 gs_normal;

void vertex() {
    gs_point = VERTEX;
    gs_normal = NORMAL;
}

vec4 image_value(vec4 rect, vec2 uv) {
    vec2 p = clamp(uv * rect.zw, vec2(0.5), rect.zw - vec2(0.5));
    return texture(gs_sheet,(rect.xy + p)/vec2(textureSize(gs_sheet,0)));
}

// Ordinary material images wrap on both axes at each texel center.
// Projector masks clamp instead. A shared atlas must support both.
vec3 tiled(vec4 rect, vec2 uv) {
    vec2 p = fract(uv)*rect.zw - vec2(0.5);
    vec2 q = floor(p);
    vec2 f = fract(p);
    vec2 a = rect.xy + mod(q,rect.zw);
    vec2 b = rect.xy + mod(q+vec2(1.0),rect.zw);
    vec3 lo = mix(texelFetch(gs_sheet,ivec2(a),0).rgb,texelFetch(gs_sheet,ivec2(vec2(b.x,a.y)),0).rgb,f.x);
    vec3 hi = mix(texelFetch(gs_sheet,ivec2(vec2(a.x,b.y)),0).rgb,texelFetch(gs_sheet,ivec2(b),0).rgb,f.x);
    return mix(lo,hi,f.y);
}

vec3 encode_color(vec3 c) {
    return mix(12.92*c,1.055*pow(max(c,vec3(0.0)),vec3(1.0/2.4))-0.055,step(vec3(0.0031308),c));
}

void fragment() {
    vec3 pigment = gs_color*tiled(gs_color_rect,UV);
    vec3 glow = gs_emission*tiled(gs_emission_rect,UV);
    vec2 finish = gs_finish*tiled(gs_orm_rect,UV).gb;
    // With two-sided rasterization a reflection reverses winding.
    // Recover the authored side and undo the automatic normal flip.
    float parity = sign(determinant(mat3(MODEL_MATRIX)));
    bool front = FRONT_FACING != (parity<0.0);
    vec3 n = normalize(NORMAL)*parity;
    vec3 face = normalize(cross(dFdx(gs_point),dFdy(gs_point)));
    if (dot(face,gs_normal)<0.0) { face = -face; }
    for (int i=0; i<gs_count && front; i++) {
        int k = i*12;
        vec4 anchor = gs_marks[k];
        vec4 axis = gs_marks[k+1];
        vec4 right = gs_marks[k+2];
        vec4 extent = gs_marks[k+3];
        vec3 delta = gs_point-anchor.xyz;
        float depth = dot(delta,axis.xyz);
        float cosine = dot(face,axis.xyz);
        float reach = max(extent.z,extent.w);
        float eps = min(0.0001*reach,0.000002*max(reach,max(extent.x,extent.y)));
        if (depth < -extent.z-eps || depth > extent.w+eps || cosine<=0.0 || cosine+1e-6<axis.w) { continue; }
        vec2 uv = vec2(0.5)+vec2(dot(delta,right.xyz),-dot(delta,cross(axis.xyz,right.xyz)))/extent.xy;
        float edge = min(min(uv.x,uv.y),min(1.0-uv.x,1.0-uv.y));
        if (edge < -0.000002) { continue; }
        float opacity = anchor.w*dot(image_value(gs_marks[k+8],uv),gs_marks[k+11]);
        if (right.w>0.0) { opacity *= smoothstep(0.0,right.w,edge); }
        if (opacity<=0.0) { continue; }
        vec4 tint = gs_marks[k+4];
        vec4 surface = gs_marks[k+5];
        vec4 light_color = gs_marks[k+6];
        vec4 detail = gs_marks[k+7];
        pigment = mix(pigment,tint.xyz*image_value(gs_marks[k+9],uv).rgb,opacity*tint.w);
        finish = mix(finish,surface.xz,surface.yw*opacity);
        glow = mix(glow,light_color.xyz,light_color.w*opacity);
        if (detail.w>0.0) {
            vec4 box = gs_marks[k+10];
            vec3 slope = box.z==0.0 ? detail.xyz : image_value(box,uv).rgb*2.0-1.0;
            vec3 t = mat3(VIEW_MATRIX)*mat3(MODEL_MATRIX)*right.xyz;
            t -= n*dot(t,n);
            if (slope.z>0.0 && dot(t,t)>1e-12) {
                t = normalize(t);
                vec3 b = cross(t,n)*parity;
                vec3 local = mix(vec3(0.0,0.0,1.0),normalize(slope),opacity*detail.w);
                vec3 mapped = normalize(mat3(t,b,n)*local);
                if (dot(mapped,VIEW)>0.0) { n = mapped; }
            }
        }
    }
    NORMAL = n;
    ALBEDO = OUTPUT_IS_SRGB ? encode_color(pigment) : pigment;
    EMISSION = OUTPUT_IS_SRGB ? encode_color(glow) : glow;
    ROUGHNESS = finish.x;
    METALLIC = finish.y;
    if (gs_preview!=0) {
        vec3 debug_color = pigment;
        if (gs_preview==2) { debug_color = vec3(finish.x); }
        if (gs_preview==3) { debug_color = vec3(finish.y); }
        if (gs_preview==4) { debug_color = mat3(INV_VIEW_MATRIX)*n*0.5+0.5; }
        if (gs_preview==5) { debug_color = glow; }
        ALBEDO = vec3(0.0);
        METALLIC = 0.0;
        SPECULAR = 0.0;
        EMISSION = OUTPUT_IS_SRGB ? encode_color(debug_color) : debug_color;
    }
}
