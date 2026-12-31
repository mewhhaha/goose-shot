// Four independent contact schedules drive one measured quadruped.
namespace gait;
import .quad;

// One stride runs from a foot's touchdown to its next touchdown.
// Distances in metres, period in seconds, duty and phases in cycles.
struct Motion {
    stride: f32,
    period: f32,
    duty: f32,
    lift: f32,
    phases: f32[4] = [0.25,0.75,0,0.5], // ForeL ForeR HindL HindR
    slope: float2 = float2_0, // ground rise per metre along X and Z
}

// Outside the entire signed ankle range. Zero is a straight, rigid ankle.
const AUTO_COUPLING: f32 = -3;

// Each target is a foot pivot. The sole meets ground when planted.
struct Foot {
    phase: f32 = 0,
    planted: bool = false,
    load: f32 = 0, // smooth support weight, not force in newtons
    ground: float3 = float3_0,
    target: float3 = float3_0,
    rotation: floatq = floatq_identity,
    residual: f32 = 0,
    limited: bool = false,
    fold: f32 = 0, // wrist or hock bend in recovery
    cushion: f32 = 0, // ankle flexion through landing and lift-off
    toe: f32 = 0, // forward offset of sole contact from the pivot, metres
    coupling: f32 = AUTO_COUPLING, // optional carpus or hock ratio for this phase
}

// A generated profile can ask for more extension or flexion than a
// custom limb permits. The feasible ratios form one interval containing
// the bind ratio. Approach its edge from inside to keep rounded values
// feasible. Explicit IK requests and reports must still validate as-is.
fn fit_coupling(leg: const quad::Leg&, requested: f32) -> f32 {
    if !is_finite(requested) || requested == AUTO_COUPLING { return requested; }
    var outside = clamp(requested,-1,2);
    if quad::valid_coupling(leg,outside) { return outside; }
    if outside < 0 && leg.min_ankle == 0 { return 0; }
    var inside = leg.ratio;
    // If zero is feasible, stay on the requested side of straight
    // even when the allowed extension is smaller than the search step.
    if outside < 0 && leg.min_ankle < 0 { inside = 0; }
    for step in 26 {
        let trial = 0.5*(inside+outside);
        if quad::valid_coupling(leg,trial) { inside = trial; }
        else { outside = trial; }
    }
    inside
}

// A custom ankle can have a smaller range than the elbow or stifle.
fn folded(var leg: quad::Leg, fold: f32, peak: f32) -> quad::Leg {
    if fold > 0 {
        let cap = if leg.min_flex*peak > leg.max_ankle {
            max(leg.ratio,0.999999*leg.max_ankle/leg.min_flex)
        } else { peak };
        leg.ratio = lerp(leg.ratio,cap,fold);
    }
    leg
}

// Preserve the standing-range wrist adjustment for callers of plant().
fn recovery(var shape: quad::Shape, i: i64, foot: Foot) -> quad::Shape {
    if i < 2 { shape.fore = folded(shape.fore,foot.fold,1); }
    shape
}

// Use the same coupling on the initial swing and after a hit. A horse
// can flex its carpus further than its elbow without changing the bind.
fn swing_leg(shape: quad::Shape, i: i64, foot: Foot) -> quad::Leg {
    if foot.coupling != AUTO_COUPLING {
        var leg = if i < 2 { shape.fore } else { shape.hind };
        leg.ratio = foot.coupling;
        return leg;
    }
    if !shape.hoof {
        return if i < 2 { recovery(shape,i,foot).fore } else { shape.hind };
    }
    if i < 2 {
        let amount = lerp(foot.fold,1 as f32,foot.cushion);
        return folded(shape.fore,amount,2);
    }
    let hock = folded(shape.hind,foot.fold,1);
    folded(hock,foot.cushion,1.10)
}

// Horizontal travel along +Z from the floor origin and actual IK errors.
struct Report {
    message: const u8[:] = "",
    travel: f32 = 0,
    speed: f32 = 0,
    cycle: f32 = 0,
    blend: f32 = 0,
    feet: Foot[4] = [Foot {};4],
    residual: f32 = 0,
    limited: bool = false,
}

// Similar animals take longer steps on longer legs, with time scaling
// like the period of a pendulum. Edit any of the suggested values.
fn preset(shape: quad::Shape, fast: bool) -> Motion {
    let h = shape.fore.height;
    let scale = sqrt(h/0.55);
    let short = shape.fore.distal < h*0.19;
    if fast {
        let period: f32 = if shape.hoof { 0.39 } else if short { 0.49 } else { 0.44 };
        let duty: f32 = if shape.hoof { 0.42 } else if short { 0.47 } else { 0.45 };
        let stride: f32 = if shape.hoof { 1.32 } else if short { 1.18 } else { 1.26 };
        let lift: f32 = if shape.hoof { 0.165 } else { 0.15 };
        return Motion { h*stride,scale*period,duty,h*lift,[0.375,0.875,0.875,0.375] };
    }
    let period: f32 = if shape.hoof { 0.63 } else if short { 0.78 } else { 0.70 };
    let duty: f32 = if shape.hoof { 0.62 } else if short { 0.66 } else { 0.64 };
    let stride: f32 = if shape.hoof { 0.90 } else if short { 0.84 } else { 0.88 };
    let offset: f32 = if shape.hoof { 0.25 } else if short { 0.19 } else { 0.23 };
    Motion { h*stride,scale*period,duty,0.11*h,[offset,offset+0.5,0,0.5] }
}

// Four-beat lateral walk. Each hind foot lands before the forefoot on its side.
fn walk(shape: quad::Shape) -> Motion { preset(shape,false) }

// Two diagonal pairs with a brief flight between supports.
fn trot(shape: quad::Shape) -> Motion { preset(shape,true) }

struct Clock {
    a: Motion,
    b: Motion,
    start: f64,
    duration: f64,
    rate: f64,
    rate_end: f64,
    speed: f64,
    speed_end: f64,
}

fn valid(m: Motion) -> bool {
    if !mesh_positive(m.period) || !(m.duty > 0 && m.duty < 1) ||
       !mesh_positive(m.lift) || !mesh_positive(m.stride) ||
       !is_finite(length_sq(m.slope)) { return false; }
    for p in m.phases { if !(p >= 0 && p < 1) { return false; } }
    true
}

fn curve(t: f64) -> f64 {
    let u = clamp(t,0.0,1.0);
    u*u*u*(10+u*(6*u-15))
}

// Integral of the quintic blend. Integrating both frequency and speed
// keeps time, velocity and acceleration continuous at either end.
fn elapsed(c: Clock, time: f64) -> f64 {
    let t = time-c.start;
    if t <= 0 { return 0; }
    if t >= c.duration { return t-0.5*c.duration; }
    let u = t/c.duration;
    t*u*u*u*(2.5+u*(u-3))
}

fn advance(c: Clock, time: f64) -> f64 {
    let after = elapsed(c,time);
    (time-after)*c.speed+after*c.speed_end
}

fn cycles(c: Clock, time: f64) -> f64 {
    let after = elapsed(c,time);
    (time-after)*c.rate+after*c.rate_end
}

fn blend(c: Clock, time: f64) -> f64 { curve((time-c.start)/c.duration) }

// Absolute event times come from the clock, never a previous frame. Only
// events inside the change of gait need a bounded monotone root search.
fn event(c: Clock, beat: f64, change: f64) -> f64 {
    if c.a == c.b || beat <= c.start*c.rate { return beat/c.rate; }
    var lo = c.start;
    var hi = lo+c.duration;
    let stop = cycles(c,hi);
    if beat+change >= stop { return hi+(beat+change-stop)/c.rate_end; }
    // Bound a nearby step by the slower cadence even during long blends.
    hi = min(hi,max(beat,beat+change)/min(c.rate,c.rate_end));
    for iteration in 40 {
        let t = (lo+hi)*0.5;
        if cycles(c,t) < beat+change*blend(c,t) { lo = t; } else { hi = t; }
    }
    (lo+hi)*0.5
}

fn shift(c: Clock, i: i64) -> f64 {
    let d = (c.b.phases[i] as f64)-c.a.phases[i];
    d-floor(d+0.5)
}

// Center each stance on the distance traversed while the foot is down.
// A transition can change both cadence and support time during the plant.
fn anchor(c: Clock, beat: f64, change: f64) -> f64 {
    let touch = event(c,beat,change);
    let off = event(c,beat+c.a.duty,change+c.b.duty-c.a.duty);
    0.5*(advance(c,touch)+advance(c,off))
}

fn place(shape: quad::Shape, i: i64, c: Clock, cycle: f64, mix: f64, terrain: floatq) -> Foot {
    let change = shift(c,i);
    let local = cycle-c.a.phases[i]-mix*change;
    let duty = c.a.duty+mix*((c.b.duty as f64)-c.a.duty);
    // The three float32 operations in period*(stride_number+offset+duty)
    // can each round by up to 2^-24 times the elapsed time.
    // Keep the snap windows separate even for very short intervals.
    let tolerance = min(0.25*min(duty,1-duty),1.8e-7*(1+cycle));
    let step = floor(local+tolerance);
    let p = local-step;
    let phase = if abs(p) <= tolerance { 0.0 } else if abs(p-duty) <= tolerance { duty } else { p };
    let beat = step+c.a.phases[i];
    let support = phase < duty;
    let u = clamp((phase-duty)/(1-duty),0.0,1.0);
    let start = anchor(c,beat,change);
    var travel = start;
    if !support { travel += curve(u)*(anchor(c,beat+1,change)-start); }
    let wave = if support { trig::sin(PI*phase/duty) } else { 0.0 };
    let arc = (16*u*u*(1-u)*(1-u)) as f32;
    let leg = if i < 2 { shape.fore } else { shape.hind };
    let side: f32 = if i%2 == 0 { 1 } else { -1 };
    let pivot = v(0,leg.sole,0);
    let neutral = quad::neutral(shape,i)-shape.origin-pivot;
    let offset = rotate(terrain,neutral+v(side*leg.width*0.12*arc,0,0));
    let z = travel as f32;
    let ground = shape.origin+v(0,c.a.slope.y*z,z)+offset;
    let lift = lerp(c.a.lift,c.b.lift,mix as f32);
    let toe = spin(v(1,0,0),arc*(0.62-0.91*(u as f32)));
    let turn = mul(terrain,toe);
    let target = ground+rotate(terrain,v(0,lift*arc,0))+rotate(turn,pivot);
    Foot { phase as f32,support,(wave*wave) as f32,ground,target,turn }
}

// Compose desired bind-relative attitudes in the slope's frame.
// Adjacent differences let the neck steady the head as the trunk rolls.
fn attitude(yaw: f32, pitch: f32, roll: f32) -> floatq {
    mul(spin(v(0,1,0),yaw),mul(spin(v(1,0,0),pitch),spin(v(0,0,1),roll)))
}

fn torso(s: rig::Skeleton&, ids: quad::Ids, shape: quad::Shape, c: Clock,
         report: Report, terrain: floatq) {
    let h = shape.fore.height;
    let feet = report.feet;
    let fore = feet[0].load-feet[1].load;
    let hind = feet[2].load-feet[3].load;
    let load = feet[0].load+feet[1].load+feet[2].load+feet[3].load;
    let duty = lerp(c.a.duty,c.b.duty,report.blend);
    var reach: f32[4] = [0;4];
    for foot,i in feet {
        reach[i] = -trig::sin(6.2831853*(foot.phase-duty*0.5));
        if i < 2 {
            // The scapula glides forward with the limb, then retracts
            // under load. Translate in the chest frame even on bent binds.
            let root = ids.legs[i].root;
            let blade = v(0,h*(0.01-0.017*foot.load),h*0.054*reach[i]);
            s.joints[root].delta.translation = rotate(conjugate(s.joints[root].bind.rotation),blade);
        }
    }
    let stride = reach[3]-reach[2];
    let sway = h*(0.028*hind+0.009*fore);
    let rise = h*(0.009-0.016*load);
    let z = report.travel;
    let floor_at = shape.origin+v(0,c.a.slope.y*z,z);
    let hips = rotate(terrain,v(sway,shape.hind.height+rise,-0.5*shape.length));
    let pelvis = attitude(0.018*stride,0.008*(1-load),0.032*hind);
    let spine = attitude(0.054*(fore-hind)-0.018*stride,0.009*(load-1),0.018*fore);
    let chest = attitude(0.035*(reach[1]-reach[0]),0.014*(load-1),0.03*fore);
    s.joints[ids.pelvis].delta = rig::Pose { floor_at+hips-s.joints[ids.pelvis].bind.translation,
                                            mul(terrain,pelvis) };
    s.joints[ids.spine].delta.rotation = mul(conjugate(pelvis),spine);
    s.joints[ids.chest].delta.rotation = mul(conjugate(spine),chest);

    let angle = 6.2831853*(feet[0].phase-duty*0.5);
    let nod = trig::sin(2*angle-0.8);
    let neck = attitude(-0.024*trig::sin(angle-0.5),0.046*nod,0.013*fore);
    let head = attitude(-0.016*trig::sin(angle-0.9),0.021*trig::sin(2*angle-1.3),0.007*hind);
    s.joints[ids.neck].delta.rotation = mul(conjugate(chest),neck);
    s.joints[ids.head].delta.rotation = mul(conjugate(neck),head);
    // A wave moves down the tail later than the pelvic swing.
    for joint,i in ids.tail {
        let lag = angle-0.7-0.56*i;
        s.joints[joint].delta.rotation = attitude(-0.095*trig::sin(lag),0.038*trig::sin(2*lag),0);
    }
    rig::evaluate(s);
}

fn solve(s: rig::Skeleton&, ids: quad::Ids, shape: quad::Shape, time: f32,
         a: Motion, b: Motion, start: f64, duration: f64) -> Report {
    if !(time >= 0 && is_finite(time) && start >= 0 && is_finite(start) &&
         duration > 0 && is_finite(duration) && start+duration > start) {
        return Report { "invalid gait time or transition" };
    }
    if !valid(a) || !valid(b) || a.slope != b.slope { return Report { "invalid gait or changing ground plane" }; }
    let one: f64 = 1;
    let c = Clock { a,b,start,duration,one/a.period,one/b.period,
                    (a.stride as f64)/a.period,(b.stride as f64)/b.period };
    let cycle = cycles(c,time);
    let mix = if a == b { 0.0 } else { blend(c,time) };
    let distance = advance(c,time);
    if cycle > 65536 || !is_finite(distance as f32) || !is_finite((distance as f32)*a.slope.y) ||
       !is_finite(c.speed as f32) || !is_finite(c.speed_end as f32) {
        return Report { "gait seek out of range" };
    }
    for i in 4 {
        // Peak quintic slope is 1.875. Touchdown and liftoff must both
        // advance monotonically as the phase schedule changes.
        let change = shift(c,i);
        if 1.875*(change+max(0.0,(b.duty as f64)-a.duty)) >= duration*min(c.rate,c.rate_end) {
            return Report { "lengthen the gait transition to keep footfalls in order" };
        }
    }

    if ids != (quad::Ids {}) || !quad::valid_shape(shape) || !quad::matches(s,shape) {
        return Report { "gait shape must match the quadruped bind" };
    }
    for i in 9 {
        if s.joints[i].bind.rotation != floatq_identity { return Report { "expected unrotated trunk bind" }; }
    }
    // Start the animal from bind on every seek. Preserve any extra joint
    // deltas, e.g. a bridle socket. Keep all changes private until success.
    var work = rig::Skeleton {};
    if !body::guard_pose(work,s) { return Report { "invalid quadruped pose" }; }
    for i in 25 { work.joints[i].delta = rig::Pose {}; }
    // Keep forward pointing along the path even on a side slope.
    let grade = trig::atan2(a.slope.y,1 as f32);
    let bank = trig::atan2(a.slope.x,sqrt(1+a.slope.y*a.slope.y));
    let terrain = attitude(0,-grade,bank);
    var result = Report { travel:distance as f32,speed:lerp(c.speed as f32,c.speed_end as f32,mix as f32),
                          cycle:cycle as f32,blend:mix as f32 };
    for i in 4 {
        let foot = place(shape,i,c,cycle,mix,terrain);
        if !mesh_finite(foot.target) { return Report { "gait target out of range" }; }
        result.feet[i] = foot;
    }
    torso(work,ids,shape,c,result,terrain);
    for &foot,i in result.feet {
        let pin = quad::plant(work,ids,shape,i,foot.target,foot.rotation);
        if pin.message != "" { return Report { pin.message }; }
        foot.residual = pin.residual;
        foot.limited = pin.limited;
        result.residual = max(result.residual,pin.residual);
        result.limited = result.limited || pin.limited;
    }
    for j,i in work.joints { s.joints[i] = j; }
    result
}

// Seek a measured quadruped to any second in a steady walk or trot.
fn pose(s: rig::Skeleton&, ids: quad::Ids, shape: quad::Shape, time: f32, motion: Motion) -> Report {
    solve(s,ids,shape,time,motion,motion,0,1)
}

// Change stride, contact order and tempo without sliding planted feet.
// Start and duration are seconds. Use this same call for the whole clip.
fn transition(s: rig::Skeleton&, ids: quad::Ids, shape: quad::Shape, time: f32,
              from: Motion, to: Motion, start: f32, duration: f32) -> Report {
    solve(s,ids,shape,time,from,to,start,duration)
}
