// Reusable ground cover. The origin is the centre of the planting ellipse.
// Changing segment count leaves the blade identities, roots and tips intact.
namespace grass;
import .mesh;
import .textures;
import .accel;

struct Patch {
    seed: u32 = 1,
    count: i64 = 64,
    normal: float3 = float3 { 0,1,0 },
    radius: float2 = float2 { 0.21,0.17 },
    cluster: f32 = 0.25, // uniform disk to centrally gathered roots
    height: f32 = 0.39,
    variation: f32 = 0.3,
    width: f32 = 0.024,
    taper: f32 = 1,      // 1 makes a pointed tip
    lean: f32 = 0.12,    // initial horizontal run per unit rise
    bend: f32 = 0.36,    // additional horizontal run at the tip
    stiffness: f32 = 0.45,
    root_tint: float3 = float3 { 0.025,0.08,0.009 },
    tip_tint: float3 = float3 { 0.38,0.61,0.075 },
}

struct Blade {
    root: float3, tip: float3, tangent: float3,
    height: f32, stiffness: f32,
    first_vertex: i64, vertex_count: i64,
}

struct Vertex {
    blade: i64,
    height: f32, // normalized root-to-tip coordinate for flex
    stiffness: f32,
    tint: float3,
}

root struct Clump {
    blades: Blade[>..] = [],
    vertices: Vertex[>..] = [],
    lo: float3 = float3_0,
    hi: float3 = float3_0,
}

fn triangles(p: const Patch&, segments: i64) -> i64 {
    if segments < 1 || segments > 32 || p.count < 1 || p.count > 4096 { return 0; }
    return p.count * (2*segments - (if p.taper == 1 { 1 } else { 0 }));
}

fn valid(p: const Patch&) -> bool {
    return mesh_positive(length_sq(p.normal)) && p.height >= 0.001 && p.height <= 100
        && p.radius.x >= 0 && p.radius.x <= 20*p.height && p.radius.y >= 0 && p.radius.y <= 20*p.height
        && p.cluster >= 0 && p.cluster <= 1 && p.variation >= 0 && p.variation <= 0.95
        && p.width >= 0.0001*p.height && p.width <= p.height
        && p.taper >= 0 && p.taper <= 1 && p.lean >= -1 && p.lean <= 1 && abs(p.bend) <= 2
        && p.stiffness >= 0 && p.stiffness <= 1
        && texture::valid_rgb(p.root_tint) && texture::valid_rgb(p.tip_tint);
}

fn transverse(up: float3) -> float3 {
    let guide = if abs(up.z) < 0.95 { v(0,0,1) } else { v(1,0,0) };
    return normalize(cross(up,guide));
}

fn ribbon(m: Mesh&, c: Clump&, p: const Patch&, segments: i64, up: float3,
          x: float3, z: float3, seed: u32&) {
    let theta = 6.2831853*next_random(seed);
    let r = next_random(seed);
    let d = lerp(sqrt(r),r*r,p.cluster);
    let root = (x*(trig::cos(theta)*p.radius.x) + z*(trig::sin(theta)*p.radius.y))*d;
    let phi = 6.2831853*next_random(seed);
    let dir = x*trig::cos(phi)+z*trig::sin(phi);
    let right = cross(up,dir);
    let height = p.height * (1+p.variation*(2*next_random(seed)-1));
    let lean = p.lean*(0.5+next_random(seed));
    let bend = p.bend*(0.7+0.6*next_random(seed));
    let first = m.positions.len;
    for i in 0..segments+1 {
        let u: f32 = i / (segments as f32);
        let center = root + (up+dir*(lean+bend*u))*(height*u);
        let tangent = normalize(up+dir*(lean+2*bend*u));
        // Bisect the sampled chords. Even a single segment bent against
        // the initial lean then has a front normal on both of its rows.
        let delta: f32 = bend/segments;
        let before = normalize(up+dir*(lean+2*bend*u-delta));
        let after = normalize(up+dir*(lean+2*bend*u+delta));
        let axis = if i == 0 { after } else if i == segments { before } else { before+after };
        let n = normalize(cross(right,axis));
        let idx = m.positions.len;
        let vtx = Vertex { c.blades.len,u,p.stiffness,lerp(p.root_tint,p.tip_tint,u) };
        let half = right*(0.5*p.width*(1-p.taper*u));
        if i == segments && p.taper == 1 {
            mesh_vertex(m,center,n,float2 { 0.5,u });
            c.vertices.push(vtx);
            mesh_face(m,idx-2,idx-1,idx);
        } else {
            mesh_vertex(m,center-half,n,float2 { 0,u });
            mesh_vertex(m,center+half,n,float2 { 1,u });
            c.vertices.push(vtx);
            c.vertices.push(vtx);
            if i > 0 { mesh_strip(m,idx-2,idx,1); }
        }
        if i == segments {
            c.blades.push(Blade { root,center,tangent,height,p.stiffness,first,m.positions.len-first });
        }
    }
}

fn valid_faces(m: const Mesh&, start: i64) -> bool {
    for f in m.faces[start..] {
        let a = m.positions[f.x];
        let n = cross(m.positions[f.y]-a,m.positions[f.z]-a);
        if !mesh_positive(length_sq(n)) || !mesh_positive(dot(n,m.normals[f.x])) ||
           !mesh_positive(dot(n,m.normals[f.y])) || !mesh_positive(dot(n,m.normals[f.z])) {
            return false;
        }
    }
    return true;
}

// Replace both outputs on success. A coarse ribbon uses the same quadratic
// centreline, removing intermediate rows without moving the endpoints.
fn grow(out: Mesh&, dst: Clump&, p: Patch, segments: i64 = 7,
        max_triangles: i64 = 262144) -> const u8[:] {
    let count = triangles(p,segments);
    if count == 0 || !valid(p) { return "invalid grass patch"; }
    if count > max_triangles { return "grass exceeds triangle budget"; }
    let up = normalize(p.normal);
    let x = transverse(up);
    let z = cross(x,up);
    var seed = p.seed;
    var m = Mesh {};
    var c = Clump {};
    for i in p.count { ribbon(m,c,p,segments,up,x,z,seed); }
    if !valid_faces(m,0) { return "grass detail exceeds mesh precision"; }
    dst.lo = m.positions[0];
    dst.hi = m.positions[0];
    for pt in m.positions {
        dst.lo = min3(dst.lo,pt);
        dst.hi = max3(dst.hi,pt);
    }
    out.positions.clear();
    out.positions.append(m.positions);
    out.normals.clear();
    out.normals.append(m.normals);
    out.uvs.clear();
    out.uvs1.clear();
    out.colors.clear();
    out.uvs.append(m.uvs);
    out.faces.clear();
    out.faces.append(m.faces);
    dst.blades.clear();
    dst.blades.append(c.blades);
    dst.vertices.clear();
    dst.vertices.append(c.vertices);
    return "";
}

// Keep V inside the first and last texel centres with a repeating sampler.
fn material(s: Scene&, p: Patch) -> Material,const u8[:] {
    var pixels: float3[>..] = [];
    for j in 32 {
        let t: f32 = j/31.0;
        let col = lerp(p.tip_tint,p.root_tint,t);
        pixels.push(col);
        pixels.push(col);
    }
    let id,err = texture_linear(s,2,32,pixels);
    return Material { texture: id, albedo: float3_1, roughness: 0.82,
                      uv_scale: float2 { 1,0.96875 }, uv_offset: float2 { 0,0.015625 } },err;
}

// Append a separate whorl of folded petals to a stem tip.
fn bloom(heads: Mesh&, blade: Blade, radius: f32, petals: i64 = 6) -> bool {
    if petals < 3 || petals > 32 || !(radius >= 0.001 && radius <= 100)
        || !mesh_finite(blade.tip) || !mesh_positive(length_sq(blade.tangent)) { return false; }
    let up = normalize(blade.tangent);
    let x = transverse(up);
    let ring = mesh_circle(petals);
    let start = heads.faces.len;
    let base = heads.positions.len;
    if base != heads.normals.len || base != heads.uvs.len { return false; }
    for i in petals {
        let dir = x*ring[i].x+cross(up,x)*ring[i].y;
        let side = cross(up,dir)*(radius*1.35/petals);
        let mid = blade.tip+(dir*0.57+up*0.25)*radius;
        let tip = blade.tip+(dir+up*0.38)*radius;
        let first = heads.positions.len;
        let n = normalize(up-dir*0.4);
        mesh_vertex(heads,blade.tip,n,float2 { 0.5,0 });
        mesh_vertex(heads,mid-side,n,float2 { 0,0.6 });
        mesh_vertex(heads,mid+side,n,float2 { 1,0.6 });
        mesh_vertex(heads,tip,n,float2 { 0.5,1 });
        mesh_face(heads,first,first+1,first+2);
        mesh_face(heads,first+2,first+1,first+3);
    }
    if !valid_faces(heads,start) {
        heads.positions.resize(base);
        heads.normals.resize(base);
        heads.uvs.resize(base);
        if heads.uvs1.len > 0 { heads.uvs1.resize(base); }
        if heads.colors.len > 0 { heads.colors.resize(base); }
        heads.faces.resize(start);
        return false;
    }
    return true;
}
