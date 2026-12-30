// Radial boulders and stratified outcrops. Every level reuses the same
// directions from the preceding level and the same continuous radial field.
namespace rock;
import .mesh;
import .accel;
import .textures;
import .rigid;

struct Profile {
    seed: u32 = 1,
    size: float3 = float3 { 2,1.3,1.6 }, // full envelope before cuts
    bedding: float3 = float3 { 0,1,0 },  // plane normal in local coordinates
    layer_depth: f32 = 0.06,           // fractional indentation
    layer_spacing: f32 = 0.24,        // world units
    detail_size: f32 = 0.18,           // noise wavelength in world units
    chips: f32 = 0.075,                // fractional indentation
    boxiness: f32 = 0.65,              // ellipsoid to box
    cuts: i64 = 10,
    wear: f32 = 0.25,                  // smooth cuts and soften shading
    levels: i64 = 3,                   // 8 * 4^levels triangles
    masks: bool = false,
}

struct Mask {
    exposure: f32, // upward facing
    cracks: f32,   // bedding fissures
    weather: f32,  // fine erosion
}

root struct Info {
    masks: Mask[>..] = [],
    lo: float3 = float3_0,
    hi: float3 = float3_0,
}

fn triangles(levels: i64) -> i64 {
    if levels < 0 || levels > 7 { return 0; }
    return 8 << (2*levels);
}

fn valid(p: const Profile&) -> bool {
    let least = min(p.size.x,min(p.size.y,p.size.z));
    let longest = max(p.size.x,max(p.size.y,p.size.z));
    return mesh_finite(p.size) && least >= 1e-4 && longest <= 1e5 && least >= longest*0.001
        && mesh_positive(length_sq(p.bedding)) && p.layer_depth >= 0 && p.layer_depth <= 0.25
        && mesh_positive(p.layer_spacing) && p.layer_spacing >= longest*1e-6
        && mesh_positive(p.detail_size) && p.detail_size >= longest*1e-6
        && p.chips >= 0 && p.chips <= 0.25 && p.boxiness >= 0 && p.boxiness <= 1
        && p.cuts >= 0 && p.cuts <= 48 && p.wear >= 0 && p.wear <= 1;
}

// Points lie on an octahedron until all midpoint splits are complete.
fn cage(m: Mesh&, levels: i64) {
    for d in [v(1,0,0),v(0,0,-1),v(-1,0,0),v(0,0,1),v(0,1,0),v(0,-1,0)] {
        mesh_vertex(m,d,d,float2_0);
    }
    for i in 4 {
        mesh_face(m,4,i,(i+1)%4);
        mesh_face(m,5,(i+1)%4,i);
    }
    subdivide(m,levels);
}

struct Plane { normal: float3, distance: f32 }

fn radius(d: float3, cuts: const Plane[:], p: const Profile&) -> f32 {
    let bound = 1.0 / max(abs(d.x),max(abs(d.y),abs(d.z)));
    var r = lerp((1.0 as f32),bound,p.boxiness);
    let bevel = p.wear * 0.2;
    for cut in cuts {
        let q = dot(d,cut.normal);
        if q <= 0.25 { continue; }
        let edge = cut.distance / q;
        // Smooth minimum only within the worn band of the cutting plane.
        let overlap = max(0.0,bevel-abs(r-edge));
        r = min(r,edge) - 0.25*overlap*overlap/max(bevel,1e-8);
    }
    return r;
}

// The -Y pole stays on the base plane at every detail level. Keep the
// sampled radius strictly positive so the star-shaped surface stays closed.
fn sculpt(m: Mesh&, masks: Mask[>..]&, p: const Profile&) {
    var cuts: Plane[>..] = [];
    var seed = p.seed;
    for i in p.cuts {
        let y = 2*next_random(seed)-1;
        let ring = sqrt(max(0.0,1-y*y));
        let phase = next_random(seed)*6.2831853;
        let n = v(ring*trig::cos(phase),y,ring*trig::sin(phase));
        cuts.push(Plane { n,0.64+0.38*next_random(seed) });
    }
    let up = normalize(p.bedding);
    let half = p.size*0.5;
    for vertex,i in m.positions {
        let d = normalize(vertex);
        let point = d * half;
        let form = radius(d,cuts,p);
        let rough = texture::noise(point*form/p.detail_size,p.seed);
        let bedding = dot(point*form,up)/p.layer_spacing + 0.09*rough;
        let gap = abs(bedding-floor(bedding+0.5));
        let band = max(0.0,1.0-gap*6.0);
        let cracks = band*band*max(0.0,1.0-abs(dot(d,up)));
        let weather = 0.62*rough + 0.38*texture::noise(point*form*2.7/p.detail_size,p.seed^0xb132657d);
        let cut = form * (1.0-p.chips*weather-p.layer_depth*cracks);
        let fade = clamp(8*(d.y+1.0),0.0,1.0);
        let r = lerp((1.0 as f32),max(0.25,cut),fade);
        // Keep the uncut envelope exact at the box limit despite rounding.
        m.positions[i] = min3(half,max3(-half,point*r)) + v(0,half.y,0);
        m.normals[i] = d;
        if p.masks { masks.push(Mask { 0,cracks*fade,weather*fade }); }
    }
    recompute_normals(m);
}

// Box projection per triangle. Split corners preserve hard faces and UVs.
fn project(point: float3, n: float3) -> float2 {
    if abs(n.y) >= max(abs(n.x),abs(n.z)) { return float2 { point.x,point.z }; }
    if abs(n.x) > abs(n.z) { return float2 { point.z,-point.y }; }
    return float2 { point.x,-point.y };
}

// Replace the asset only after validation. The mesh's local origin is the
// bottom center, with +Y up, including when a detail level changes.
fn build(out: Mesh&, dst: Info&, p: Profile, max_triangles: i64 = 131072) -> const u8[:] {
    let count = triangles(p.levels);
    if !valid(p) || count == 0 { return "invalid rock profile"; }
    if count > max_triangles { return "rock exceeds triangle budget"; }
    var m = Mesh {};
    cage(m,p.levels);
    var masks: Mask[>..] = [];
    sculpt(m,masks,p);
    let center = v(0,p.size.y*0.5,0);
    for f in m.faces {
        let a = m.positions[f.x];
        let n = cross(m.positions[f.y]-a,m.positions[f.z]-a);
        if !mesh_positive(length_sq(n)) || dot(n,a-center) <= 0 {
            return "rock detail exceeds mesh precision";
        }
    }
    dst.lo = m.positions[0];
    dst.hi = m.positions[0];
    dst.masks.clear();
    out.positions.clear();
    out.normals.clear();
    out.uvs.clear();
    out.uvs1.clear();
    out.colors.clear();
    out.faces.clear();
    for f in m.faces {
        let a = m.positions[f.x];
        let n = normalize(cross(m.positions[f.y]-a,m.positions[f.z]-a));
        let base = out.positions.len;
        for i in [f.x,f.y,f.z] {
            let pt = m.positions[i];
            dst.lo = min3(dst.lo,pt);
            dst.hi = max3(dst.hi,pt);
            let smooth = mesh_unit(lerp(n,m.normals[i],p.wear),n);
            let normal = if dot(smooth,n) > 0 { smooth } else { n };
            out.positions.push(pt);
            out.normals.push(normal);
            out.uvs.push(project(pt,n));
            if p.masks {
                var mask = masks[i];
                mask.exposure = clamp(normal.y,0.0,1.0);
                dst.masks.push(mask);
            }
        }
        mesh_face(out,base,base+1,base+2);
    }
    return "";
}

// Translate along the surface normal without rotating the bedding. Burial
// controls the fraction of the rock's normal-projected span below the plane.
fn seat(m: const Mesh&, point: float3, normal: float3, burial: f32) -> Transform,bool {
    if m.positions.len == 0 || !mesh_finite(point) || !mesh_positive(length_sq(normal))
        || !(burial >= 0 && burial <= 1) { return Transform {},false; }
    let n = normalize(normal);
    var lo = dot(n,m.positions[0]);
    var hi = lo;
    for p in m.positions {
        let h = dot(n,p);
        lo = min(lo,h);
        hi = max(hi,h);
    }
    let shift = point - n*lerp(lo,hi,burial);
    if !mesh_finite(shift) { return Transform {},false; }
    return at(shift),true;
}

// Conservative box about the actual geometry, for a translated static rock.
fn collider(a: const Info&, translation: float3) -> rigid::Body {
    rigid::Body { shape: rigid::Shape.Box { (a.hi-a.lo)*0.5 },
                  position: translation + (a.lo+a.hi)*0.5, mass: 0 }
}
