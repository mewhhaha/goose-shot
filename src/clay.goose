// Persistent negative-inside scalar field. A brush writes only the voxels
// in its spherical footprints. Sequential dabs share a sparse undo log.
namespace clay;
import .sdf;

struct Grid {
    lo: float3 = float3 { -1.5,-1.5,-1.5 },
    hi: float3 = float3 { 1.5,1.5,1.5 },
    voxel: f32 = 0.05,
    feature: f32 = 0, // narrowest detail to preserve, in scene units
}

struct Plan {
    grid: Grid = Grid {},
    nx: i64 = 0, ny: i64 = 0, nz: i64 = 0, // sample counts including the high edge
    step: float3 = float3_0,
    samples: i64 = 0,
    bytes: i64 = 0,           // base, live field and mask
    plane_bytes: i64 = 0,     // surface-net working indices
    thin: bool = false,
}

enum Tool { Add, Carve, Smooth, Pull, Mask, Unmask }

struct Plane {
    normal: float3 = float3_0, // zero disables
    offset: f32 = 0,          // signed distance from origin along unit normal
}

struct Brush {
    tool: Tool,
    radius: f32 = 0.3,
    strength: f32 = 0.5,
    falloff: f32 = 0.85,      // fraction of radius occupied by smooth feather
    spacing: f32 = 0.33,      // maximum stamp interval as a fraction of radius
    mirror: Plane = Plane {},
    mirror2: Plane = Plane {},
    mirror3: Plane = Plane {},
}

struct Change { index: i64, before: f32, after: f32 }

struct Stroke {
    brush: Brush,
    first_point: i64, points: i64,
    first_change: i64, changes: i64,
    dabs: i64, visited: i64,
    tag: u64,
}

root struct Session {
    layout: Plan = Plan {},
    base: f32[>..] = [],
    distance: f32[>..] = [],
    mask: f32[>..] = [],
    strokes: Stroke[>..] = [],
    points: float3[>..] = [],
    changes: Change[>..] = [],
    cursor: i64 = 0,
    limit: i64 = 0,
    tag: u64 = 0,
}

root struct Checkpoint {
    distance: f32[>..] = [],
    mask: f32[>..] = [],
    cursor: i64 = 0,
    tag: u64 = 0,
}

// Subtracting the half extent before scaling gives equal and opposite
// offsets across a symmetry plane, even for decimal voxel sizes.
inline fn sample_position(low: f32, high: f32, step: f32, cells: i64, i: i64) -> f32 {
    if i == 0 { return low; }
    if i == cells { return high; }
    (low*0.5+high*0.5)+(2*i-cells)*(0.5*step)
}

fn distinct(low: f32, high: f32, step: f32, cells: i64) -> bool {
    var previous = low;
    for i in 1..cells+1 {
        let next = sample_position(low,high,step,cells,i);
        if !(next > previous) { return false; }
        previous = next;
    }
    true
}

fn plan(g: Grid) -> Plan,bool {
    if !mesh_finite(g.lo) || !mesh_finite(g.hi) || !mesh_positive(g.voxel)
        || !(g.feature >= 0 && is_finite(g.feature)) { return Plan {},false; }
    let size = g.hi-g.lo;
    let n = size/g.voxel;
    if !(n.x >= 2 && n.y >= 2 && n.z >= 2 && n.x <= 2048 && n.y <= 2048 && n.z <= 2048) {
        return Plan {},false;
    }
    let x = ceil(n.x) as i64;
    let y = ceil(n.y) as i64;
    let z = ceil(n.z) as i64;
    let count = (x+1)*(y+1)*(z+1);
    let step = size/v(x,y,z);
    if count > 2147483647 || !mesh_finite(step) || !mesh_positive(length_sq(step))
        || !distinct(g.lo.x,g.hi.x,step.x,x) || !distinct(g.lo.y,g.hi.y,step.y,y)
        || !distinct(g.lo.z,g.hi.z,step.z,z) {
        return Plan {},false;
    }
    let thin = g.feature > 0 && 2*max(step.x,max(step.y,step.z)) > g.feature;
    return Plan { g,x+1,y+1,z+1,step,count,count*12,x*y*8,thin },true;
}

inline fn index(p: const Plan&, x: i64, y: i64, z: i64) -> i64 { x+p.nx*(y+p.ny*z) }

inline fn point(p: const Plan&, x: i64, y: i64, z: i64) -> float3 {
    let g = p.grid;
    v(sample_position(g.lo.x,g.hi.x,p.step.x,p.nx-1,x),sample_position(g.lo.y,g.hi.y,p.step.y,p.ny-1,y),
      sample_position(g.lo.z,g.hi.z,p.step.z,p.nz-1,z))
}

inline fn rim(p: const Plan&, x: i64, y: i64, z: i64) -> bool {
    x == 0 || y == 0 || z == 0 || x+1 == p.nx || y+1 == p.ny || z+1 == p.nz
}

fn valid(s: const Session&) -> bool {
    let n = s.layout.samples;
    return n > 0 && s.base.len == n && s.distance.len == n && s.mask.len == n
        && s.cursor >= 0 && s.cursor <= s.strokes.len;
}

fn start(s: Session&, p: Plan, values: const f32[:], limit: i64) {
    s.layout = p;
    s.limit = limit;
    s.base.clear();
    s.base.append(values);
    s.distance.clear();
    s.distance.append(values);
    s.mask.clear();
    s.mask.resize(p.samples,0);
    s.strokes.clear();
    s.points.clear();
    s.changes.clear();
    s.cursor = 0;
    s.tag = hash_combine(::hash(bytes_of(s.base[..])),::hash(bytes_of([p.grid])));
}

// Sample a user field exactly once. Leave an exterior shell of positive
// samples around the sculpture so extraction can produce closed surfaces.
fn field<F>(s: Session&, g: Grid, max_bytes: i64 = 268435456) -> const u8[:] {
    let p,ok = plan(g);
    if !ok || p.bytes > max_bytes { return "invalid or over-budget clay volume"; }
    var data: f32[>..] = [];
    data.resize(p.samples,0);
    for z in p.nz {
        for y in p.ny {
            for x in p.nx {
                let d: f32 = F(point(p,x,y,z));
                if !is_finite(d) || (d <= 0 && rim(p,x,y,z)) { return "invalid or clipped clay field"; }
                data[index(p,x,y,z)] = d;
            }
        }
    }
    start(s,p,data,max_bytes);
    return "";
}

fn sphere(s: Session&, g: Grid, center: float3, radius: f32,
          max_bytes: i64 = 268435456) -> const u8[:] {
    if !mesh_positive(radius) || !mesh_finite(center) { return "invalid clay sphere"; }
    let a = center-g.lo;
    let b = g.hi-center;
    if min(a.x,b.x) <= radius || min(a.y,b.y) <= radius || min(a.z,b.z) <= radius {
        return "sphere outside clay grid";
    }
    return field(s,g,max_bytes) { pt => sdf::sphere(pt-center,radius) };
}

fn interpolate(p: const Plan&, data: const f32[:], q: float3) -> f32 {
    let cell = (q-p.grid.lo)/p.step;
    let x = clamp(cell.x,0.0,(p.nx-1) as f32);
    let y = clamp(cell.y,0.0,(p.ny-1) as f32);
    let z = clamp(cell.z,0.0,(p.nz-1) as f32);
    let ix = min(p.nx-2,floor(x) as i64);
    let iy = min(p.ny-2,floor(y) as i64);
    let iz = min(p.nz-2,floor(z) as i64);
    let a = index(p,ix,iy,iz);
    let b = a+p.nx;
    let c = a+p.nx*p.ny;
    let d = c+p.nx;
    let low = lerp(lerp(data[a],data[a+1],x-ix),lerp(data[b],data[b+1],x-ix),y-iy);
    let high = lerp(lerp(data[c],data[c+1],x-ix),lerp(data[d],data[d+1],x-ix),y-iy);
    return lerp(low,high,z-iz);
}

fn sample(s: const Session&, q: float3) -> f32 {
    if !valid(s) || !mesh_finite(q) { return 0; }
    return interpolate(s.layout,s.distance,q);
}

fn masked(t: Tool) -> bool { t == Tool.Mask || t == Tool.Unmask }

fn valid(b: Brush) -> bool {
    if !(mesh_positive(b.radius) && mesh_positive(b.radius*b.radius)
        && b.strength > 0 && b.strength <= 1 && b.falloff >= 0 && b.falloff <= 1
        && b.spacing >= 0.01 && b.spacing <= 1 && mesh_positive(b.radius*b.spacing)) { return false; }
    let planes = [b.mirror,b.mirror2,b.mirror3];
    for p,i in planes {
        if !is_finite(p.offset) || !mesh_finite(p.normal) { return false; }
        if p.normal == float3_0 { continue; }
        if !mesh_positive(length_sq(p.normal)) { return false; }
        for earlier in planes[..i] {
            if earlier.normal != float3_0 && abs(dot(normalize(earlier.normal),normalize(p.normal))) > 0.00001 {
                return false;
            }
        }
    }
    return true;
}

struct Dab { center: float3, move: float3 }

fn influence(d: f32, b: const Brush&) -> f32 {
    if b.falloff == 0 { return b.strength; }
    let w = min(1.0,(1-d/b.radius)/b.falloff);
    return b.strength*w*w*(3-2*w);
}

fn target(s: const Session&, b: const Brush&, q: float3, move: float3, i: i64, w: f32) -> f32 {
    let d = s.distance[i];
    let mask = s.mask[i];
    let a = w*(1-mask);
    match b.tool {
        Add => d-b.radius*a,
        Carve => d+b.radius*a,
        Mask => max(mask,w),
        Unmask => min(mask,1-w),
        Smooth => {
            let nx = s.layout.nx;
            let plane = nx*s.layout.ny;
            let mean = ((s.distance[i-1]+s.distance[i+1])+(s.distance[i-nx]+s.distance[i+nx])
                       +(s.distance[i-plane]+s.distance[i+plane]))/6;
            return lerp(d,mean,a);
        },
        Pull => if move == float3_0 || a == 0 { d } else { interpolate(s.layout,s.distance,q-move*a) },
    }
}

fn bounds(c: f32, low: f32, step: f32, n: i64, r: f32) -> i64,i64 {
    let a = clamp((c-r-low)/step,0.0,n as f32);
    let b = clamp((c+r-low)/step+1,0.0,n as f32);
    return floor(a) as i64,ceil(b) as i64;
}

fn apply(s: Session&, mask: bool, log: const Change[:], reverse: bool) {
    for j in log.len {
        let c = log[if reverse { log.len-1-j } else { j }];
        let value = if reverse { c.before } else { c.after };
        if mask { s.mask[c.index] = value; } else { s.distance[c.index] = value; }
    }
}

// For overlapping mirrored footprints, the nearest dab owns the voxel.
// Tied pull vectors are averaged, keeping the symmetry plane stationary.
fn dab(s: Session&, rec: Stroke&, input: Dab, log: Change[>..]&, capacity: i64) -> const u8[:] {
    let p = s.layout;
    let b = rec.brush;
    var copies: Dab[..8] = [input];
    for plane in [b.mirror,b.mirror2,b.mirror3] {
        if plane.normal == float3_0 { continue; }
        let n = normalize(plane.normal);
        let count = copies.len;
        for i in count {
            let q = copies[i];
            let center = q.center-n*(2*(dot(n,q.center)-plane.offset));
            let move = q.move-n*(2*dot(n,q.move));
            if !mesh_finite(center) || !mesh_finite(move) { return "invalid reflected stroke"; }
            copies.push(Dab { center,move });
        }
    }
    let start = log.len;
    for stamp,k in copies {
        let c = stamp.center;
        let x0,x1 = bounds(c.x,p.grid.lo.x,p.step.x,p.nx,b.radius);
        let y0,y1 = bounds(c.y,p.grid.lo.y,p.step.y,p.ny,b.radius);
        let z0,z1 = bounds(c.z,p.grid.lo.z,p.step.z,p.nz,b.radius);
        rec.visited += (x1-x0)*(y1-y0)*(z1-z0);
        if rec.visited > 100000000 { return "clay stroke exceeds work budget"; }
        for z in z0..z1 {
            for y in y0..y1 {
                for x in x0..x1 {
                    let i = index(p,x,y,z);
                    if !masked(b.tool) && s.mask[i] == 1 { continue; }
                    let q = point(p,x,y,z);
                    let d = length_sq(q-c);
                    if d >= b.radius*b.radius { continue; }
                    var move = stamp.move;
                    var ties = 1;
                    var winner = true;
                    for other,j in copies {
                        if j == k { continue; }
                        let r = length_sq(q-other.center);
                        if r < d || (r == d && j < k) { winner = false; break; }
                        if r == d { ties++; move += other.move; }
                    }
                    if !winner { continue; }
                    let edge = rim(p,x,y,z);
                    if b.tool == Tool.Smooth && edge { continue; }
                    let w = influence(sqrt(d),b);
                    let before = if masked(b.tool) { s.mask[i] } else { s.distance[i] };
                    let after = target(s,b,q,move/ties,i,w);
                    if !is_finite(after) || (edge && !masked(b.tool) && after <= 0) { return "stroke clips clay domain"; }
                    if before != after {
                        if log.len >= capacity { return "clay history exceeds byte budget"; }
                        log.push(Change { i,before,after });
                    }
                }
            }
        }
    }
    // Smooth and pull read only pre-dab values, even at mirror overlaps.
    apply(s,masked(b.tool),log[start..],false);
    rec.dabs++;
    rec.changes = log.len;
    return "";
}

fn signature(s: const Session&, cursor: i64) -> u64 {
    if cursor == 0 { s.tag } else { s.strokes[cursor-1].tag }
}

fn stroke(s: Session&, b: Brush, path: const float3[:]) -> const u8[:] {
    if !valid(s) || !valid(b) || path.len == 0 || path.len > 65536 || (b.tool == Tool.Pull && path.len < 2) {
        return "invalid clay session, brush or stroke path";
    }
    var count = 0;
    for q,i in path {
        if !mesh_finite(q) { return "invalid clay stroke point"; }
        if i == 0 { continue; }
        let steps = ceil(length(q-path[i-1])/(b.radius*b.spacing));
        if !(steps <= 65536) { return "excessive stamp count"; }
        count += steps as i64;
    }
    if count > 65536 || (b.tool == Tool.Pull && count == 0) { return "invalid clay stroke length"; }
    let first = if s.cursor == s.strokes.len { s.changes.len } else { s.strokes[s.cursor].first_change };
    let start = if s.cursor == s.strokes.len { s.points.len } else { s.strokes[s.cursor].first_point };
    let fixed = s.layout.bytes+(s.cursor+1)*160+(start+path.len)*12+first*16;
    if fixed > s.limit { return "clay history exceeds byte budget"; }
    let budget = (s.limit-fixed)/16;
    let key = hash_combine(signature(s,s.cursor),::hash(bytes_of([b])));
    var rec = Stroke { b,start,path.len,first,0,0,0,hash_combine(key,::hash(bytes_of(path))) };
    var log: Change[>..] = [];
    if b.tool != Tool.Pull {
        let err = dab(s,rec,Dab { path[0],float3_0 },log,budget);
        if err != "" { return err; }
    }
    for i in 1..path.len {
        let a = path[i-1];
        let steps = ceil(length(path[i]-a)/(b.radius*b.spacing)) as i64;
        var prev = a;
        for j in steps {
            let pt = lerp(a,path[i],(j+1)/(steps as f32));
            let center = if b.tool == Tool.Pull { (pt+prev)*0.5 } else { pt };
            let err = dab(s,rec,Dab { center,pt-prev },log,budget);
            if err != "" {
                apply(s,masked(b.tool),log[..rec.changes],true);
                return err;
            }
            prev = pt;
        }
    }
    s.strokes.resize(s.cursor);
    s.points.resize(start);
    s.changes.resize(first);
    s.points.append(path);
    s.changes.append(log);
    s.strokes.push(rec);
    s.cursor++;
    return "";
}

fn undo(s: Session&) -> bool {
    if !valid(s) || s.cursor == 0 { return false; }
    s.cursor--;
    let rec = s.strokes[s.cursor];
    let start = rec.first_change;
    for j in rec.changes {
        let c = s.changes[start+rec.changes-1-j];
        if masked(rec.brush.tool) { s.mask[c.index] = c.before; } else { s.distance[c.index] = c.before; }
    }
    return true;
}

fn redo(s: Session&) -> bool {
    if !valid(s) || s.cursor == s.strokes.len { return false; }
    let rec = s.strokes[s.cursor];
    for j in rec.changes {
        let c = s.changes[rec.first_change+j];
        if masked(rec.brush.tool) { s.mask[c.index] = c.after; } else { s.distance[c.index] = c.after; }
    }
    s.cursor++;
    return true;
}

fn checkpoint(dst: Checkpoint&, s: const Session&) {
    dst.distance.clear();
    dst.distance.append(s.distance);
    dst.mask.clear();
    dst.mask.append(s.mask);
    dst.cursor = s.cursor;
    dst.tag = signature(s,s.cursor);
}

fn restore(s: Session&, saved: const Checkpoint&) -> bool {
    if !valid(s) || saved.cursor < 0 || saved.cursor > s.strokes.len || saved.tag != signature(s,saved.cursor)
        || saved.distance.len != s.distance.len || saved.mask.len != s.mask.len { return false; }
    s.cursor = saved.cursor;
    s.distance.clear();
    s.distance.append(saved.distance);
    s.mask.clear();
    s.mask.append(saved.mask);
    return true;
}
