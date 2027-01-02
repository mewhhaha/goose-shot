namespace triplanar;
import .textures;

struct Frame {
    p: float3, n: float3, weights: float3,
    object: bool = false, rotation: floatq = floatq_identity, scale: float3 = float3_1,
}

fn check(m: const Material&, count: i64) -> const u8[:] {
    let a .= m.projection;
    if a.space == Space.UV { return ""; }
    if !is_finite(a.tiles) || a.tiles <= 0 || !finite3(a.offset) ||
       !(a.sharpness >= 1 && a.sharpness <= 64) { return "invalid triplanar scale, offset or sharpness"; }
    for id in [a.x_color,a.y_color,a.z_color] {
        if id < -1 || id >= count { return "invalid triplanar color image"; }
    }
    if m.alpha_mask || m.alpha_blend || m.unlit_base || m.wear_layer >= 0 || m.shader_id >= 0 ||
       m.anisotropy > 0 || has_layer_maps(m) {
        return "use triplanar mapping on opaque PBR inputs without layered maps or a tangent grain";
    }
    ""
}

// Work in the projection's own space. The surface normal is a covector,
// so the inverse of the normal transform multiplies by scale.
fn frame(s: const Scene&, a: const Mapping&, id: i32, p: float3, n: float3) -> Frame {
    var f = Frame { p,n,float3_0 };
    if a.space == Space.Object && id >= 0 && id < s.instances.len {
        let t = s.instances[id].transform;
        f.object = true;
        f.rotation = normalize(t.rotation);
        f.scale = t.scale;
        f.p = rotate(conjugate(f.rotation),p-t.translation)/f.scale;
        f.n = shader::direction(rotate(conjugate(f.rotation),n)*f.scale);
    }
    f.p = f.p*a.tiles+a.offset;
    // Divide by the dominant component before exponentiation. Even at
    // sharpness 64 a three-way diagonal has the same weights as at 1.
    let m = v(abs(f.n.x),abs(f.n.y),abs(f.n.z));
    if peak(m) == 0 || !finite3(f.p) || !finite3(m) { return f; }
    let q = m/peak(m);
    let w = v(trig::pow(q.x,a.sharpness),trig::pow(q.y,a.sharpness),trig::pow(q.z,a.sharpness));
    f.weights = w/(w.x+w.y+w.z);
    f
}

struct Plane {
    u: float3, v0: float3, axis: float3, color: i32, weight: f32,
}

// V increases down the texture. Orient opposing faces as if looking at
// each from outside, and use the exact same axes for normal gradients.
fn plane(f: const Frame&, m: const Mapping&, i: i64) -> Plane {
    let x = v(1,0,0);
    let y = v(0,1,0);
    let z = v(0,0,1);
    if i == 0 {
        let d: f32 = if f.n.x < 0 { -1 } else { 1 };
        return Plane { -z*d,-y,x*d,m.x_color,f.weights.x };
    }
    if i == 1 {
        let d: f32 = if f.n.y < 0 { -1 } else { 1 };
        return Plane { x*d,z,y*d,m.y_color,f.weights.y };
    }
    let d: f32 = if f.n.z < 0 { -1 } else { 1 };
    Plane { x*d,-y,z*d,m.z_color,f.weights.z }
}

fn pigment(s: const Scene&, m: const Material&, pt: const SamplePoint&) -> Pigment {
    let n = if pt.normal_flipped { -pt.n } else { pt.n };
    let f = frame(s,m.projection,pt.object,pt.p,n);
    if f.weights == float3_0 { return texture::factors(m); }
    var mat = m;
    var out = texture::factors(m);
    var total: f32 = 0;
    for i in 3 {
        let face = plane(f,m.projection,i);
        if face.weight == 0 { continue; }
        mat.texture = if face.color >= 0 { face.color } else { m.texture };
        let uv = float2 { dot(f.p,face.u),dot(f.p,face.v0) };
        let p = texture::from_maps(s,mat,uv,f.p,uv);
        // A running weighted mean keeps constant masks bit-exact and
        // cannot accumulate values slightly above 1 on white surfaces.
        total += face.weight;
        if total == face.weight { out = p; continue; }
        let t = face.weight/total;
        out.albedo = lerp(out.albedo,p.albedo,t);
        out.emission = lerp(out.emission,p.emission,t);
        out.alpha = lerp(out.alpha,p.alpha,t);
        out.roughness = lerp(out.roughness,p.roughness,t);
        out.metallic = lerp(out.metallic,p.metallic,t);
        out.occlusion = lerp(out.occlusion,p.occlusion,t);
    }
    out
}

// Rotate each signed projection axis onto the smooth surface normal
// along the shortest arc. Transport its tangent detail by the same
// rotation. A flat tangent-space normal then contributes exactly n.
fn normal(s: const Scene&, m: const Material&, id: i32, p: float3, n: float3) -> float3 {
    if m.normal_texture < 0 || m.normal_scale == 0 { return n; }
    let f = frame(s,m.projection,id,p,n);
    if f.weights == float3_0 { return n; }
    var sum = float3_0;
    for i in 3 {
        let face = plane(f,m.projection,i);
        if face.weight == 0 { continue; }
        let uv = float2 { dot(f.p,face.u),dot(f.p,face.v0) };
        let q = texture::transform_uv(m,uv)+m.uv_offset;
        if !texture::finite2(q) { return n; }
        let d = shader::limit(texture::sample(s,m.normal_texture,q,f.p))*2-float3_1;
        let c = trig::cos(m.uv_rotation);
        let sn = trig::sin(m.uv_rotation);
        let dx = (c*d.x+sn*d.y)*(if m.uv_scale.x < 0 { -1 } else { 1 });
        let dy = (c*d.y-sn*d.x)*(if m.uv_scale.y < 0 { -1 } else { 1 });
        let bump = face.u*dx+face.v0*dy;
        let rotated = bump-(face.axis+f.n)*(dot(bump,f.n)/(1+dot(face.axis,f.n)));
        let v0 = shader::direction(rotated*m.normal_scale+f.n*d.z);
        sum += (if !finite3(v0) || dot(v0,f.n) <= 0 { f.n } else { v0 })*face.weight;
    }
    if f.object { sum = rotate(f.rotation,sum/f.scale); }
    let mapped = shader::direction(sum);
    if finite3(mapped) && dot(mapped,n) > 0 { mapped } else { n }
}
