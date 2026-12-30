namespace groom;
import .groom_motion;

struct Volume {
    carry: f32 = 0.75,   // fraction of rigid root motion carried down a strand
    spacing: f32 = 0,    // desired centreline distance between different guides
    strength: f32 = 0.68,
    passes: i64 = 2,
    budget: i64 = 262144, // candidate pairs per step, across all passes
}
enum Status { Ok, BadMotion, BadSettings, RootInside, InvalidPose }
struct Report {
    status: Status = Status.Ok,
    guide: i64 = -1,
    checked: i64 = 0,
    contacts: i64 = 0,
    truncated: bool = false,
    drift: f32 = 0,
    stretch: f32 = 0,     // largest absolute relative change in link length
    penetration: f32 = 0, // depth inside a solid including guide radius
    speed: f32 = 0,
    squeeze: f32 = 0,     // largest requested pair correction
}
struct Link { guide: i64, tip: i64, free: bool, lo: float3, hi: float3 }
struct Push { move: float3 = float3_0, count: i64 = 0 }
root struct Driver {
    dynamics: Dynamics = Dynamics {},
    volume: Volume = Volume {},
    previous: rig::Pose[>..] = [],
    frames: rig::Pose[>..] = [],
    roots: rig::Pose[>..] = [],
    bodies: bone::Capsule[>..] = [],
    points: float3[>..] = [],
    base: float3[>..] = [],
    links: Link[>..] = [],
    changes: Push[>..] = [],
    tick: i64 = -1,
    revision: u64 = 0,
    sample_time: f32 = 0,
    cached: Report = Report {},
    cached_dynamics: Dynamics = Dynamics {},
    cached_volume: Volume = Volume {},
    posed: bool = false,
    tightened: i64 = 0,
}

fn push(changes: Push[:], tip: i64, amount: float3, weight: f32) {
    if weight == 0 { return; }
    changes[tip].move += amount*weight;
    changes[tip].count++;
}

// A distance constraint on the closest points of two full line segments.
// Inverse mass is one except at fixed roots. At exact coincidence use
// a stable perpendicular so two coincident comb strokes can separate.
fn pair(d: Driver&, a: const Link&, b: const Link&, result: Report&, strength: f32) {
    let x = d.points[a.tip-1];
    let u = d.points[a.tip]-x;
    let y = d.points[b.tip-1];
    let z = d.points[b.tip];
    let w = z-y;
    let s = garment::approach(x,u,y,z);
    let at = x+u*s;
    let t = clamp(dot(at-y,w)/max(length_sq(w),1e-20),0.0,1.0);
    let delta = at-(y+w*t);
    let size = length_sq(delta);
    let gap = d.volume.spacing;
    if size >= gap*gap { return; }
    let from: f32 = if a.free { 1-s } else { 0.0 };
    let other: f32 = if b.free { 1-t } else { 0.0 };
    let weight = from*from+s*s+other*other+t*t;
    // Two locked roots may coincide. Repel their first free endpoints.
    if weight < 1e-6 {
        let v0 = d.points[a.tip]-d.points[b.tip];
        if length_sq(v0) >= gap*gap { return; }
        let n = mesh_unit(v0,transverse(normalize(u)));
        let amount = (gap-length(v0))*strength;
        push(d.changes[..],a.tip,n*amount,0.5);
        push(d.changes[..],b.tip,n*amount,-0.5);
        result.contacts++;
        result.squeeze = max(result.squeeze,amount);
        return;
    }
    let dist = sqrt(size);
    let n = if dist > 1e-8 { delta/dist } else { mesh_unit(cross(u,w),transverse(normalize(u))) };
    let amount = (gap-dist)*strength;
    let correction = n*(amount/max(weight,0.25));
    let changes = d.changes[..];
    push(changes,a.tip-1,correction,from);
    push(changes,a.tip,correction,s);
    push(changes,b.tip-1,correction,-other);
    push(changes,b.tip,correction,-t);
    result.contacts++;
    result.squeeze = max(result.squeeze,amount);
}

// A stable X sweep avoids an all-pairs list. The budget counts even
// rejected neighbours, bounding work for an unusually dense clump.
fn spread(d: Driver&, s: const State&, result: Report&, strength: f32) {
    let gap = d.volume.spacing;
    d.links.clear();
    d.changes.clear();
    d.changes.resize(s.knots.len,Push {});
    for g,i in s.guides {
        for j in 1..g.count {
            let tip = g.first+j;
            let a = d.points[tip-1];
            let b = d.points[tip];
            d.links.push(Link { i,tip,j != 1,min3(a,b),max3(a,b) });
        }
    }
    stable_sort(d.links[..]) { a,b => a.lo.x < b.lo.x }
    for &a,i in d.links {
        for &b in d.links[i+1..] {
            if b.lo.x > a.hi.x+gap { break; }
            if result.checked == d.volume.budget { result.truncated = true; break; }
            result.checked++;
            if a.guide == b.guide || a.lo.y > b.hi.y+gap || b.lo.y > a.hi.y+gap ||
               a.lo.z > b.hi.z+gap || b.lo.z > a.hi.z+gap { continue; }
            pair(d,a,b,result,strength);
        }
        if result.truncated { break; }
    }
    for &change,i in d.changes {
        if change.count > 0 { d.points[i] += change.move/change.count; }
    }
}
