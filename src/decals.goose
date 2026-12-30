// Receiver-local decals. Project on the original geometric face, never
// on a normal that a lower decal, normal map or shader has perturbed.
namespace decal;
import .textures;
import .asset_common;
import dictionary;

// Projector axes are directions. Keep their scale out of the UVs even
// if the square of a finite input underflows or overflows.
inline fn axis(a: float3) -> float3 {
    let d = length_sq(a);
    if d >= 1e-32 && is_finite(d) { return a*(1.0/sqrt(d)); }
    shader::direction(a)
}

fn check(s: const Scene&, p: const Projector&) -> const u8[:] {
    if p.receiver < 0 || p.receiver >= s.instances.len || p.id < 0 { return "invalid decal receiver or ID"; }
    let item = s.instances[p.receiver];
    if item.material < 0 || item.material >= s.materials.len || s.materials[item.material].unlit_base {
        return "a decal needs a lit receiving material";
    }
    if !asset::valid_transform(item.transform) || !finite3(p.center) || !finite3(p.outward) || !finite3(p.up) ||
       !(length_sq(cross(axis(p.outward),axis(p.up))) > 1e-10) ||
       !texture::finite2(p.size) || p.size.x <= 0 || p.size.y <= 0 ||
       !is_finite(p.behind+p.ahead) || p.behind < 0 || p.ahead < 0 || p.behind+p.ahead <= 0 {
        return "invalid decal frame, size or depth";
    }
    if !(p.cutoff_deg >= 0 && p.cutoff_deg <= 90) || !(p.edge >= 0 && p.edge <= 0.5) {
        return "invalid decal angle or edge fade";
    }
    let a .= p.paint;
    for x in [p.opacity,a.color_mix,a.roughness,a.roughness_mix,a.metallic,a.metallic_mix,a.normal_mix,a.emission_mix] {
        if !(x >= 0 && x <= 1) { return "decal scalar or blend weight outside [0,1]"; }
    }
    for c in [a.color,a.emission] {
        if !texture::valid_rgb(c) { return "invalid decal color"; }
    }
    if !finite3(a.normal) || a.normal.z <= 0 { return "decal normal must face outward"; }
    for id in [p.mask,a.color_map,a.normal_map] {
        if id < -1 || id >= s.textures.len { return "invalid decal image"; }
        if id < 0 { continue; }
        match s.textures[id] {
            Image img => {
                if id == p.mask && p.channel == ScalarChannel.Alpha && !img.alpha {
                    return "decal mask has no alpha channel";
                }
            },
            Procedural _ => { return "decal inputs require image textures"; },
        }
    }
    ""
}

fn before(a: const Projector&, b: const Projector&) -> bool {
    if a.receiver != b.receiver { return a.receiver < b.receiver; }
    if a.order != b.order { return a.order < b.order; }
    a.id < b.id
}

// Sorted receiver ranges keep unrelated marks out of the shading loop.
fn first(s: const Scene&, receiver: i32) -> i64 {
    var lo: i64 = 0;
    var hi = s.decals.len;
    while lo < hi {
        let mid = lo+(hi-lo)/2;
        if s.decals[mid].receiver < receiver { lo = mid+1; } else { hi = mid; }
    }
    lo
}

fn find(s: const Scene&, receiver: i32, id: i32) -> i64 {
    let start = first(s,receiver);
    for &p,i in s.decals[start..] {
        if p.receiver != receiver { break; }
        if p.id == id { return start+i; }
    }
    -1
}

fn validate_stack(s: const Scene&) -> const u8[:] {
    var ids = dictionary<i64,bool> {};
    for &p,i in s.decals {
        let error = check(s,p);
        if error != "" { return error; }
        if i > 0 && !before(s.decals[i-1],p) { return "decal stack is out of order"; }
        let key = ((p.receiver as i64)<<32)+p.id;
        if !ids.insert(key,true) { return "duplicate decal ID on receiver"; }
    }
    ""
}

fn erase(s: Scene&, i: i64) {
    for j in i+1..s.decals.len { s.decals[j-1] = s.decals[j]; }
    s.decals.pop();
}

fn remove(s: Scene&, receiver: i32, id: i32) -> bool {
    let i = find(s,receiver,id);
    if i < 0 { return false; }
    erase(s,i);
    true
}

// Copy the projector into the scene after validating all fields. A
// replacement changes order without changing its receiver-local ID.
fn place(s: Scene&, p: Projector, replace: bool = false) -> const u8[:] {
    let error = check(s,p);
    if error != "" { return error; }
    let old = find(s,p.receiver,p.id);
    if old >= 0 {
        if !replace { return "duplicate decal ID on receiver"; }
        erase(s,old);
    }
    var i = s.decals.len;
    s.decals.push(p);
    while i > 0 && before(p,s.decals[i-1]) {
        s.decals[i] = s.decals[i-1];
        i--;
    }
    s.decals[i] = p;
    ""
}

// Convert the world position, outward geometric normal and up vector
// from a pick. Normals and vectors transform differently under scale.
fn picked(s: const Scene&, var p: Projector, position: float3, normal: float3,
          up: float3 = float3 { 0,1,0 }) -> Projector, const u8[:] {
    if p.receiver < 0 || p.receiver >= s.instances.len { return p,"invalid decal receiver"; }
    let t = s.instances[p.receiver].transform;
    if !asset::valid_transform(t) { return p,"invalid decal receiver transform"; }
    let inv = conjugate(normalize(t.rotation));
    p.center = rotate(inv,position-t.translation)/t.scale;
    p.outward = axis(rotate(inv,normal)*t.scale);
    p.up = axis(rotate(inv,up)/t.scale);
    return p,check(s,p);
}

struct Local { point: float3, normal: float3 }

fn local(t: Transform, pt: const SamplePoint&) -> Local {
    let inv = conjugate(normalize(t.rotation));
    Local { rotate(inv,pt.p-t.translation)/t.scale,unit(rotate(inv,pt.g)*t.scale) }
}

// Decals clamp at the edge texels, unlike tiled surface textures.
fn sample(s: const Scene&, index: i32, uv: float2, alpha: bool = false) -> float3 {
    match s.textures[index] {
        Image img => {
            let dx: f32 = 0.5/img.width;
            let dy: f32 = 0.5/img.height;
            let q = float2 { clamp(uv.x,dx,1-dx),clamp(uv.y,dy,1-dy) };
            let off = if alpha { img.width*img.height } else { 0 };
            return texture::bilinear(image_pixels(s,index),img.first+off,img.width,img.height,q,false);
        },
        Procedural _ => { return float3_0; },
    }
}

fn project_local(s: const Scene&, p: const Projector&, q: Local) -> Hit {
    let delta = q.point-p.center;
    // Reject distant stamps before building a tangent frame or
    // evaluating a trigonometric function. Include box corners.
    let depth = max(p.ahead,p.behind);
    let radius2 = 0.25*length_sq(p.size)+depth*depth;
    if length_sq(delta) > radius2*1.00001 { return Hit {}; }
    let n = axis(p.outward);
    let d = dot(delta,n);
    // A pick and a subsequent hit each traverse an f32 rigid transform.
    // Keep inclusive boundaries stable, limiting the depth allowance to
    // one ten-thousandth of the slab even on a very wide projector.
    let extent = max(depth,max(p.size.x,p.size.y));
    let allowance = min(0.0001*depth,0.000002*extent);
    if d < -p.behind-allowance || d > p.ahead+allowance || !is_finite(d) { return Hit {}; }
    let cosine = dot(n,q.normal);
    if cosine <= 0 || cosine+1e-6 < trig::cos(p.cutoff_deg*0.01745329252) { return Hit {}; }
    let x = axis(cross(axis(p.up),n));
    let y = cross(n,x);
    let raw = float2 { 0.5+dot(delta,x)/p.size.x,0.5-dot(delta,y)/p.size.y };
    if !texture::finite2(raw) || raw.x < -0.000002 || raw.y < -0.000002 ||
       raw.x > 1.000002 || raw.y > 1.000002 { return Hit {}; }
    let uv = float2 { clamp(raw.x,0.0,1.0),clamp(raw.y,0.0,1.0) };
    let edge = min(min(uv.x,1-uv.x),min(uv.y,1-uv.y));
    var strength = p.opacity;
    if p.edge > 0 {
        let k = min(1.0,edge/p.edge);
        strength *= k*k*(3-2*k);
    }
    if p.mask >= 0 {
        let mask = sample(s,p.mask,uv,p.channel == ScalarChannel.Alpha);
        let value = match p.channel { Red, Alpha => mask.x, Green => mask.y, Blue => mask.z };
        strength *= clamp(value,0.0,1.0);
    }
    Hit { uv,strength,d,x }
}

fn project(s: const Scene&, p: const Projector&, pt: SamplePoint) -> Hit {
    if !pt.front || pt.object != p.receiver || pt.object < 0 || pt.object >= s.instances.len { return Hit {}; }
    // Inspection may pass a projector that has not been placed yet.
    // The shading loop checks the whole stack once during validation.
    if check(s,p) != "" { return Hit {}; }
    project_local(s,p,local(s.instances[pt.object].transform,pt))
}

// Detail +X follows projector right and +Y points down the image. Keep
// handedness when mapping onto a reflected instance. A neutral normal
// leaves the preceding surface (including any normal map) unchanged.
fn detail(s: const Scene&, a: const Paint&, h: Hit, t: Transform, n: float3, wo: float3) -> float3 {
    let value = if a.normal_map == -1 { a.normal } else { sample(s,a.normal_map,h.uv)*2-float3_1 };
    if value.z <= 0 || (value.x == 0 && value.y == 0) { return n; }
    let right = rotate(normalize(t.rotation),h.right*t.scale);
    let tangent = unit(right-n*dot(right,n));
    if length_sq(tangent) < 0.5 { return n; }
    let parity: f32 = if t.scale.x*t.scale.y*t.scale.z < 0 { -1 } else { 1 };
    let bitangent = cross(tangent,n)*parity;
    let slope = lerp(v(0,0,1),axis(value),h.weight*a.normal_mix);
    let mapped = unit(tangent*slope.x+bitangent*slope.y+n*slope.z);
    if !finite3(mapped) || (wo != float3_0 && dot(mapped,wo) <= 0) { return n; }
    mapped
}

fn apply(s: const Scene&, pt: const SamplePoint&, wo: float3, pigment: Pigment&, n: float3&) {
    if !pt.front || pt.object < 0 || pt.object >= s.instances.len { return; }
    let start = first(s,pt.object);
    if start == s.decals.len || s.decals[start].receiver != pt.object { return; }
    let q = local(s.instances[pt.object].transform,pt);
    apply_stack(s,pt,wo,pigment,n,s.decals[start..],q);
}

fn apply_stack(s: const Scene&, pt: const SamplePoint&, wo: float3, pigment: Pigment&, n: float3&,
               stack: const Projector[:], q: Local) {
    let t = s.instances[pt.object].transform;
    for &p in stack {
        if p.receiver != pt.object { break; }
        let h = project_local(s,p,q);
        if h.weight == 0 { continue; }
        let a .= p.paint;
        if a.color_mix > 0 {
            var c = a.color;
            if a.color_map >= 0 { c *= sample(s,a.color_map,h.uv); }
            pigment.albedo = lerp(pigment.albedo,c*xyz(pt.tint),h.weight*a.color_mix);
        }
        if a.roughness_mix > 0 { pigment.roughness += (a.roughness-pigment.roughness)*(h.weight*a.roughness_mix); }
        if a.metallic_mix > 0 { pigment.metallic += (a.metallic-pigment.metallic)*(h.weight*a.metallic_mix); }
        if a.emission_mix > 0 { pigment.emission = lerp(pigment.emission,a.emission,h.weight*a.emission_mix); }
        if a.normal_mix > 0 && n != float3_0 { n = detail(s,a,h,t,n,wo); }
    }
}
