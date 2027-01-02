// Camera and object transforms. Local meshes stay indexed in the authoring
// scene. Bake once per pose so every sample can reuse the same world data.
import .types;
import .trig;
import .asset_tangents;
import binary;

// For integral f32 coordinates in [0, 2^23), adding 2^23 puts the
// integer in the significand. Spacing here is exactly one. This avoids
// a general float-to-i64 conversion call in the inner loops on wtime.
inline fn small_index(integral: f32) -> i64 {
    (binary::bits_of_f32(8388608.0 + integral) & 0x7fffff) as i64
}

fn unit(a: float3) -> float3 { a * (1.0 / sqrt(max(length_sq(a), 1.0e-32))) }
// Equivalent to unit(v(x,y,z)) without a temporary vector argument.
inline fn unit_xyz(x: f32, y: f32, z: f32) -> float3 {
    let inv = 1.0/sqrt(max(x*x + y*y + z*z, 1.0e-32));
    v(x*inv,y*inv,z*inv)
}

fn rgb(x: f32) -> float3 { float3 { x, x, x } }
fn peak(a: float3) -> f32 { max(a.x, max(a.y, a.z)) }
fn luminance(a: float3) -> f32 { dot(a, v(0.2126, 0.7152, 0.0722)) }
fn finite3(a: float3) -> bool { is_finite(a.x) && is_finite(a.y) && is_finite(a.z) }
fn spin(axis: float3, angle: f32) -> floatq {
    let a = unit(axis) * trig::sin(angle * 0.5);
    floatq { a.x, a.y, a.z, trig::cos(angle * 0.5) }
}

fn point_light(s: Scene&, center: float3, intensity: float3) {
    s.lights.push(Light { center: center, intensity: intensity });
}

// Irradiance is the power per unit area perpendicular to the beam.
// Use an angular radius of about 0.266 degrees for sunlight on Earth.
fn directional(s: Scene&, direction: float3, radius_deg: f32, irradiance: float3) {
    s.suns.push(Sun { direction, radius_deg, irradiance });
}

// A Lambertian panel emits the specified flux on its working side.
// A two-sided card emits the same amount again on the reverse side.
// An opaque card blocks light on both sides, even if only one emits.
fn area_light(s: Scene&, center: float3, aim: float3, up: float3,
              width: f32, height: f32, flux: float3, two_sided: bool = false,
              cast_shadow: bool = false) {
    let n = unit(aim - center);
    var u = unit(cross(up, n));
    if length_sq(u) < 0.5 {
        u = unit(cross(if abs(n.x) < 0.9 { v(1,0,0) } else { v(0,0,1) }, n));
    }
    assert(width > 0.0 && height > 0.0 && length_sq(n) > 0.5);
    s.lights.push(Light { center, flux / 3.14159265, u * (width * 0.5),
                          cross(n, u) * (height * 0.5), two_sided, cast_shadow });
}

struct SamplePoint {
    p: float3, n: float3, uv: float2, g: float3, front: bool, uv1: float2 = float2_0, tint: float4 = float4_1,
    normal_flipped: bool = false, object: i32 = -1, tangent: float4 = float4_0,
}

struct Vertex { p: float3, n: float3, uv: float2 }
struct Facet { idx: int3, material: i32, object: i32, normal: float3 }

root struct World {
    vertices: Vertex[>..] = [],
    uvs1: float2[>..] = [],
    colors: float4[>..] = [],
    tangents: float4[>..] = [],
    facets: Facet[>..] = [],
}

fn bake(w: World&, s: const Scene&) {
    bake_faces(w,s) { face => };
}

// Inspection needs the local face even if an earlier triangle collapsed
// in this pose. Specialize the callback away for ordinary rendering.
fn bake_faces<Visit>(w: World&, s: const Scene&) {
    w.vertices.clear();
    w.uvs1.clear();
    w.colors.clear();
    w.tangents.clear();
    w.facets.clear();
    var sets: i32[>..] = [];
    asset::tangent_sets(s,sets);
    var frames = asset::FrameCache {};
    for obj, id in s.instances {
        let mesh = s.meshes[obj.mesh];
        if s.uvs1.len > 0 { w.uvs1.append(s.uvs1[mesh.first_vertex..mesh.first_vertex+mesh.vertex_count]); }
        if s.colors.len > 0 {
            if mesh.has_color { w.colors.append(s.colors[mesh.first_vertex..mesh.first_vertex+mesh.vertex_count]); }
            else { w.colors.resize(w.colors.len+mesh.vertex_count,float4_1); }
        }
        let xf = obj.transform;
        let rot = normalize(xf.rotation);
        let flipped = xf.scale.x * xf.scale.y * xf.scale.z < 0.0;
        let offset = w.vertices.len - mesh.first_vertex;
        // Pure translations keep positions and normals in the same basis.
        // Authored normals can still be unnormalized or zero.
        if binary::bits_of_f32(rot.x) == 0 && binary::bits_of_f32(rot.y) == 0 &&
           binary::bits_of_f32(rot.z) == 0 && rot.w == 1.0 && xf.scale == float3_1 {
            let t = xf.translation;
            for i in mesh.first_vertex..mesh.first_vertex + mesh.vertex_count {
                let p .= s.positions[i];
                let n .= s.normals[i];
                // Rotating by the identity adds positive zero to zero
                // components. Preserve those bits in serialized meshes.
                let position = v((p.x+0.0)+t.x,(p.y+0.0)+t.y,(p.z+0.0)+t.z);
                let normal = unit_xyz(n.x+0.0,n.y+0.0,n.z+0.0);
                w.vertices.push(Vertex { position, normal, s.uvs[i] });
            }
        } else {
            let inv = float3_1 / xf.scale;
            for i in mesh.first_vertex..mesh.first_vertex + mesh.vertex_count {
                let p = rotate(rot, s.positions[i] * xf.scale) + xf.translation;
                let n = unit(rotate(rot, s.normals[i] * inv));
                w.vertices.push(Vertex { p, n, s.uvs[i] });
            }
        }
        let local,err = asset::current_frame(s,id,sets,frames);
        if err == "" && local.len > 0 {
            // Only allocate up to the last instance with a vertex frame.
            w.tangents.resize(w.vertices.len-mesh.vertex_count,float4_0);
            for t in local {
                let d = unit(rotate(rot,xyz(t)*xf.scale));
                w.tangents.push(float4 { d.x,d.y,d.z,if flipped { -t.w } else { t.w } });
            }
        }
        let vertices = w.vertices[..];
        for f,face in s.faces[mesh.first_face..mesh.first_face + mesh.face_count] {
            let a = (f.x + offset) as i32;
            var b = (f.y + offset) as i32;
            var c = (f.z + offset) as i32;
            if flipped { swap(b, c); }
            // Keep the edge cross product in registers and reuse its
            // squared magnitude for degeneracy and normalization.
            let p .= vertices[a].p;
            let q .= vertices[b].p;
            let r .= vertices[c].p;
            let ux = q.x-p.x;
            let uy = q.y-p.y;
            let uz = q.z-p.z;
            let vx = r.x-p.x;
            let vy = r.y-p.y;
            let vz = r.z-p.z;
            let nx = uy*vz-uz*vy;
            let ny = uz*vx-ux*vz;
            let nz = ux*vy-uy*vx;
            let n2 = nx*nx+ny*ny+nz*nz;
            if n2 > 1.0e-30 {
                let k = 1.0/sqrt(n2);
                w.facets.push(Facet { int3 { a, b, c }, obj.material, id as i32, v(nx*k,ny*k,nz*k) });
                Visit(face);
            }
        }
    }
}

// Normal maps and directional materials share this orthonormal frame.
// Use the authored tangent when present. Its W stores the bitangent sign.
// Otherwise derive the frame from the active material's UV gradients.
fn surface_axes(w: const World&, id: i32, n: float3, second: bool, authored: float4) -> float3,float3,bool {
    let face .= w.facets[id];
    let f = face.idx;
    var tangent = float3_0;
    var side: f32 = 1;
    if authored.w != 0.0 {
        let d = xyz(authored);
        tangent = unit(d-n*dot(d,n));
        if authored.w < 0 { side = -1; }
    } else {
        let a .= w.vertices[f.x];
        let b .= w.vertices[f.y];
        let c .= w.vertices[f.z];
        let u = if second { w.uvs1[f.y]-w.uvs1[f.x] } else { b.uv-a.uv };
        let v0 = if second { w.uvs1[f.z]-w.uvs1[f.x] } else { c.uv-a.uv };
        let det = u.x*v0.y-u.y*v0.x;
        if abs(det) < 1e-20 || !is_finite(det) { return float3_0,float3_0,false; }
        if det < 0 { side = -1; }
        let d = (b.p-a.p)*v0.y-(c.p-a.p)*u.y;
        tangent = unit(d-n*dot(d,n))*side;
    }
    if !finite3(tangent) || length_sq(tangent) < 0.5 { return float3_0,float3_0,false; }
    let bitangent = cross(n,tangent)*(if dot(n,face.normal) < 0 { -side } else { side });
    return tangent,bitangent,true;
}

// An indexed primitive may use just part of a shared vertex accessor.
// Inspect only points that its faces reference, without changing indices
// needed by morph targets, skin weights or exports. Reuse one bit per
// vertex of the largest mesh across instances of this validated pose.
root struct FaceReferences {
    mesh: i32 = -1,
    bits: u32[>..] = [],
}

fn mark_references(refs: FaceReferences&, s: const Scene&, mesh: i32) {
    if refs.mesh == mesh { return; }
    refs.mesh = mesh;
    let r = s.meshes[mesh];
    refs.bits.clear();
    refs.bits.resize((r.vertex_count+31)/32,0);
    for f in s.faces[r.first_face..r.first_face+r.face_count] {
        for index in [f.x,f.y,f.z] {
            let i = index-r.first_vertex;
            refs.bits[i>>5] |= 1 << (i&31);
        }
    }
}

inline fn referenced(refs: const FaceReferences&, i: i64) -> bool {
    (refs.bits[i>>5] & (1 << (i&31))) != 0
}

struct View {
    eye: float3, right: float3, up: float3, forward: float3,
    width: i64, height: i64, focal: f32, cx: f32, cy: f32, near: f32,
    orthographic: bool = false,
    far: f32 = 0,
}

// Transport each equal-angle sector of the unit disk to one equal-area
// triangle. Angle interpolates along the edge, radius scales from the
// center. Both area elements are proportional to radius, so a uniform
// disk sample remains uniform through this map and the final squeeze.
fn pupil_sample(c: const Camera&, lens: float2) -> float2 {
    var p = lens;
    if c.blades >= 3 && lens != float2_0 {
        let turn = 6.283185307179586;
        let width = turn / c.blades;
        let sector = trig::atan2(lens.y as f64,lens.x as f64) / width;
        let i = floor(sector);
        let t = sector - i;
        let a = i*width + turn*fract((c.blade_angle_deg as f64)/360.0);
        let r = length(lens);
        p.x = (r*lerp(trig::cos(a),trig::cos(a+width),t)) as f32;
        p.y = (r*lerp(trig::sin(a),trig::sin(a+width),t)) as f32;
    }
    if c.anamorphic_squeeze != 1.0 { p.x /= c.anamorphic_squeeze; }
    p
}

// Moving the lens offsets the projection centre in the opposite direction
// to the ray shift. Objects in the focus plane stay fixed.
fn view(c: Camera, width: i64, height: i64,
        pixel: float2 = float2 { 0.5, 0.5 }, lens: float2 = float2_0) -> View {
    let f = unit(c.aim - c.eye);
    let across = cross(f,c.up);
    var r = unit(across);
    if length_sq(across) <= 1.0e-12*length_sq(c.up) || length_sq(r) < 0.5 {
        // Looking straight down from +Z, the last nonvertical pose
        // still has +X on the right. Keep that axis at the pole.
        if abs(f.y) > 0.9 { r = unit(v(1,0,0)-f*f.x); }
        else { r = unit(cross(f,v(0,1,0))); }
    }
    let u = cross(r, f);
    // Fit the full authored gate when the output aspect differs. The
    // extra sensor area is overscan, leaving geometry undistorted.
    let scale: f32 = if c.aspect > 0 { min(height as f32,width/c.aspect) } else { height };
    let cy: f32 = height;
    if c.ortho_height > 0.0 {
        // Parallel projection has no lens defocus. Keep the subpixel
        // offset in the projection center for both rays and edge tables.
        return View { c.eye,r,u,f,width,height,scale/c.ortho_height,
                      width*0.5-pixel.x,cy*0.5-pixel.y,c.near,true,c.far };
    }
    let focal = scale * 0.5 / trig::tan(c.fov * 0.00872664626);
    let delta = pupil_sample(c,lens) * c.aperture;
    let shift = delta * (focal / max(c.focus, c.near));
    let cx: f32 = width;
    return View { c.eye + r * delta.x + u * delta.y, r, u, f, width, height, focal,
                  cx * 0.5 - pixel.x + shift.x, cy * 0.5 - pixel.y - shift.y, c.near,false,c.far };
}

// A primary ray starts on the sensor plane in parallel projection.
// Its parameter is axial depth for either projection.
inline fn camera_origin(cam: const View&, x: f32, y: f32) -> float3 {
    if !cam.orthographic { return cam.eye; }
    cam.eye + cam.right * ((x-cam.cx)/cam.focal) + cam.up * ((cam.cy-y)/cam.focal)
}

inline fn camera_ray(cam: const View&, x: f32, y: f32) -> float3 {
    if cam.orthographic { return cam.forward; }
    cam.forward + cam.right * ((x - cam.cx) / cam.focal) + cam.up * ((cam.cy - y) / cam.focal)
}

// Depth is measured along the optical axis. The first pixel centre is (0,0).
fn project(cam: const View&, p: float3) -> float3 {
    let q = p - cam.eye;
    let z = dot(cam.forward, q);
    let k = if cam.orthographic { cam.focal } else { cam.focal / max(z, cam.near) };
    v(cam.cx + dot(cam.right, q) * k, cam.cy - dot(cam.up, q) * k, z)
}
