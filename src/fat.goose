// Per-vertex subcutaneous motion relative to a posed support mesh.
// All positions, thicknesses and strap clearances share model space.
namespace fat;
import .layer;
import .textures;
import .animation;

struct Region {
    thickness: f32 = 0.009,
    attachment: f32 = 0.35,
    compression: f32 = 0.6,
    damping: f32 = 18.0,
}
struct Paint { a: i32, b: i32, blend: f32 }
struct Settings { hz: i64 = 120, crossings: bool = true }
enum Status { Ok, BadMap, BadSupport, BadMotion, Crushed, Folded, Crossing }
struct Report {
    status: Status = Status.Ok,
    tick: i64 = 0,
    vertex: i64 = -1,
    face: i64 = -1,
    max_offset: f32 = 0,
    max_compression: f32 = 0,
    min_clearance: f32 = 0,
}
struct Motion {
    goal: float3 = float3_0,
    carrier: float3 = float3_0,
    lag: float3 = float3_0,
    velocity: float3 = float3_0,
    depth: f32 = 0,
}
root struct State {
    map: Region[>..] = [],
    groups: i32[>..] = [],
    faces: int3[>..] = [],
    uvs: float2[>..] = [],
    uvs1: float2[>..] = [],
    colors: float4[>..] = [],
    current: Motion[>..] = [],
    work: Motion[>..] = [],
    normals: float3[>..] = [],
    points: float3[>..] = [],
    settings: Settings = Settings {},
    tick: i64 = -1,
    revision: u64 = 0,
    cached: bool = false,
    report: Report = Report {},
}

fn valid(p: Region) -> bool {
    is_finite(p.thickness) && p.thickness >= 0 && p.attachment >= 0 && p.attachment <= 1 &&
    p.compression >= 0 && p.compression <= 1 && is_finite(p.damping) && p.damping >= 0
}

fn mix(a: Region, b: Region, k: f32) -> Region {
    Region { lerp(a.thickness,b.thickness,k),lerp(a.attachment,b.attachment,k),
             lerp(a.compression,b.compression,k),lerp(a.damping,b.damping,k) }
}

// A fixed tick of an implicit damped spring in the carrier's translating
// frame. Only changes in carrier velocity add an inertial impulse.
fn move(old: Motion, at0: float3, n: float3, p: Region,
        limit: f32, hz: i64, initial: bool) -> Motion {
    let goal = at0+n*p.thickness;
    var state = Motion { goal:goal };
    if !initial && p.attachment < 1 && p.thickness > 0 {
        let dt: f32 = 1.0/hz;
        let omega = 18.0+120.0*p.attachment*p.attachment;
        let k = omega*omega;
        state.carrier = (goal-old.goal)*hz;
        let speed = old.velocity+(old.carrier-state.carrier)*(1.0-p.attachment);
        state.velocity = (speed-old.lag*(k*dt))/(1.0+dt*(p.damping+k*dt));
        state.lag = old.lag+state.velocity*dt;
    }
    let gap = dot(n,state.lag);
    var tangent = state.lag-n*gap;
    let reach = p.thickness*0.55*(1.0-p.attachment);
    let extent = length(tangent);
    if extent > reach {
        let side = tangent/extent;
        tangent = side*reach;
        state.velocity -= side*max(0.0,dot(state.velocity,side));
    }
    let low = p.thickness*(1.0-p.compression);
    let high = min(limit,p.thickness*(1.0+0.25*p.compression));
    state.depth = clamp(p.thickness+gap,low,high);
    if state.depth != p.thickness+gap { state.velocity -= n*dot(state.velocity,n); }
    state.lag = tangent+n*(state.depth-p.thickness);
    state
}

fn update(s: State&, source: const Mesh&, map: const Region[:], limits: const f32[:],
          settings: Settings, initial: bool, groups: const i32[:]) -> Report {
    let tick = if initial { 0 } else { s.tick+1 };
    let n = map.len;
    if n == 0 || source.positions.len != n || source.normals.len != n ||
       source.faces.len == 0 || source.faces.len > 1<<29 ||
       (!initial && source.faces != s.faces) {
        return Report { Status.BadSupport,tick };
    }
    if limits.len != 0 && limits.len != n { return Report { Status.BadMotion,tick }; }
    s.work.resize(n,Motion {});
    s.points.resize(n,float3_0);
    var report = Report { tick:tick };
    for p,i in map {
        let normal = source.normals[i];
        let position = source.positions[i];
        if !mesh_finite(position) || !mesh_positive(length_sq(normal)) {
            return Report { Status.BadSupport,tick,i };
        }
        let limit: f32 = if limits.len == 0 { 1e30 } else { limits[i] };
        if !is_finite(limit) || limit < 0 { return Report { Status.BadMotion,tick,i }; }
        if limit < p.thickness*(1.0-p.compression) { return Report { Status.Crushed,tick,i }; }
        let last = if initial { Motion {} } else { s.current[i] };
        let axis = normalize(normal);
        let next = move(last,position,axis,p,limit,settings.hz,initial);
        let point = next.goal+next.lag;
        if !mesh_finite(point) || !mesh_finite(next.velocity) || !mesh_finite(next.carrier) {
            return Report { Status.BadMotion,tick,i };
        }
        // A small compression far from the origin may round away or
        // cross the strap. Test the separation of the actual mesh.
        let depth = dot(point-position,axis);
        let tolerance = max(0.000001,p.thickness*0.00001);
        if !is_finite(depth) || abs(depth-next.depth) > tolerance || (next.depth > 0 && depth <= 0) {
            return Report { Status.BadMotion,tick,i };
        }
        s.points[i] = point;
        s.work[i] = next;
        report.max_offset = max(report.max_offset,length(next.lag));
        if i == 0 || report.min_clearance > next.depth { report.min_clearance = next.depth; }
        if p.thickness > 0 { report.max_compression = max(report.max_compression,1-next.depth/p.thickness); }
    }
    for id,i in groups {
        if s.points[id] != s.points[i] { return Report { Status.BadMotion,tick,i }; }
    }
    for f,i in source.faces {
        if min(f.x,min(f.y,f.z)) < 0 || max(f.x,max(f.y,f.z)) >= n {
            return Report { Status.BadSupport,tick,-1,i };
        }
        if layer::folded(source.positions[..],s.points[..],f) { return Report { Status.Folded,tick,-1,i }; }
    }
    if settings.crossings {
        var tree = Tree {};
        layer::build(tree,source.positions[..],source.faces[..]);
        let vertex,face = layer::crossing(tree,source.positions[..],s.points[..]);
        if vertex >= 0 { return Report { Status.Crossing,tick,vertex,face }; }
        layer::build(tree,s.points[..],source.faces[..]);
        let v2,f2 = layer::crossing(tree,source.positions[..],s.points[..]);
        if v2 >= 0 { return Report { Status.Crossing,tick,v2,f2 }; }
    }
    s.current.clear();
    s.current.append(s.work);
    s.normals.clear();
    s.normals.append(source.normals);
    s.tick = tick;
    s.report = report;
    report
}

// Supply a single uniform region, one Region per vertex, or a palette
// plus a painted blend between two entries per source vertex.
fn bind(s: State&, source: const Mesh&, regions: const Region[:], paint: const Paint[:] = [],
        settings: Settings = Settings {}) -> Report {
    let n = source.positions.len;
    if n < 3 || n > 2147483647 || settings.hz < 1 || settings.hz > 10000 ||
       regions.len == 0 || (paint.len > 0 && paint.len != n) ||
       (paint.len == 0 && regions.len != 1 && regions.len != n) {
        return Report { Status.BadMap };
    }
    if asset::check_mesh(source,asset::whole_mesh(source)).len > 0 { return Report { Status.BadSupport }; }
    for r in regions { if !valid(r) { return Report { Status.BadMap }; } }
    var map: Region[>..] = [];
    if paint.len > 0 {
        for p,i in paint {
            if p.a < 0 || p.b < 0 || max(p.a,p.b) >= regions.len || !(p.blend >= 0 && p.blend <= 1) {
                return Report { Status.BadMap,0,i };
            }
            map.push(mix(regions[p.a],regions[p.b],p.blend));
        }
    } else if regions.len == 1 { map.resize(n,regions[0]); }
    else { map.append(regions); }
    var groups: i32[>..] = [];
    layer::groups(groups,source);
    for id,i in groups {
        if map[id] != map[i] { return Report { Status.BadMap,0,i }; }
    }
    let report = update(s,source,map[..],[],settings,true,groups[..]);
    if report.status != Status.Ok { return report; }
    s.map.clear();
    s.map.append(map);
    s.groups.clear();
    s.groups.append(groups);
    s.faces.clear();
    s.faces.append(source.faces);
    s.uvs.clear();
    s.uvs.append(source.uvs);
    s.uvs1.clear();
    s.colors.clear();
    s.uvs1.append(source.uvs1);
    s.colors.append(source.colors);
    s.settings = settings;
    s.cached = false;
    report
}

// A strap limits clearance along material coordinates. Inside the band
// the ceiling is constant, with optional smooth shoulders on each edge.
fn strap(out: f32[>..]&, coordinate: const f32[:], center: f32,
         half_width: f32, feather: f32, clearance: f32, loose: f32) -> bool {
    if !is_finite(center) || !is_finite(half_width) || half_width < 0 ||
       !is_finite(feather) || feather < 0 || !is_finite(half_width+feather) ||
       !is_finite(clearance) || clearance < 0 ||
       !is_finite(loose) || loose < clearance { return false; }
    for x in coordinate { if !is_finite(x) { return false; } }
    out.clear();
    for x in coordinate {
        let d = abs(x-center);
        let t: f32 = if d <= half_width { 0.0 } else { ease(ramp(d,half_width,half_width+feather),Ease.Smooth) };
        out.push(lerp(clearance,loose,t));
    }
    true
}

fn reset(s: State&, source: const Mesh&, limits: const f32[:] = []) -> Report {
    if source.faces != s.faces { return Report { Status.BadSupport }; }
    s.cached = false;
    update(s,source,s.map[..],limits,s.settings,true,s.groups[..])
}

fn step(s: State&, source: const Mesh&, limits: const f32[:] = []) -> Report {
    s.cached = false;
    update(s,source,s.map[..],limits,s.settings,false,s.groups[..])
}

// Build(mesh,clearances,tick,hz) fills a fresh posed support for each
// required tick. Increment revision when editing motion or strap curves.
fn seek<Build>(s: State&, tick: i64, revision: u64) -> Report {
    if tick < 0 || tick > 16777215 || s.tick < 0 { return Report { Status.BadMotion,tick }; }
    let replay = !s.cached || revision != s.revision || tick < s.tick;
    let start = if replay { 0 } else { s.tick+1 };
    for frame in start..tick+1 {
        var support = Mesh {};
        var limits: f32[>..] = [];
        if !Build(support,limits,frame,s.settings.hz) { return Report { Status.BadMotion,frame }; }
        let report = if frame == 0 { reset(s,support,limits[..]) } else { step(s,support,limits[..]) };
        if report.status != Status.Ok { return report; }
        s.cached = true;
        s.revision = revision;
    }
    s.report
}

fn surface(out: Mesh&, s: const State&) -> bool {
    if s.tick < 0 { return false; }
    out.positions.clear();
    out.normals.clear();
    out.faces.clear();
    out.uvs.clear();
    out.uvs1.clear();
    out.colors.clear();
    for p in s.current { out.positions.push(p.goal+p.lag); }
    out.normals.append(s.normals);
    out.faces.append(s.faces);
    out.uvs.append(s.uvs);
    out.uvs1.append(s.uvs1);
    out.colors.append(s.colors);
    layer::normals(out,s.groups[..]);
    for &n,i in out.normals { if s.map[i].thickness == 0 { n = s.normals[i]; } }
    true
}

fn inspect(scene: Scene&, s: const State&, maximum: f32, transform: Transform = Transform {},
           rest: bool = false) -> bool {
    var mesh = Mesh {};
    if !mesh_positive(maximum) || !surface(mesh,s) { return false; }
    var pixels: float3[>..] = [];
    for i in 64 {
        let t: f32 = i/63.0;
        pixels.push(lerp(v(0.02,0.12,0.65),v(1,0.43,0.016),t));
    }
    for &uv,i in mesh.uvs {
        let depth = if rest { s.map[i].thickness } else { s.current[i].depth };
        uv = float2 { (0.5+63*clamp(depth/maximum,0.0,1.0))/64.0,0.5 };
    }
    let id,err = texture_linear(scene,64,1,pixels[..]);
    if err.len > 0 { return false; }
    instance(scene,add_mesh(scene,mesh),transform,Material { albedo:float3_1,texture:id,roughness:0.54 });
    true
}

fn bytes(s: const State&) -> i64 {
    bytes_of(s.map[..]).len + bytes_of(s.groups[..]).len + bytes_of(s.faces[..]).len +
    bytes_of(s.uvs[..]).len + bytes_of(s.uvs1[..]).len + bytes_of(s.colors[..]).len + bytes_of(s.current[..]).len +
    bytes_of(s.work[..]).len + bytes_of(s.normals[..]).len + bytes_of(s.points[..]).len
}
