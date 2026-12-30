// An artist drives the skeleton first. These paths consume the resulting
// landmark frames and never push forces or rotations back into the rig.
namespace muscle;
import .arm;

struct Profile {
    radius: f32 = 0.018,
    tendon: f32 = 0.0035,
    proximal: f32 = 0.039,
    distal: f32 = 0.059,
    peak: f32 = 0.54,
    effort: f32 = 0.85,
    contract: f32 = 0.14,
    release: f32 = 0.27,
}
struct Wrap { bone: i32, side: float3, gap: f32 = 0.0004 }
struct Command { time: f32, target: f32 }
enum Status { Ok, BadProfile, BadMark, BadWrap, BadTrack, Collapsed, Discontinuous, Penetrating }
struct Report {
    status: Status = Status.Ok,
    segment: i64 = -1,
    bone: i32 = -1,
    clearance: f32 = 0,
}
root struct Binding {
    marks: i32[>..] = [],
    wraps: Wrap[>..] = [],
    profile: Profile = Profile {},
    rest_length: f32 = 0,
    rest_volume: f32 = 0,
}
struct Section { center: float3, radius: f32, distance: f32 }
root struct Sample {
    controls: float3[>..] = [],
    sections: Section[>..] = [],
    length: f32 = 0,
    belly: f32 = 0,
    volume: f32 = 0,
    peak: f32 = 0,
    effort: f32 = 0,
    up: float3 = float3_0,
    report: Report = Report {},
}
const END_STEPS: i64 = 8;
const BELLY_STEPS: i64 = 32;
const INTERVALS: i64 = 24;
struct Obstacle { capsule: bone::Capsule, side: float3, gap: f32, bone: i32 }
struct Integral { linear: f32 = 0, quadratic: f32 = 0 }

fn valid(p: Profile) -> bool {
    mesh_positive(p.tendon) && mesh_positive(p.radius) && p.radius > p.tendon &&
    mesh_positive(p.proximal) && mesh_positive(p.distal) && p.peak > 0.05 && p.peak < 0.95 &&
    p.effort >= 0 && p.effort <= 1 && p.contract >= 0 && is_finite(p.contract) &&
    p.release >= 0 && is_finite(p.release)
}

// Each key starts a fresh ramp from the effort actually reached at that
// time. A new command can interrupt a ramp without a jump in value.
fn activation(profile: Profile, keys: const Command[:], time: f32) -> f32, bool {
    if !valid(profile) || !is_finite(time) { return 0,false; }
    var start: f32 = 0;
    var active: f32 = 0;
    var goal: f32 = 0;
    var end: f32 = 0;
    for key,i in keys {
        if !is_finite(key.time) || !(key.target >= 0 && key.target <= 1) ||
           (i > 0 && key.time <= keys[i-1].time) { return 0,false; }
        if time < key.time { continue; }
        active = lerp(active,goal,ease(ramp(key.time,start,end),Ease.Smooth));
        start = key.time;
        goal = key.target;
        end = start+(if goal > active { profile.contract } else { profile.release });
        if !is_finite(end) { return 0,false; }
    }
    return lerp(active,goal,ease(ramp(time,start,end),Ease.Smooth)),true;
}

fn fullness(p: Profile, u: f32, effort: f32) -> f32 {
    if u <= 0 || u >= 1 { return 0; }
    let t = if u < p.peak { u/p.peak } else { (1.0-u)/(1.0-p.peak) };
    let f = ease(t,Ease.Smooth);
    lerp(f,f*f*f,p.effort*effort)
}

// Piecewise-linear radii give a closed form integral for squared radius.
// The same frusta define the measured belly and the volume constraint.
fn integrate(p: Profile, effort: f32) -> Integral {
    var result = Integral {};
    var last: f32 = 0;
    for k in 1..BELLY_STEPS+1 {
        let next = fullness(p,k*1.0/BELLY_STEPS,effort);
        result.linear += p.tendon*(last+next)/BELLY_STEPS;
        result.quadratic += (last*last+last*next+next*next)/(3.0*BELLY_STEPS);
        last = next;
    }
    result
}

fn amplitude(p: Profile, integral: Integral, belly: f32, target: f32) -> f32 {
    if target == 0 { return p.radius-p.tendon; }
    let diff = target/(3.14159265*belly)-p.tendon*p.tendon;
    if !(diff > 0) { return 0; }
    let b = integral.linear;
    (2.0*diff)/(b+sqrt(b*b+4.0*integral.quadratic*diff))
}

// Find the lowest clearance along a tapered segment. Distance to the
// convex capsule axis minus a linear radius is convex on the interval.
fn separation(c: bone::Capsule, a: Section, b: Section, t: f32) -> f32 {
    bone::clearance(c,lerp(a.center,b.center,t))-lerp(a.radius,b.radius,t)
}

fn clearance(c: bone::Capsule, a: Section, b: Section) -> f32 {
    var lo: f32 = 0;
    var hi: f32 = 1;
    let delta = b.center-a.center;
    let dr = b.radius-a.radius;
    // Bisect the derivative down to float precision. The residual is
    // perpendicular to motion of the closest point on the axis, so
    // only the changing center and radius contribute to the slope.
    for i in 24 {
        let t = (lo+hi)*0.5;
        let center = lerp(a.center,b.center,t);
        let offset = center-bone::closest(c,center);
        let size = length(offset);
        if dot(offset,delta) < dr*size || (size == 0 && dr > 0) { lo = t; }
        else { hi = t; }
    }
    min(min(separation(c,a,b,0),separation(c,a,b,1)),separation(c,a,b,(lo+hi)*0.5))
}

fn inspect_clearance(sample: const Sample&, c: bone::Capsule, id: i32) -> Report {
    var report = Report { bone:id };
    for i in 1..sample.sections.len {
        let gap = clearance(c,sample.sections[i-1],sample.sections[i]);
        if report.segment < 0 || gap < report.clearance { report.segment = i-1; report.clearance = gap; }
    }
    if report.clearance < -0.000001 { report.status = Status.Penetrating; }
    report
}

// Move toward the chosen side of a capsule. The hint is projected into
// its cross section, keeping the route stable even for an axial crossing.
fn wrap_point(var p: float3, radius: f32, obstacle: Obstacle) -> float3 {
    let c = obstacle.capsule;
    let offset = p-bone::closest(c,p);
    let extent = radius+c.radius+obstacle.gap;
    let height = dot(offset,obstacle.side);
    let width2 = length_sq(offset-obstacle.side*height);
    if width2 < extent*extent {
        let lift = sqrt(extent*extent-width2)-height;
        if lift > 0 && height >= -extent { p += obstacle.side*lift; }
    }
    p
}

fn direct(path: float3[>..]&, controls: const float3[:]) -> Report {
    var directions: float3[>..] = [];
    let last = controls.len-1;
    for p,i in controls {
        let before = p-controls[max(i-1,0)];
        let after = controls[min(i+1,last)]-p;
        if i < last && !mesh_positive(length_sq(after)) { return Report { Status.Discontinuous,i }; }
        let a = mesh_unit(before,float3_0);
        let b = mesh_unit(after,float3_0);
        if dot(a,b) < -0.87 { return Report { Status.Discontinuous,i }; }
        directions.push(normalize(a+b));
    }
    for i in last {
        let a = controls[i];
        let b = controls[i+1];
        let span = distance(a,b);
        for k in INTERVALS {
            let t: f32 = k*1.0/INTERVALS;
            let smooth = ease(t,Ease.Smooth);
            let bend = directions[i]*(1-t)-directions[i+1]*t;
            path.push(lerp(a,b,smooth)+bend*(span*t*(1-t)));
        }
    }
    path.push(controls[last]);
    Report {}
}

fn distances(range: f32[:], path: const float3[:]) -> f32 {
    var total: f32 = 0;
    for p,i in path {
        if i > 0 { total += distance(path[i-1],p); }
        range[i] = total;
    }
    total
}

fn route(out: Sample&, profile: Profile, target: f32, obstacles: const Obstacle[:]) -> Report {
    var path: float3[>..] = [];
    let result = direct(path,out.controls[..]);
    if result.status != Status.Ok { return result; }
    var range: f32[>..] = [];
    range.resize(path.len,0);
    let integral = integrate(profile,out.effort);
    let passes = if obstacles.len == 0 { 0 } else { 18 };
    var width: f32 = 0;
    for pass in passes+1 {
        let total = distances(range[..],path[..]);
        let belly = total-profile.proximal-profile.distal;
        if !mesh_positive(belly) { return Report { Status.Collapsed }; }
        width = amplitude(profile,integral,belly,target);
        if !mesh_positive(width) { return Report { Status.Collapsed }; }
        if pass == passes {
            out.length = total;
            out.belly = belly;
            break;
        }
        // Keep the artist's guide points attached. Relax the spans around
        // obstacles, alternating direction to limit bias in the route.
        for n in 1..path.len-1 {
            let i = if pass%2 == 0 { n } else { path.len-1-n };
            if i%INTERVALS == 0 { continue; }
            let u = (range[i]-profile.proximal)/belly;
            let radius = profile.tendon+width*fullness(profile,u,out.effort);
            var p = lerp(path[i],(path[i-1]+path[i+1])*0.5,0.6);
            for obstacle in obstacles { p = wrap_point(p,radius,obstacle); }
            path[i] = p;
        }
    }
    let finish = END_STEPS+BELLY_STEPS;
    let last = finish+END_STEPS;
    var edge = 1;
    out.peak = 0;
    out.volume = 0;
    for i in last+1 {
        let u = (i-END_STEPS)*1.0/BELLY_STEPS;
        let d = if i < END_STEPS { profile.proximal*i/END_STEPS }
                else if i > finish { out.length-profile.distal*(last-i)/END_STEPS }
                else { profile.proximal+out.belly*u };
        while edge < path.len-1 && range[edge] < d { edge++; }
        let k = ramp(d,range[edge-1],range[edge]);
        let p = if i == 0 { path[0] } else if i == last { path[path.len-1] }
                else { lerp(path[edge-1],path[edge],k) };
        let r = profile.tendon+width*fullness(profile,u,out.effort);
        if !mesh_finite(p) || !mesh_positive(r) { return Report { Status.Collapsed,i }; }
        if i > END_STEPS && i <= finish {
            let a = out.sections[i-1].radius;
            out.volume += (a*a+a*r+r*r)*out.belly*(3.14159265/(3*BELLY_STEPS));
        }
        out.peak = max(out.peak,r);
        out.sections.push(Section { p,r,d });
    }
    if !mesh_positive(out.volume) { return Report { Status.Collapsed }; }
    for i in 1..out.sections.len {
        let d = out.sections[i].center-out.sections[i-1].center;
        if !mesh_positive(length_sq(d)) { return Report { Status.Discontinuous,i-1 }; }
        if i > 1 {
            let previous = out.sections[i-1].center-out.sections[i-2].center;
            if dot(normalize(d),normalize(previous)) < 0.25 { return Report { Status.Discontinuous,i-1 }; }
        }
    }
    var worst = Report {};
    for obstacle in obstacles {
        let check = inspect_clearance(out,obstacle.capsule,obstacle.bone);
        if worst.segment < 0 || worst.clearance > check.clearance { worst = check; }
    }
    worst
}
