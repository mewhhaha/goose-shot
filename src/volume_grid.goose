// Axis-aligned sampled participating media. Density is dimensionless.
// Extinction is inverse distance and emission is radiance per distance.
namespace volume;
import .sim;
import .world;
import .textures;
import .accel;

struct Grid {
    lo: float3,
    hi: float3,
    nx: i64, ny: i64, nz: i64, // node counts including both endpoints
}
struct Medium {
    extinction: f32 = 1,
    albedo: float3 = float3_1,
    emission: float3 = float3_0,
    phase: f32 = 0, // Henyey-Greenstein asymmetry
}
struct Lighting {
    ambient: float3 = float3_0, // incoming isotropic radiance
    direction: float3 = float3 { 0,-1,0 }, // from the sun into the scene
    irradiance: float3 = float3_0,
}
struct Limits {
    nodes: i64 = 1048576,
    sources: i64 = 16384,
    bytes: i64 = 134217728,
    steps: i64 = 512,         // per primary ray
    shadow_steps: i64 = 256,  // per active node
    samples: i64 = 134217728, // deposits, shadow and camera samples
}
struct Settings {
    medium: Medium = Medium {},
    light: Lighting = Lighting {},
    step: f32 = 0.02,
    shadow_step: f32 = 0.04,
    limits: Limits = Limits {},
}
enum Status {
    Ok, BadGrid, BadSettings, BadSource, BadFrame, BadRay,
    GridLimit, SourceLimit, MemoryLimit, SampleLimit, StepLimit,
}
struct Report {
    status: Status = Status.Ok,
    nodes: i64 = 0,
    active: i64 = 0,
    bytes: i64 = 0,
    deposits: i64 = 0,
    shadows: i64 = 0,
    samples: i64 = 0,
    longest: i64 = 0,
    peak_density: f32 = 0,
}
struct Voxel {
    density: f32,
    emission: float3 = float3_0, // additional emissivity per unit density
}
struct Source {
    center: float3,
    radius: float3,              // ellipsoid half axes
    density: f32,
    emission: float3 = float3_0,
}
struct Variation {
    strength: f32 = 0,           // contrast of the three noise octaves
    frequency: float3 = float3_1,
    offset: float3 = float3_0,   // noise coordinates
    seed: u32 = 1,
    cutoff: f32 = 0,
}
struct ParticleStyle {
    density: f32 = 1,
    scale: float3 = float3_1,
    expansion: f32 = 1,          // radius multiplier at end of life
    hot: float3 = float3_0,
    cool: float3 = float3_0,
    fade: f32 = 1,                // fraction of density lost at end of life
}
root struct Field {
    grid: Grid = Grid { float3_0,float3_1,2,2,2 },
    settings: Settings = Settings {},
    pitch: float3 = float3_1,
    inverse: float3 = float3_1,
    low: float3 = float3_0,
    high: float3 = float3_0,
    values: float4[>..] = [],     // RGB emissivity × density, W density
    direct: f32[>..] = [],        // density × transmittance toward the sun
    report: Report = Report {},
    ready: bool = false,
}
struct Hit { enter: f64, leave: f64 }
struct Coordinate { first: i64, x: f32, y: f32, z: f32 }

fn reason(status: Status) -> const u8[:] {
    match status {
        Ok => "",
        BadGrid => "invalid volume grid or insufficient coordinate precision",
        BadSettings => "invalid volume medium, lighting, step or limits",
        BadSource => "invalid volume density, source or variation",
        BadFrame => "invalid volume frame, camera or depth map",
        BadRay => "invalid volume ray",
        GridLimit => "volume node limit exceeded",
        SourceLimit => "volume source limit exceeded",
        MemoryLimit => "volume byte limit exceeded",
        SampleLimit => "volume sample budget exceeded",
        StepLimit => "volume ray step limit exceeded",
    }
}

fn extent(v0: float3) -> f32 { max(abs(v0.x),max(abs(v0.y),abs(v0.z))) }
fn color(v0: float3) -> bool { texture::valid_rgb(v0) && peak(v0) <= 1e6 }
fn sun(c: const Settings&) -> bool {
    c.medium.extinction > 0 && peak(c.light.irradiance*c.medium.albedo) > 0
}

fn valid(c: const Settings&) -> bool {
    let m .= c.medium;
    let l .= c.light;
    let b .= c.limits;
    m.extinction >= 0 && m.extinction <= 1e6 && color(m.emission) &&
    color(m.albedo) && peak(m.albedo) <= 1 && abs(m.phase) <= 0.95 &&
    color(l.ambient) && color(l.irradiance) && finite3(l.direction) &&
    length_sq(l.direction) > 1e-12 && is_finite(length_sq(l.direction)) &&
    c.step >= 1e-6 && c.step <= 1e6 && c.shadow_step >= 1e-6 && c.shadow_step <= 1e6 &&
    b.nodes >= 8 && b.nodes <= 8388608 && b.sources >= 1 && b.sources <= 65536 &&
    b.bytes >= 1 && b.bytes <= 536870912 && b.steps >= 1 && b.steps <= 4096 &&
    b.shadow_steps >= 1 && b.shadow_steps <= 4096 && b.samples >= 1 && b.samples <= 2147483647
}

fn estimate(g: Grid, c: const Settings&, sources: i64 = 0) -> Report {
    if !valid(c) { return Report { Status.BadSettings }; }
    if g.nx < 2 || g.ny < 2 || g.nz < 2 || !finite3(g.lo) || !finite3(g.hi) ||
       extent(g.lo) > 1e8 || extent(g.hi) > 1e8 { return Report { Status.BadGrid }; }
    let b .= c.limits;
    if g.nx > b.nodes/g.ny/g.nz { return Report { Status.GridLimit }; }
    if sources < 0 || sources > b.sources { return Report { Status.SourceLimit }; }
    let delta = (g.hi-g.lo)/v(g.nx-1,g.ny-1,g.nz-1);
    let precision = max3(max3(g.lo,-g.lo),max3(g.hi,-g.hi))*1.1920929e-7;
    if delta.x < max(1e-7,precision.x) || delta.y < max(1e-7,precision.y) ||
       delta.z < max(1e-7,precision.z) { return Report { Status.BadGrid }; }
    let n = g.nx*g.ny*g.nz;
    let bytes = n*(if sun(c) { 20 } else { 16 });
    let status = if bytes > b.bytes { Status.MemoryLimit } else { Status.Ok };
    Report { status:status,nodes:n,bytes:bytes }
}

fn start(f: Field&, g: Grid, c: const Settings&, count: i64) -> bool {
    f.ready = false;
    f.report = estimate(g,c,count);
    if f.report.status != Status.Ok { return false; }
    f.grid = g;
    f.settings = c;
    f.settings.light.direction = unit(c.light.direction);
    f.pitch = (g.hi-g.lo)/v(g.nx-1,g.ny-1,g.nz-1);
    f.inverse = float3_1/f.pitch;
    f.low = g.hi;
    f.high = g.lo;
    f.values.clear();
    f.values.resize(f.report.nodes,float4_0);
    f.direct.clear();
    if sun(c) { f.direct.resize(f.report.nodes,0); }
    true
}

fn stop(f: Field&, status: Status) -> Report {
    f.ready = false;
    f.report.status = status;
    f.report
}

// Parallel components use a slab membership test, avoiding 0 × infinity
// when a ray starts exactly on a face. Keep the range in double precision
// so that the near and far faces stay distinct for a distant camera.
inline fn axis(h: Hit&, lo: f32, hi: f32, origin: f32, direction: f32) {
    if direction == 0 {
        if origin < lo || origin > hi { h.leave = -1; }
    } else {
        let a = ((lo as f64)-origin)/direction;
        let b = ((hi as f64)-origin)/direction;
        h.enter = max(h.enter,min(a,b));
        h.leave = min(h.leave,max(a,b));
    }
}

fn intersect(f: const Field&, p: float3, d: float3, near: f64, far: f64) -> Hit {
    var h = Hit { near,far };
    let a = f.low;
    let b = f.high;
    axis(h,a.x,b.x,p.x,d.x);
    axis(h,a.y,b.y,p.y,d.y);
    axis(h,a.z,b.z,p.z,d.z);
    h
}

inline fn locate_local(f: const Field&, offset: float3) -> Coordinate {
    let g .= f.grid;
    let q = offset*f.inverse;
    let x = clamp(q.x,0.0,(g.nx-1) as f32);
    let y = clamp(q.y,0.0,(g.ny-1) as f32);
    let z = clamp(q.z,0.0,(g.nz-1) as f32);
    let a = min(small_index(floor(x)),g.nx-2);
    let b = min(small_index(floor(y)),g.ny-2);
    let c = min(small_index(floor(z)),g.nz-2);
    Coordinate { (c*g.ny+b)*g.nx+a,x-a,y-b,z-c }
}

inline fn interpolate<T>(values: const T[:], q: Coordinate, row: i64, plane: i64) -> T {
    let a = q.first;
    let b = a+row;
    let c = a+plane;
    let d = b+plane;
    let ab = lerp(lerp(values[a],values[a+1],q.x),lerp(values[b],values[b+1],q.x),q.y);
    let cd = lerp(lerp(values[c],values[c+1],q.x),lerp(values[d],values[d+1],q.x),q.y);
    lerp(ab,cd,q.z)
}

fn density(f: const Field&, p: float3) -> f32 {
    if !f.ready || !finite3(p) || p.x < f.low.x || p.x > f.high.x ||
       p.y < f.low.y || p.y > f.high.y || p.z < f.low.z || p.z > f.high.z { return 0; }
    let g .= f.grid;
    interpolate(f.values[..],locate_local(f,p-g.lo),g.nx,g.nx*g.ny).w
}
