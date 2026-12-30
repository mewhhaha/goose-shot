namespace clay;
import .clay;
import os;
import binary;

// Replayable project format. Store the sampled base and editable commands.
// Voxel deltas, masks and checkpoints can all be regenerated from these.
let FORMAT = "GSCLAY01";
let TOOLS = [Tool.Add,Tool.Carve,Tool.Smooth,Tool.Pull,Tool.Mask,Tool.Unmask];

fn write_vec(out: u8[>..]&, p: float3) {
    binary::write_f32le(out,p.x);
    binary::write_f32le(out,p.y);
    binary::write_f32le(out,p.z);
}

fn save(s: const Session&, path: const u8[:]) -> const u8[:] {
    if !valid(s) || s.strokes.len > 4294967295 { return "invalid clay session"; }
    var out: u8[>..] = [];
    out.append(FORMAT);
    let g = s.layout.grid;
    write_vec(out,g.lo);
    write_vec(out,g.hi);
    binary::write_f32le(out,g.voxel);
    binary::write_f32le(out,g.feature);
    binary::write_u32le(out,s.strokes.len as u32);
    binary::write_u32le(out,s.cursor as u32);
    for value in s.base { binary::write_f32le(out,value); }
    for rec in s.strokes {
        let b = rec.brush;
        for tool,i in TOOLS {
            if tool == b.tool { binary::write_u32le(out,i as u32); }
        }
        for f in [b.radius,b.strength,b.falloff,b.spacing] { binary::write_f32le(out,f); }
        for p in [b.mirror,b.mirror2,b.mirror3] {
            write_vec(out,p.normal);
            binary::write_f32le(out,p.offset);
        }
        binary::write_u32le(out,rec.points as u32);
        for q in s.points[rec.first_point..rec.first_point+rec.points] { write_vec(out,q); }
    }
    let checksum = ::hash(out[..]);
    binary::write_u64le(out,checksum);
    if !write_file_atomic(path,out) { return "unable to write clay project"; }
    return "";
}

fn publish(dst: Session&, src: const Session&) {
    dst.layout = src.layout;
    dst.cursor = src.cursor;
    dst.limit = src.limit;
    dst.tag = src.tag;
    dst.base.clear();
    dst.base.append(src.base);
    dst.mask.clear();
    dst.mask.append(src.mask);
    dst.distance.clear();
    dst.distance.append(src.distance);
    dst.strokes.clear();
    dst.strokes.append(src.strokes);
    dst.points.clear();
    dst.points.append(src.points);
    dst.changes.clear();
    dst.changes.append(src.changes);
}

// Callers check the length of each complete header and array first.
fn number(data: const u8[:], at: i64) -> f32 {
    binary::f32_of_bits(binary::u32le(data,at))
}

fn vector(data: const u8[:], at: i64) -> float3 {
    v(number(data,at),number(data,at+4),number(data,at+8))
}

fn plane_at(data: const u8[:], at: i64) -> Plane {
    Plane { vector(data,at),number(data,at+12) }
}

fn load(s: Session&, path: const u8[:], max_bytes: i64 = 268435456) -> const u8[:] {
    var data: u8[>..] = [];
    var info: i64[6] = [0; 6];
    if wt_stat(path,info) == 0 || info[1] < 56 || info[1]-56 > max_bytes ||
       !read_file(path,data) || info[1] != data.len { return "unable to read clay project within budget"; }
    let end = data.len-8;
    if data[..8] != FORMAT || ::hash(data[..end]) != binary::u64le(data,end) {
        return "unknown or damaged clay project";
    }
    let g = Grid { vector(data,8),vector(data,20),number(data,32),number(data,36) };
    let count = binary::u32le(data,40) as i64;
    let cursor = binary::u32le(data,44) as i64;
    let p,ok = plan(g);
    if !ok || p.bytes+172*count > max_bytes || cursor > count || 48+4*p.samples+84*count > end {
        return "invalid clay project size or history";
    }
    var next = Session {};
    var at = 48;
    var values: f32[>..] = [];
    for z in p.nz {
        for y in p.ny {
            for x in p.nx {
                let d = number(data,at);
                if !is_finite(d) || (d <= 0 && rim(p,x,y,z)) { return "invalid project base"; }
                values.push(d);
                at += 4;
            }
        }
    }
    start(next,p,values,max_bytes);
    var points: float3[>..] = [];
    for i in count {
        if at+72 > end { return "truncated clay command"; }
        let tool = binary::u32le(data,at);
        let n = binary::u32le(data,at+68) as i64;
        if tool >= TOOLS.len || n > 65536 || at+72+12*n > end { return "invalid clay command"; }
        let b = Brush { TOOLS[tool],number(data,at+4),number(data,at+8),number(data,at+12),number(data,at+16),
                        plane_at(data,at+20),plane_at(data,at+36),plane_at(data,at+52) };
        at += 72;
        points.clear();
        for j in n {
            points.push(vector(data,at));
            at += 12;
        }
        let err = stroke(next,b,points);
        if err != "" { return err; }
    }
    if at != end { return "unexpected data after clay commands"; }
    while next.cursor > cursor { assert(undo(next)); }
    publish(s,next);
    return "";
}

fn replay(next: Session&, src: const Session&, index: i64, replacement: Brush, path: const float3[:]) -> const u8[:] {
    for rec,i in src.strokes {
        let err = if i == index { stroke(next,replacement,path) }
                  else { stroke(next,rec.brush,src.points[rec.first_point..rec.first_point+rec.points]) };
        if err != "" { return err; }
    }
    while next.cursor > src.cursor { assert(undo(next)); }
    return "";
}

// Rebuild dependent strokes including the redo branch before committing.
fn replace(s: Session&, index: i64, b: Brush, path: const float3[:]) -> const u8[:] {
    if !valid(s) || index < 0 || index >= s.strokes.len { return "invalid clay command index"; }
    var next = Session {};
    start(next,s.layout,s.base,s.limit);
    let err = replay(next,s,index,b,path);
    if err != "" { return err; }
    publish(s,next);
    return "";
}

fn resample(dst: Session&, src: const Session&, voxel: f32, max_bytes: i64 = 268435456) -> const u8[:] {
    if !valid(src) { return "invalid clay session"; }
    var g = src.layout.grid;
    g.voxel = voxel;
    var next = Session {};
    let p,ok = plan(g);
    if !ok || p.bytes > max_bytes { return "invalid or over-budget clay volume"; }
    if p.nx == src.layout.nx && p.ny == src.layout.ny && p.nz == src.layout.nz {
        // Decimal step sizes can map a sampled coordinate just off its
        // own cell. Keep exact source values on an unchanged lattice.
        start(next,p,src.base,max_bytes);
    } else {
        let issue = field(next,g,max_bytes) { q => interpolate(src.layout,src.base,q) };
        if issue != "" { return issue; }
    }
    let err = replay(next,src,-1,Brush { Tool.Add },[]);
    if err != "" { return err; }
    publish(dst,next);
    return "";
}
