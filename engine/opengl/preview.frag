#version 430 core
layout(location = 0) out vec4 result;

in vec3 smoothNormal, tint;
in vec2 firstUV, secondUV;
in float axial;
uniform vec3 eye, rightAxis, upAxis, forward;
uniform vec3 lightPosition, intensity, lens;
uniform vec2 resolution;
uniform bool parallel;
uniform ivec4 grid; // size, planar flag, blocker count, ordinary candidate count
uniform int wide;
uniform vec4 gridTransform;

layout(std430, binding = 0) readonly buffer Faces { vec4 face[]; };
layout(std430, binding = 1) readonly buffer Materials { vec4 materials[]; };
layout(std430, binding = 2) readonly buffer Pixels { float texels[]; };
layout(std430, binding = 3) readonly buffer Bins { uint bins[]; };
layout(std430, binding = 4) readonly buffer Candidates { int candidates[]; };
layout(std430, binding = 5) readonly buffer Blockers { uint blockers[]; };
layout(std430, binding = 6) readonly buffer Energy { vec2 knots[]; };

vec3 texel(int i) {
    return vec3(texels[3*i], texels[3*i+1], texels[3*i+2]);
}

vec2 transformUV(vec2 uv, vec4 scaleOffset, vec2 rotation) {
    vec2 q = uv * scaleOffset.xy;
    return mat2(rotation, vec2(-rotation.y, rotation.x)) * q + scaleOffset.zw;
}

// Wrap both axes. Coordinates are measured from the top left of each
// image, with the center of the first texel half a texel from the edge.
vec3 sampleMap(vec4 image, vec2 a, vec2 b) {
    if (image.y == 0.0) return vec3(1);
    vec2 p = fract(image.w == 0.0 ? a : b) * image.yz - 0.5;
    ivec2 size = ivec2(image.yz);
    ivec2 lo = (ivec2(floor(p)) + size) % size;
    ivec2 hi = (lo + 1) % size;
    int y0 = int(image.x) + lo.y * size.x;
    int y1 = int(image.x) + hi.y * size.x;
    vec2 t = fract(p);
    return mix(mix(texel(y0+lo.x), texel(y0+hi.x), t.x),
               mix(texel(y1+lo.x), texel(y1+hi.x), t.x), t.y);
}

vec3 column(int at) {
    return uintBitsToFloat(uvec3(blockers[at], blockers[at+1], blockers[at+2]));
}

// The Goose point-light grid provides conservative candidate lists.
// Intersect the actual shadow segment in the receiver's fragment.
bool covers(int index, vec3 delta) {
    int b = 10 * candidates[index];
    if (blockers[b] == uint(gl_PrimitiveID)) return false;
    float z = dot(column(b+1), delta);
    if (z <= 1.000001) return false;
    float x = dot(column(b+4), delta);
    if (x < 0.0) return false;
    float y = dot(column(b+7), delta);
    return y >= 0.0 && x + y <= z;
}

bool blocked(vec3 d) {
    if (grid.z == 0) return false;
    int n = grid.x;
    int cell;
    if (grid.y != 0) {
        vec2 p = d.xz * (1.0 / d.y) * gridTransform.xy + gridTransform.zw;
        if (min(p.x,p.y) < 0.0 || max(p.x,p.y) >= n) return false;
        cell = int(p.x) + n * int(p.y);
        if (abs(d.y) > uintBitsToFloat(bins[3*cell+2])) return true;
    } else {
        vec2 v = d.xz / max(vec2(1e-30), abs(d.y) + abs(d.xz));
        ivec2 p = clamp(ivec2(0.5 * n * (1.0 + v)), ivec2(0), ivec2(n-1));
        cell = p.x + n * p.y + (d.y < 0.0 ? n*n : 0);
    }
    int end = int(bins[3*cell+1]);
    for (int k = int(bins[3*cell]); k < end; ++k)
        if (covers(k, d)) return true;
    for (int k = grid.w; k < grid.w + wide; ++k)
        if (covers(k, d)) return true;
    return false;
}

const float INV_PI = 0.31830988618;
float square(float x) { return x * x; }
float smith(float mu, float a2) { return mu + sqrt(a2 + (1.0-a2)*mu*mu); }
float specular(float nv, float nl, float nh, float rough) {
    float a2 = square(square(max(rough, 0.02)));
    float d = nh*nh * (a2-1.0) + 1.0;
    return a2 * nl * INV_PI / max(d*d*smith(nv,a2)*smith(nl,a2), 1e-20);
}

// Same 28 x 28 directional-albedo table as src/bsdf.goose.
vec2 energy(float nv, float rough) {
    vec2 p = vec2(sqrt(nv), rough) * 27.0;
    ivec2 i = min(ivec2(p), ivec2(26));
    int j = i.x + 28 * i.y;
    vec2 t = p - vec2(i);
    return mix(mix(knots[j], knots[j+1], t.x),
               mix(knots[j+28], knots[j+29], t.x), t.y);
}

vec3 illuminate(vec3 color, float rough, float metal, vec3 finish,
                vec3 n, float nl, vec3 wo, vec3 wi) {
    float nv = clamp(dot(n,wo), 0.00001, 1.0);
    vec3 h = normalize(wi + wo);
    float nh = clamp(dot(n,h), 0.0, 1.0);
    float x = 1.0 - clamp(dot(wo,h), 0.0, 1.0);
    float p5 = square(square(x))*x;
    float d = finish.x;
    bool glossy = d > 0.0 || metal > 0.0;
    vec3 kd = color * (1.0-metal);
    if (!glossy && finish.y == 0.0) return kd * (nl * INV_PI);
    vec2 e = energy(nv, rough);
    float comp = (1.0-e.x) / max(0.0001, e.x);
    float tail = min(1.0, 25.0*d);
    float substrate = 1.0 - (1.0+d*comp)*(d*e.x + (1.0-d)*tail*e.y);
    float diffuse = max(0.0, min((1.0-d)*(1.0-tail*p5), substrate));
    vec3 direct = kd * (nl*diffuse*INV_PI);
    if (glossy) {
        vec3 base = mix(vec3(d), color, metal);
        direct += (1.0+base*comp) * (base+(1.0-base)*p5) * specular(nv,nl,nh,rough);
    }
    if (finish.y > 0.0) {
        float coat = finish.y * (0.04 + 0.96*p5);
        direct = direct*(1.0-coat) + coat*specular(nv,nl,nh,finish.z);
    }
    return direct;
}

void main() {
    float z = parallel ? axial : 1.0 / gl_FragCoord.w;
    if (z < lens.y || (lens.z > 0.0 && z > lens.z)) discard;
    // The depth attachment resolves visibility. A separate float in the
    // color attachment preserves linear scene units for the depth pass.
    gl_FragDepth = 1.0 / (1.0 + z);
    vec2 slope = (gl_FragCoord.xy - 0.5*resolution) / lens.x;
    vec3 offset = rightAxis*slope.x - upAxis*slope.y;
    vec3 ray = parallel ? forward : forward + offset;
    vec3 position = eye + (parallel ? offset : vec3(0)) + ray*z;
    vec3 wo = normalize(-ray);
    vec4 f = face[gl_PrimitiveID];
    vec3 n = dot(smoothNormal,smoothNormal) < 1e-30 ? f.xyz : normalize(smoothNormal);
    if (dot(n,wo) < 0.0) n = -n;
    int index = 8 * int(f.w);
    vec4 base = materials[index];
    vec4 glow = materials[index+1];
    vec4 finish = materials[index+2];
    vec2 a = transformUV(firstUV, materials[index+3], materials[index+4].xy);
    vec2 b = transformUV(secondUV, materials[index+3], materials[index+4].xy);
    vec3 emission = glow.rgb * sampleMap(materials[index+6], a, b);
    if (finish.w != 0.0) emission *= tint;
    result = vec4(emission,z);
    vec3 delta = lightPosition - position;
    float dist2 = max(1e-8, dot(delta,delta));
    vec3 wi = delta / sqrt(dist2);
    float nl = dot(n,wi);
    if (nl <= 0.0 || blocked(-delta)) return;
    vec3 color = base.rgb * sampleMap(materials[index+5], a, b) * tint;
    vec2 factors = clamp(sampleMap(materials[index+7], a, b).gb, 0.0, 1.0);
    vec3 direct = illuminate(color, clamp(base.a*factors.x,0.02,1.0), glow.a*factors.y,
                             finish.xyz, n, nl, wo, wi);
    result.rgb += intensity * direct / dist2;
}
