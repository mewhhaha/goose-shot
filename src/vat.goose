// Fixed-topology vertex animation textures. The first pair of texture
// rows (or part of a row) doubles as rest mesh data. Four floats per
// texel keep the streams directly uploadable as RGBA32F.
namespace vat;
import .mesh;
import .accel;
import dictionary;
import binary;
import os;

struct Limits { side: i64 = 4096, bytes: i64 = 268435456 }
enum Status { Ok, BadMesh, BadTime, Topology, Order, TextureLimit, MemoryLimit, BadLimits }
struct Report { status: Status = Status.Ok, sample: i64 = 0, vertex: i64 = -1, face: i64 = -1 }
struct Plan {
    status: Status = Status.Ok,
    width: i64 = 0, height: i64 = 0,
    texture_bytes: i64 = 0,
    file_bytes: i64 = 0,
}
root struct Clip {
    limits: Limits = Limits {},
    times: f32[>..] = [],
    ids: i32[>..] = [],
    uvs: float2[>..] = [],
    uvs1: float2[>..] = [],
    faces: int3[>..] = [],
    positions: float4[>..] = [],
    normals: float4[>..] = [],
    low: float3 = float3_0,
    high: float3 = float3_0,
    explicit_ids: bool = false,
}

fn reason(status: Status) -> const u8[:] {
    match status {
        Ok => "",
        BadMesh => "invalid vertex animation mesh, attributes or normals",
        BadTime => "vertex sample times must be finite, nonnegative and strictly increasing",
        Topology => "vertex animation topology changed",
        Order => "vertex order, stable IDs or UV layout changed",
        TextureLimit => "vertex animation exceeds texture dimensions",
        MemoryLimit => "vertex animation exceeds byte limit",
        BadLimits => "invalid vertex animation limits",
    }
}

fn estimate(vertices: i64, faces: i64, frames: i64, uv1: bool = false,
            limits: Limits = Limits {}) -> Plan {
    if limits.side < 1 || limits.side > 16384 || limits.bytes < 1 || limits.bytes > 536870912 {
        return Plan { Status.BadLimits };
    }
    if vertices < 3 || faces < 1 || frames < 1 { return Plan { Status.BadMesh }; }
    if vertices > 268435456 || frames > 268435456 { return Plan { Status.TextureLimit }; }
    if faces > 44739242 { return Plan { Status.MemoryLimit }; }
    let count = vertices*frames;
    let width = min(limits.side,max(vertices,(count+limits.side-1)/limits.side));
    let height = (count+width-1)/width;
    if height > limits.side { return Plan { Status.TextureLimit,width,height }; }
    let pixels = width*height*32;
    let attrs = if uv1 { 20 } else { 12 };
    let total = 64+4*frames+vertices*attrs+faces*12+pixels;
    let status = if total > limits.bytes { Status.MemoryLimit } else { Status.Ok };
    Plan { status,width,height,pixels,total }
}

fn plan(c: const Clip&) -> Plan {
    estimate(c.ids.len,c.faces.len,c.times.len,c.uvs1.len > 0,c.limits)
}

// A stable ID identifies a vertex across all frames. Omitting IDs declares
// the authored slots stable. Both UV sets and ordered indices must agree.
fn record(c: Clip&, mesh: const Mesh&, seconds: f32, ids: const i32[:] = []) -> Report {
    let frame = c.times.len;
    if !is_finite(seconds) || seconds < 0 || (frame > 0 && seconds <= c.times[frame-1]) {
        return Report { Status.BadTime,frame };
    }
    let n = mesh.positions.len;
    if frame > 0 && (c.ids.len != n || c.faces.len != mesh.faces.len) {
        return Report { Status.Topology,frame };
    }
    if ids.len > 0 && ids.len != n { return Report { Status.Order,frame }; }
    let shape = estimate(n,mesh.faces.len,frame+1,mesh.uvs1.len > 0,c.limits);
    if shape.status != Status.Ok { return Report { shape.status,frame }; }
    if asset::check_mesh(mesh,asset::whole_mesh(mesh)).len > 0 { return Report { Status.BadMesh,frame }; }
    if frame > 0 {
        if c.explicit_ids != (ids.len > 0) || c.uvs1.len != mesh.uvs1.len {
            return Report { Status.Order,frame };
        }
        for f,i in mesh.faces {
            if f != c.faces[i] { return Report { Status.Topology,frame,-1,i }; }
        }
    }
    var seen = dictionary<i32,i32> {};
    for uv,i in mesh.uvs {
        if !mesh_positive(length_sq(mesh.normals[i])) { return Report { Status.BadMesh,frame,i }; }
        if ids.len > 0 {
            if ids[i] < 0 || (frame == 0 && !seen.insert(ids[i],i as i32)) ||
               (frame > 0 && c.ids[i] != ids[i]) { return Report { Status.Order,frame,i }; }
        }
        if frame > 0 && (uv != c.uvs[i] || (c.uvs1.len > 0 && c.uvs1[i] != mesh.uvs1[i])) {
            return Report { Status.Order,frame,i };
        }
    }

    // Commit only after every correspondence check has passed.
    if frame == 0 {
        c.explicit_ids = ids.len > 0;
        if c.explicit_ids { c.ids.append(ids); }
        else { for i in n { c.ids.push(i as i32); } }
        c.uvs.append(mesh.uvs);
        c.uvs1.append(mesh.uvs1);
        c.faces.append(mesh.faces);
        c.low = mesh.positions[0];
        c.high = mesh.positions[0];
    }
    for p,i in mesh.positions {
        let normal = normalize(mesh.normals[i]);
        c.positions.push(float4 { p.x,p.y,p.z,1 });
        c.normals.push(float4 { normal.x,normal.y,normal.z,0 });
        c.low = min3(c.low,p);
        c.high = max3(c.high,p);
    }
    c.times.push(seconds);
    Report { sample:frame }
}

fn xyz(p: float4) -> float3 { v(p.x,p.y,p.z) }

fn sample(out: Mesh&, c: const Clip&, seconds: f32) -> bool {
    if c.times.len == 0 || !is_finite(seconds) { return false; }
    var lo: i64 = 0;
    var hi = c.times.len-1;
    while hi-lo > 1 {
        let m = (lo+hi)/2;
        if seconds < c.times[m] { hi = m; } else { lo = m; }
    }
    let t: f32 = if hi == lo { 0.0 } else { clamp((seconds-c.times[lo])/(c.times[hi]-c.times[lo]),0.0,1.0) };
    out.positions.clear();
    out.normals.clear();
    out.uvs.clear();
    out.uvs1.clear();
    out.colors.clear();
    out.faces.clear();
    out.uvs.append(c.uvs);
    out.uvs1.append(c.uvs1);
    out.faces.append(c.faces);
    for i in c.ids.len {
        let a = lo*c.ids.len+i;
        let b = hi*c.ids.len+i;
        let n = xyz(c.normals[a]);
        let mixed = lerp(n,xyz(c.normals[b]),t);
        // A weighted sum preserves both stored endpoints even if the
        // difference between far-apart poses loses precision or overflows.
        out.positions.push(xyz(c.positions[a])*(1-t)+xyz(c.positions[b])*t);
        out.normals.push(if length_sq(mixed) > 1e-12 { normalize(mixed) } else { n });
    }
    true
}

fn valid(c: const Clip&) -> bool {
    let n = c.ids.len;
    if n == 0 || c.times.len == 0 || c.uvs.len != n || (c.uvs1.len > 0 && c.uvs1.len != n) ||
       c.positions.len != n*c.times.len || c.normals.len != c.positions.len { return false; }
    for t,i in c.times {
        if !is_finite(t) || t < 0 || (i > 0 && t <= c.times[i-1]) { return false; }
    }
    var seen = dictionary<i32,i32> {};
    for id,i in c.ids { if id < 0 || !seen.insert(id,i as i32) { return false; } }
    for f in c.faces { if min(f.x,min(f.y,f.z)) < 0 || max(f.x,max(f.y,f.z)) >= n { return false; } }
    for uv in c.uvs { if !is_finite(uv.x) || !is_finite(uv.y) { return false; } }
    for uv in c.uvs1 { if !is_finite(uv.x) || !is_finite(uv.y) { return false; } }
    var low = xyz(c.positions[0]);
    var high = low;
    for p,i in c.positions {
        let n0 = c.normals[i];
        let normal = xyz(n0);
        if p.w != 1 || n0.w != 0 || !mesh_finite(xyz(p)) || !mesh_finite(normal) ||
           abs(length_sq(normal)-1) > 0.00001 { return false; }
        low = min3(low,xyz(p));
        high = max3(high,xyz(p));
    }
    low == c.low && high == c.high
}

fn encode(out: u8[>..]&, c: const Clip&) -> const u8[:] {
    let info = plan(c);
    if info.status != Status.Ok { return reason(info.status); }
    if !valid(c) { return "inconsistent vertex animation streams"; }
    out.clear();
    out.append("GSVAT001");
    for value in [c.ids.len,c.faces.len,c.times.len,info.width,info.height] {
        binary::write_u32le(out,value as u32);
    }
    binary::write_u32le(out,(c.uvs1.len > 0) as u32);
    for p in [c.low,c.high] {
        binary::write_f32le(out,p.x);
        binary::write_f32le(out,p.y);
        binary::write_f32le(out,p.z);
    }
    binary::write_u32le(out,(info.file_bytes-info.texture_bytes) as u32);
    binary::write_u32le(out,info.file_bytes as u32);
    out.append(bytes_of(c.times[..]));
    out.append(bytes_of(c.ids[..]));
    out.append(bytes_of(c.uvs[..]));
    out.append(bytes_of(c.uvs1[..]));
    out.append(bytes_of(c.faces[..]));
    out.append(bytes_of(c.positions[..]));
    out.resize(info.file_bytes-info.texture_bytes/2,0);
    out.append(bytes_of(c.normals[..]));
    out.resize(info.file_bytes,0);
    ""
}

fn save(path: const u8[:], c: const Clip&) -> const u8[:] {
    var data: u8[>..] = [];
    let err = encode(data,c);
    if err.len > 0 { return err; }
    if !write_file_atomic(path,data) { return "could not publish vertex animation"; }
    ""
}
