namespace multires;
import .multires;
import os;
import binary;

// A project stores only the cage, subdivision rules and sparse local detail.
// Connectivity, hard normal fans and the preview mesh are regenerated.
let FORMAT = "GSMRES01";

fn vec(out: u8[>..]&, p: float3) {
    binary::write_f32le(out,p.x);
    binary::write_f32le(out,p.y);
    binary::write_f32le(out,p.z);
}

fn save(s: const Stack&, base: const cage::Model&, path: const u8[:]) -> const u8[:] {
    if s.details.len > 4294967295 { return "too many detail samples to save"; }
    // A gain or cage edit may fold detail above the current preview level.
    // Apply the same reconstruction check as load before replacing a file.
    var check = cage::Model {};
    let issue = evaluate(check,base,s,s.config.level);
    if issue != "" { return issue; }
    var out: u8[>..] = [];
    out.append(FORMAT);
    var flags: i64 = 0;
    if base.has_uv1 { flags += 1; }
    if base.has_colors { flags += 2; }
    if s.config.boundary == subdivision::Boundary.Pinned { flags += 4; }
    for n in [flags,s.config.level,base.points.len,base.faces.len,base.corners.len,
              s.creases.len,s.layers.len,s.details.len] { binary::write_u32le(out,n as u32); }
    for p in base.points { vec(out,p); }
    for f in base.faces {
        binary::write_u32le(out,f.count as u32);
        binary::write_i64le(out,f.material);
    }
    for &c in base.corners {
        binary::write_u32le(out,c.vertex as u32);
        binary::write_f32le(out,c.uv.x);
        binary::write_f32le(out,c.uv.y);
        vec(out,c.normal);
        for f in [c.uv1.x,c.uv1.y,c.color.x,c.color.y,c.color.z,c.color.w] { binary::write_f32le(out,f); }
    }
    for c in s.creases {
        binary::write_u32le(out,c.edge.a as u32);
        binary::write_u32le(out,c.edge.b as u32);
        binary::write_f32le(out,c.sharpness);
    }
    for l in s.layers {
        binary::write_u32le(out,l.level as u32);
        binary::write_u32le(out,l.count as u32);
        binary::write_f32le(out,l.gain);
    }
    for d in s.details {
        binary::write_u32le(out,d.point as u32);
        binary::write_u32le(out,d.axis as u32);
        vec(out,d.vector);
    }
    let checksum = ::hash(out[..]);
    binary::write_u64le(out,checksum);
    if !write_file_atomic(path,out) { return "unable to write detail project"; }
    return "";
}

fn count(data: const u8[:], at: i64) -> i64 { binary::u32le(data,at) as i64 }
fn scalar(data: const u8[:], at: i64) -> f32 { binary::f32_of_bits(binary::u32le(data,at)) }
fn vector(data: const u8[:], at: i64) -> float3 {
    v(scalar(data,at),scalar(data,at+4),scalar(data,at+8))
}

// Budgets come from the caller, never the input file. Verify record counts
// before indexing or allocating and reconstruct all layers before publishing.
fn load(s: Stack&, base: cage::Model&, path: const u8[:],
        var limits: subdivision::Settings = subdivision::Settings {}) -> const u8[:] {
    var info: i64[6] = [0;6];
    var data: u8[>..] = [];
    if wt_stat(path,info) == 0 || info[1] < 48 || info[1] > limits.max_bytes ||
       !read_file(path,data) || data.len != info[1] {
        return "unable to read detail project within byte limit";
    }
    let end = data.len-8;
    if data[..8] != FORMAT || ::hash(data[..end]) != binary::u64le(data,end) {
        return "unknown or damaged detail project";
    }
    let flags = count(data,8);
    limits.level = count(data,12);
    limits.boundary = if (flags&4) != 0 { subdivision::Boundary.Pinned } else { subdivision::Boundary.Smooth };
    let points = count(data,16);
    let faces = count(data,20);
    let corners = count(data,24);
    let edges = count(data,28);
    let layers = count(data,32);
    let details = count(data,36);
    if flags > 7 || limits.level < 1 || limits.level > 32 || points > limits.max_points ||
       faces > limits.max_faces || corners < faces*3 || corners > limits.max_faces ||
       edges > corners || layers > limits.level || 40+12*points+12*faces+48*corners+12*edges+12*layers+20*details != end {
        return "invalid detail project records";
    }
    var next = cage::Model {};
    next.has_uv1 = (flags&1) != 0;
    next.has_colors = (flags&2) != 0;
    var at: i64 = 40;
    for i in points {
        next.points.push(vector(data,at));
        at += 12;
    }
    var first: i64 = 0;
    for i in faces {
        let n = count(data,at);
        if n < 3 || n > corners-first { return "invalid detail polygon"; }
        next.faces.push(cage::Face { first,n,binary::u64le(data,at+4) as! i64 });
        first += n;
        at += 12;
    }
    if first != corners { return "unexpected detail corners"; }
    for i in corners {
        let uv = float2 { scalar(data,at+4),scalar(data,at+8) };
        let uv1 = float2 { scalar(data,at+24),scalar(data,at+28) };
        let color = float4 { scalar(data,at+32),scalar(data,at+36),scalar(data,at+40),scalar(data,at+44) };
        next.corners.push(cage::Corner { count(data,at),uv,vector(data,at+12),uv1,color });
        at += 48;
    }
    let geometry = cage::seal(next);
    if geometry != "" { return geometry; }
    var creases: subdivision::Crease[>..] = [];
    for i in edges {
        let e = cage::Pair { count(data,at),count(data,at+4) };
        creases.push(subdivision::Crease { e,scalar(data,at+8) });
        at += 12;
    }
    var pending = Stack {};
    let issue = begin(pending,next,limits,creases);
    if issue != "" { return issue; }
    var offset: i64 = 0;
    for i in layers {
        let n = count(data,at+4);
        pending.layers.push(Layer { count(data,at),offset,n,scalar(data,at+8) });
        offset += n;
        at += 12;
    }
    for i in details {
        pending.details.push(Detail { count(data,at),count(data,at+4),vector(data,at+8) });
        at += 20;
    }
    var check = cage::Model {};
    let error = evaluate(check,next,pending,limits.level);
    if error != "" { return error; }
    let init = begin(s,next,limits,creases);
    if init != "" { return init; }
    s.layers.append(pending.layers);
    s.details.append(pending.details);
    cage::copy(base,next);
    return "";
}
