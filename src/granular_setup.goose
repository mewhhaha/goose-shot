// Each sample represents one closed column over a fixed area. Depth plus
// pore loss is the equivalent thickness of the same mass at loose density.
namespace granular;
import .terrain;
import .sim_clock;

struct Material {
    density: f32 = 1550,       // kg per cubic unit before compression
    friction: f32 = 0.625,     // tangent of the dry angle of repose
    cohesion: f32 = 0,         // shear strength, Pa for a metre scene
    layer: f32 = 0.03,         // reference depth of the sliding surface
    compaction: f32 = 0.025,   // maximum loss of loose volume
    hardening: f32 = 0.08,     // fractional extra yield grade at full packing
}
fn sand() -> Material { Material {} }
fn snow() -> Material {
    Material { density:240,friction:0.54,cohesion:14,layer:0.03,compaction:0.42,hardening:2.4 }
}

struct Limits {
    cells: i64 = 262144,
    bytes: i64 = 33554432,
    steps: i64 = 32768,
    substeps: i64 = 12,
}
struct Settings {
    grid: terrain::Grid = terrain::Grid { 81,81,float3 { -0.2,0,-0.2 },float2 { 0.005,0.005 } },
    depth: f32 = 0.06,
    material: Material = Material {},
    gravity: f32 = 9.81,        // positive magnitude down Y
    hz: i64 = 120,
    sweeps: i64 = 2,
    limits: Limits = Limits {},
}
struct Pour {
    center: float2,
    radius: f32,
    volume: f64,               // cubic scene units at loose density
    start: f32,
    duration: f32,
}
struct Pad {
    center: float2,            // local XZ
    half: float2,
    radius: f32 = 0,           // corner radius
    lift: f32 = 0,             // bottom offset along +Y
}
struct Key {
    time: f32,
    origin: float3,            // world position of the sole
    yaw: f32 = 0,              // unwrapped radians about +Y
}
root struct Plan {
    depths: f32[>..] = [],     // optional initial depth at each sample
    pours: Pour[>..] = [],
    pads: Pad[>..] = [],
    keys: Key[>..] = [],
}
enum Status {
    Ok, BadSettings, BadPour, BadMotion, GridLimit, MemoryLimit,
    StepLimit, Blocked, Unstable,
}
struct Layout {
    status: Status = Status.Ok,
    cells: i64 = 0,
    bytes: i64 = 0,
    reach: f32 = 0,
}
struct Report {
    status: Status = Status.Ok,
    tick: i64 = 0,
    steps: i64 = 0,
    initial: f64 = 0,          // kg
    poured: f64 = 0,
    mass: f64 = 0,
    error: f64 = 0,            // absolute mass residual
    packed: f64 = 0,           // cubic units lost to compaction
    deficit: f64 = 0,          // visible volume below initial surface
    raised: f64 = 0,           // visible volume above initial surface
    depth: f64 = 0,            // deepest depression
    rise: f64 = 0,             // highest rim or summit
    flow: f64 = 0,             // visible volume sliding on the last tick
    penetration: f64 = 0,      // maximum residual across all substeps
}
struct Cell {
    depth: f64 = 0,            // visible thickness
    loss: f64 = 0,             // collapsed void thickness
    ceiling: f64 = 1e30,
    displaced: f64 = 0,
    carried: f64 = 0,
    layer: i32 = -2,
}
root struct State {
    settings: Settings = Settings {},
    layout: Layout = Layout {},
    depths: f32[>..] = [],
    pours: Pour[>..] = [],
    pads: Pad[>..] = [],
    keys: Key[>..] = [],
    weights: f64[>..] = [],
    cells: Cell[>..] = [],
    queue: i32[>..] = [],
    pose: Key = Key { 0,float3_0 },
    tick: i64 = 0,
    steps: i64 = 0,
    flow: f64 = 0,
    penetration: f64 = 0,
    ready: bool = false,
}

fn yield_grade(m: Material, gravity: f32) -> f64 {
    m.friction+m.cohesion/(m.density*(gravity as f64)*m.layer)
}

fn valid(c: const Settings&) -> bool {
    let m .= c.material;
    let l .= c.limits;
    let g .= c.grid;
    terrain::valid(g) && min(g.spacing.x,g.spacing.y) >= 1e-6 &&
    max(g.spacing.x,g.spacing.y) <= 1000 && abs(g.origin.y) <= 1e6 &&
    c.depth >= 0 && c.depth <= 1000 && c.gravity >= 0.001 && c.gravity <= 10000 &&
    c.hz >= 1 && c.hz <= 4096 && c.sweeps >= 1 && c.sweeps <= 8 &&
    m.density >= 0.001 && m.density <= 1e6 && m.friction >= 0 && m.friction <= 5 &&
    m.cohesion >= 0 && m.cohesion <= 1e6 && m.layer >= 1e-6 && m.layer <= 1000 &&
    m.compaction >= 0 && m.compaction <= 0.9 && m.hardening >= 0 && m.hardening <= 10 &&
    l.cells >= 4 && l.cells <= 1048576 && l.bytes >= 1 && l.bytes <= 268435456 &&
    l.steps >= 1 && l.steps <= 1048576 && l.substeps >= 1 && l.substeps <= 128
}

fn layout(p: const Plan&, c: const Settings&) -> Layout {
    if !valid(c) { return Layout { Status.BadSettings }; }
    let g .= c.grid;
    let n = g.columns*g.rows;
    if n > c.limits.cells { return Layout { Status.GridLimit }; }
    if p.depths.len != 0 && p.depths.len != n { return Layout { Status.BadSettings }; }
    for d in p.depths { if !(d >= 0 && d <= 1000) { return Layout { Status.BadSettings }; } }
    if p.pours.len > 64 { return Layout { Status.BadPour }; }
    for q in p.pours {
        let x = terrain::coordinate(g.origin.x,g.spacing.x,g.columns-1);
        let z = terrain::coordinate(g.origin.z,g.spacing.y,g.rows-1);
        if !(q.center.x >= g.origin.x && q.center.x <= x && q.center.y >= g.origin.z && q.center.y <= z &&
             q.radius >= max(g.spacing.x,g.spacing.y) && q.radius <= 10000 &&
             q.volume > 0 && q.volume <= 1e6 && q.start >= 0 &&
             q.duration > 0 && q.start+q.duration > q.start && is_finite(q.start+q.duration)) {
            return Layout { Status.BadPour };
        }
        let start = sim::tick_at(q.start,c.hz);
        let duration = sim::tick_at(q.duration,c.hz);
        if start+duration > c.limits.steps { return Layout { Status.StepLimit }; }
    }
    if (p.keys.len == 0) != (p.pads.len == 0) || p.keys.len > 4096 || p.pads.len > 128 {
        return Layout { Status.BadMotion };
    }
    for k,i in p.keys {
        if !mesh_finite(k.origin) || !(abs(k.yaw) <= 10000) || !is_finite(k.time) ||
           k.time < 0 || (i > 0 && p.keys[i-1].time >= k.time) { return Layout { Status.BadMotion }; }
    }
    var reach: f32 = 0;
    for foot in p.pads {
        let r = length(foot.center)+length(foot.half);
        if !(r <= 10000 && min(foot.half.x,foot.half.y) > 0 && foot.radius >= 0 &&
             foot.radius <= min(foot.half.x,foot.half.y) && foot.lift >= 0 && foot.lift <= 10000) {
            return Layout { Status.BadMotion };
        }
        reach = max(reach,r);
    }
    let bytes = n*(bytes_of([Cell {}]).len+4)+bytes_of(p.depths[..]).len+
                bytes_of(p.keys[..]).len+bytes_of(p.pads[..]).len+bytes_of(p.pours[..]).len+8*p.pours.len;
    let status = if bytes > c.limits.bytes { Status.MemoryLimit } else { Status.Ok };
    Layout { status,n,bytes,reach }
}

fn first_after(keys: const Key[:], time: f32) -> i64 {
    var a: i64 = 0;
    var b = keys.len;
    while a < b {
        let i = (a+b)/2;
        if time < keys[i].time { b = i; } else { a = i+1; }
    }
    a
}

fn pose(keys: const Key[:], time: f32) -> Key {
    if keys.len == 0 { return Key { time,float3_0 }; }
    let b = first_after(keys,time);
    if b == 0 { return keys[0]; }
    let a = b-1;
    if b == keys.len || time == keys[a].time { return keys[a]; }
    let u = ramp(time,keys[a].time,keys[b].time);
    Key { time,lerp(keys[a].origin,keys[b].origin,u),lerp(keys[a].yaw,keys[b].yaw,u) }
}

// Clamp the floating coordinates before converting distant colliders
// to integer indices. Include one border sample to cover f32 rounding.
fn bounds(p: f32, radius: f32, start: f32, step: f32, count: i64) -> i64,i64 {
    let lo = (((p as f64)-start)-radius)/step;
    let hi = (((p as f64)-start)+radius)/step;
    return clamp(floor(lo),0.0,count as f64) as i64,clamp(ceil(hi)+1,0.0,count as f64) as i64;
}

fn area(g: const terrain::Grid&) -> f64 { (g.spacing.x as f64)*g.spacing.y }

fn fraction(q: Pour, tick: f64, hz: i64) -> f64 {
    // Recover exact grid times before adding, so e.g. two integral
    // intervals cannot put the last grain into the following tick.
    let a = sim::tick_at(q.start,hz);
    let duration = sim::tick_at(q.duration,hz);
    clamp((tick-a)/duration,0.0,1.0)
}

// Splat a prescribed volume. The normalized kernel is clipped at the
// bed's edges, so a pour near a corner still adds the full amount.
fn distribute(cells: Cell[:], g: const terrain::Grid&, q: Pour, scale: f64) -> f64 {
    let x0,x1 = bounds(q.center.x,q.radius,g.origin.x,g.spacing.x,g.columns);
    let z0,z1 = bounds(q.center.y,q.radius,g.origin.z,g.spacing.y,g.rows);
    let inv = 1.0/((q.radius as f64)*q.radius);
    var total: f64 = 0;
    for z in z0..z1 {
        let dz = (terrain::coordinate(g.origin.z,g.spacing.y,z) as f64)-q.center.y;
        for x in x0..x1 {
            let dx = (terrain::coordinate(g.origin.x,g.spacing.x,x) as f64)-q.center.x;
            let k = max(0.0,1.0-(dx*dx+dz*dz)*inv);
            total += k*k;
            cells[z*g.columns+x].depth += k*k*scale;
        }
    }
    total
}

fn packing(c: const Cell&) -> f64 {
    if c.loss <= 0 { 0.0 } else { c.loss/(c.depth+c.loss) }
}
