// Equal-volume liquid parcels. All lengths are in scene units, time is in
// seconds and volume is in cubic scene units. Y points up in a vessel.
namespace liquid;
import .rig;
import .sim_clock;

struct Cup {
    half: float3 = float3 { 0.055,0.06,0.045 }, // inside half extents
    wall: f32 = 0.006,
}
struct Limits {
    particles: i64 = 8192,
    cells: i64 = 262144,
    pairs: i64 = 196608,
    bytes: i64 = 16777216,
    steps: i64 = 32768,
    substeps: i64 = 12,
}
struct Settings {
    lo: float3 = float3 { -0.24,0,-0.18 },
    hi: float3 = float3 { 0.205,0.32,0.18 },
    floor: bool = true,
    vessel: Cup = Cup {},
    spacing: f32 = 0.01,
    gravity: float3 = float3 { 0,-9.81,0 },
    viscosity: f32 = 0.000001,    // kinematic, length squared per second
    smoothing: f32 = 4.5,         // numerical velocity smoothing per second
    damping: f32 = 1.4,           // bulk velocity loss per second
    friction: f32 = 0.08,
    hz: i64 = 240,
    iterations: i64 = 3,
    limits: Limits = Limits {},
}
struct Key { time: f32, pose: rig::Pose }
struct Seed { position: float3, velocity: float3 = float3_0 }
struct Inlet {
    start: f32,
    duration: f32,
    center: float3,
    velocity: float3,
    columns: i64, rows: i64,     // horizontal rectangular nozzle
    count: i64,                   // total parcel count over the interval
}
root struct Plan {
    initial: Seed[>..] = [],
    inlets: Inlet[>..] = [],
    keys: Key[>..] = [],
}
struct Parcel {
    id: i64,
    position: float3,
    velocity: float3,
    entered: bool,
}
enum Status {
    Ok, BadSettings, BadMotion, BadSource, ParticleLimit, GridLimit,
    PairLimit, MemoryLimit, StepLimit, BlockedSource, Unstable,
}
struct Report {
    status: Status = Status.Ok,
    tick: i64 = 0,
    steps: i64 = 0,
    peak_pairs: i64 = 0,
    penetration: f32 = 0,          // largest intrusion, including parcel radius
    speed: f32 = 0,                // current maximum
    rms: f32 = 0,
    initial: f64 = 0,
    inflow: f64 = 0,
    retained: f64 = 0,
    airborne: f64 = 0,             // has never entered the vessel
    spilled: f64 = 0,              // outside after entering
    escaped: f64 = 0,              // removed at an open domain boundary
    error: f64 = 0,
}
struct Layout {
    status: Status = Status.Ok,
    particles: i64 = 0,
    nx: i64 = 0, ny: i64 = 0, nz: i64 = 0,
    cells: i64 = 0,
    bytes: i64 = 0,
}
struct Pair { a: i32, b: i32, grad: float3, weight: f32 }
struct Work {
    p: float3 = float3_0,
    velocity: float3 = float3_0,
    normal: float3 = float3_0,
    wall: float3 = float3_0,
    next: i32 = -1,
    density: f32 = 1,
    norm: f32 = 0,
    grad: float3 = float3_0,
    delta: float3 = float3_0,
}
root struct State {
    settings: Settings = Settings {},
    grid: Layout = Layout {},
    initial: Seed[>..] = [],
    inlets: Inlet[>..] = [],
    keys: Key[>..] = [],
    heads: i32[>..] = [],
    work: Work[>..] = [],
    pairs: Pair[>..] = [],
    particles: Parcel[>..] = [],
    vessel: rig::Pose = rig::Pose {},
    tick: i64 = -1,
    steps: i64 = 0,
    peak_pairs: i64 = 0,
    penetration: f32 = 0,
    issued: i64 = 0,
    escaped: i64 = 0,
    ready: bool = false,
}

const NEIGHBOR: f32 = 2.12;
const KERNEL: f32 = 1.8;
const RADIUS: f32 = 0.46;

fn volume(c: const Settings&, count: i64) -> f64 {
    let h = c.spacing as f64;
    h*h*h*count
}

fn valid(c: const Settings&) -> bool {
    let l .= c.limits;
    let h = c.vessel.half;
    let s = c.spacing;
    let size = c.hi-c.lo;
    mesh_finite(c.lo) && mesh_finite(c.hi) && mesh_finite(size) &&
    mesh_finite(h) && is_finite(length_sq(c.gravity)) && s >= 1e-6 && s <= 1000 &&
    min(size.x,min(size.y,size.z)) >= 2*s && min(h.x,min(h.y,h.z)) >= s &&
    is_finite(c.vessel.wall) && c.vessel.wall >= 0.4*s && is_finite(length_sq(h+float3_1*c.vessel.wall)) &&
    c.hz >= 1 && c.hz <= 4096 && c.iterations >= 1 && c.iterations <= 12 &&
    c.viscosity >= 0 && is_finite(c.viscosity) && c.smoothing >= 0 && is_finite(c.smoothing) && c.damping >= 0 && is_finite(c.damping) &&
    c.friction >= 0 && c.friction <= 1 &&
    l.particles >= 1 && l.particles <= 65536 && l.cells >= 1 && l.cells <= 4194304 &&
    l.pairs >= 1 && l.pairs <= 2097152 && l.bytes >= 1 && l.bytes <= 268435456 &&
    l.steps >= 1 && l.steps <= 1048576 && l.substeps >= 1 && l.substeps <= 128
}

// Check the entire emission schedule before allocating. The estimate
// includes both scratch arrays and the pair budget even on an empty tick.
fn layout(p: const Plan&, c: const Settings&) -> Layout {
    if !valid(c) { return Layout { Status.BadSettings }; }
    if p.keys.len < 1 || p.keys.len > 4096 { return Layout { Status.BadMotion }; }
    for k,i in p.keys {
        if !mesh_finite(k.pose.translation) || !(abs(length_sq(k.pose.rotation)-1) < 1e-5) ||
           !is_finite(k.time) || k.time < 0 || (i > 0 && p.keys[i-1].time >= k.time) {
            return Layout { Status.BadMotion };
        }
    }
    let limit .= c.limits;
    var n = p.initial.len;
    if n > limit.particles || p.inlets.len > 64 { return Layout { Status.ParticleLimit }; }
    for seed in p.initial {
        if !mesh_finite(seed.position) || !is_finite(length_sq(seed.velocity)) { return Layout { Status.BadSource }; }
    }
    for f in p.inlets {
        if f.start < 0 || !mesh_positive(f.duration) || !is_finite(f.start+f.duration) ||
           !mesh_finite(f.center) || !is_finite(length_sq(f.velocity)) || f.count < 1 ||
           f.columns < 1 || f.columns > 256 || f.rows < 1 || f.rows > 256 { return Layout { Status.BadSource }; }
        if sim::tick_at(f.start,c.hz)+sim::tick_at(f.duration,c.hz) > limit.steps {
            return Layout { Status.StepLimit };
        }
        if f.count > limit.particles-n { return Layout { Status.ParticleLimit }; }
        n += f.count;
    }
    let dim = (c.hi-c.lo)/(NEIGHBOR*c.spacing);
    if max(dim.x,max(dim.y,dim.z)) > limit.cells { return Layout { Status.GridLimit }; }
    let nx = 2+ceil(dim.x) as i64;
    let ny = 2+ceil(dim.y) as i64;
    let nz = 2+ceil(dim.z) as i64;
    if nx > limit.cells/ny/nz { return Layout { Status.GridLimit }; }
    let cells = nx*ny*nz;
    let bytes = bytes_of(p.initial[..]).len+bytes_of(p.keys[..]).len+bytes_of(p.inlets[..]).len+
                4*cells+n*(bytes_of([default<Parcel>()]).len+bytes_of([Work {}]).len)+
                limit.pairs*bytes_of([default<Pair>()]).len;
    let status = if bytes > limit.bytes { Status.MemoryLimit } else { Status.Ok };
    Layout { status,n,nx,ny,nz,cells,bytes }
}

fn bytes(s: const State&) -> i64 {
    bytes_of(s.initial[..]).len+bytes_of(s.keys[..]).len+bytes_of(s.inlets[..]).len+
    bytes_of(s.particles[..]).len+bytes_of(s.work[..]).len+bytes_of(s.pairs[..]).len+bytes_of(s.heads[..]).len
}

fn sample(keys: const Key[:], t: f32) -> rig::Pose {
    if t <= keys[0].time { return keys[0].pose; }
    var a: i64 = 0;
    var b = keys.len-1;
    if t >= keys[b].time { return keys[b].pose; }
    while b-a > 1 {
        let mid = (a+b)/2;
        if t < keys[mid].time { b = mid; } else { a = mid; }
    }
    rig::interpolate(keys[a].pose,keys[b].pose,ramp(t,keys[a].time,keys[b].time))
}

fn local(pose: rig::Pose, p: float3) -> float3 {
    rotate(conjugate(pose.rotation),p-pose.translation)
}

fn world(pose: rig::Pose, p: float3) -> float3 {
    pose.translation+rotate(pose.rotation,p)
}

fn inside(c: Cup, q: float3) -> bool {
    let h = c.half;
    abs(q.x) <= h.x && abs(q.y) <= h.y && abs(q.z) <= h.z
}

fn outside(c: const Settings&, p: float3) -> bool {
    p.x < c.lo.x || p.y < c.lo.y || p.z < c.lo.z || p.x > c.hi.x || p.y > c.hi.y || p.z > c.hi.z
}

// The vessel is an outer box with a rectangular cavity cut through the
// top. Expand the solid by a conservative cube of particle radius r.
// A negative margin indicates overlap.
fn margin(c: Cup, q: float3, r: f32) -> f32 {
    let h = c.half;
    let x = abs(q.x)-h.x;
    let z = abs(q.z)-h.z;
    let bottom = -h.y-q.y;
    let outer = max(q.y-h.y,max(x,max(z,bottom))-c.wall);
    let cavity = -max(x,max(z,bottom));
    max(outer,cavity)-r
}

fn project(c: Cup, q: float3, r: f32) -> float3 {
    let h = c.half;
    let inner = h-float3_1*r;
    let outer = h+float3_1*(c.wall+r);
    let lip = h.y+r;
    let a = v(abs(q.x),q.y,abs(q.z));
    if a.x >= outer.x || a.z >= outer.z || q.y >= lip || q.y <= -outer.y ||
       (a.x <= inner.x && a.z <= inner.z && q.y >= -inner.y) { return q; }
    let target = v(clamp(q.x,-inner.x,inner.x),max(q.y,-inner.y),clamp(q.z,-inner.z,inner.z));
    let dx = outer.x-a.x;
    let dz = outer.z-a.z;
    let up = lip-q.y;
    let down = q.y+outer.y;
    let best = min(min(dx,dz),min(up,down));
    if length_sq(target-q) <= best*best { return target; }
    if best == up { return v(q.x,lip,q.z); }
    if best == down { return v(q.x,-outer.y,q.z); }
    if best == dx { return v(if q.x < 0 { -outer.x } else { outer.x },q.y,q.z); }
    v(q.x,q.y,if q.z < 0 { -outer.z } else { outer.z })
}

fn clearance(c: const Settings&, vessel: rig::Pose, p: float3) -> f32 {
    let r = RADIUS*c.spacing;
    let cup = margin(c.vessel,local(vessel,p),r);
    if c.floor { min(cup,p.y-c.lo.y-r) } else { cup }
}
