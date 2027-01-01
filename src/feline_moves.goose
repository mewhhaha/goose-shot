// What a cat does with its bones and its flesh, worked out once and
// played back at any second. Forces under the paws carry the weight.
namespace feline;
import .feline;
import .feline_flesh;
import .feline_track;
import .feline_run;

// One worked-out move. Poses are joint deltas, frame after frame.
root struct Take {
    rate: f32 = 240, // frames per second
    frames: i64 = 0,
    joints: i64 = 0,
    looped: bool = false,
    travel: float3 = float3_0, // from the first frame to the last
    poses: rig::Pose[>..] = [],
    down: bool[4][>..] = [], // paws that hold still on the ground
    force: f32[4][>..] = [], // in body weights
    vitals: Vitals[>..] = [],
    miss: f32 = 0, // furthest a planted paw was from its print, metres
}

fn clear(t: Take&, looped: bool) {
    t.looped = looped;
    t.frames = 0;
    t.miss = 0;
    t.poses.clear();
    t.down.clear();
    t.force.clear();
    t.vitals.clear();
}

fn seconds(t: const Take&) -> f32 { max(t.frames-1,0)/t.rate }

fn record(t: Take&, actor: const rig::Skeleton&, s: const Stance&, soft: const Soft&) {
    t.joints = actor.joints.len;
    for &j in actor.joints { t.poses.push(j.delta); }
    var down: bool[4] = [false;4];
    var force: f32[4] = [0;4];
    for p,i in s.paws { down[i] = p.planted; force[i] = p.force; }
    t.down.push(down);
    t.force.push(force);
    t.vitals.push(soft.vitals);
    t.frames += 1;
}

// Pose the actor at any second. A looped move carries on for ever.
fn play(actor: rig::Skeleton&, t: const Take&, time: f32) -> const u8[:] {
    if t.frames < 2 || actor.joints.len != t.joints { return "expected a finished move for this skeleton"; }
    if !is_finite(time) { return "invalid time"; }
    let span = t.frames-1;
    var x = (time as f64)*t.rate;
    var laps = 0.0;
    if t.looped { laps = floor(x/span); x -= laps*span; }
    x = clamp(x,0.0,span as f64);
    let i = min(floor(x) as i64,span-1);
    let part = (x-i) as f32;
    for &j,k in actor.joints {
        j.delta = rig::interpolate(t.poses[i*t.joints+k],t.poses[(i+1)*t.joints+k],part);
    }
    actor.joints[0].delta.translation += t.travel*(laps as f32);
    rig::evaluate(actor);
    ""
}

const BEATS: i64 = 96; // samples around one stride

// How high a girdle rides over a stride, from the push of its legs. The
// mean push carries the weight, the rest throws it up and lets it fall.
fn ride(load: f32[BEATS], period: f32) -> f32[BEATS] {
    var mean: f32 = 0;
    for x in load { mean += x/BEATS; }
    let dt = period/BEATS;
    var speed: f32[BEATS] = [0;BEATS];
    var height: f32[BEATS] = [0;BEATS];
    var sum: f32 = 0;
    var v0: f32 = 0;
    for x,i in load { sum += 9.81*(x/mean-1)*dt; speed[i] = sum; v0 += sum/BEATS; }
    sum = 0;
    var y0: f32 = 0;
    for x,i in speed { sum += (x-v0)*dt; height[i] = sum; y0 += sum/BEATS; }
    for &y in height { y -= y0; }
    height
}

// Push of one paw over its time on the ground. A walking leg pushes
// twice, as the weight lands on it and as it leaves.
fn shove(x: f32, dip: f32) -> f32 {
    if x <= 0 || x >= 1 { return 0; }
    let turn: f32 = 3.14159265;
    trig::sin(turn*x)+dip*trig::sin(3*turn*x)
}

fn walk(shape: const quad::Shape&) -> Walk {
    let h = shape.fore.height;
    Walk {
        stride:1.68*h,period:0.70*sqrt(h/0.24),
        sink:float2 { 0.125,0.095 }*h,toes:float2 { 0.09,0.10 }*h,
        bones:Bones {
            fore:[even(WALK_FORE[0][..]),even(WALK_FORE[1][..]),even(WALK_FORE[2][..])],hind:[even(WALK_HIND[0][..]),even(WALK_HIND[1][..]),even(WALK_HIND[2][..])],
            down:float2 { 0.62,0.62 },
        },
    }
}

// Two diagonal pairs of legs with a short flight between them.
fn trot(shape: const quad::Shape&) -> Walk {
    let h = shape.fore.height;
    Walk {
        stride:2.15*h,period:0.42*sqrt(h/0.24),
        duty:float2 { 0.46,0.45 },phases:[0.5,0,0,0.5],
        sink:float2 { 0.135,0.110 }*h,toes:float2 { 0.09,0.10 }*h,dip:0,
        bones:Bones {
            fore:[even(WALK_FORE[0][..]),even(WALK_FORE[1][..]),even(WALK_FORE[2][..])],hind:[even(WALK_HIND[0][..]),even(WALK_HIND[1][..]),even(WALK_HIND[2][..])],
            down:float2 { 0.62,0.62 },
        },
    }
}

// Trunk at one moment. Cycle counts strides from the first touchdown of
// the left hind paw.
fn walking(shape: const quad::Shape&, w: const Walk&, cycle: f32, heights: const f32[BEATS][2]&) -> Trunk {
    if w.bones.back { return running(shape,w,cycle); }
    let h = shape.fore.height;
    var reach: f32[4] = [0;4];
    for &r,i in reach {
        let duty = if i < 2 { w.duty.x } else { w.duty.y };
        r = trig::cos(6.2831853*(cycle-w.phases[i]+0.5*(1-duty)-0.01));
    }
    let fore = 0.5*(reach[0]-reach[1]);
    let hind = 0.5*(reach[2]-reach[3]);
    // Each girdle turns with its leading leg, so the spine snakes.
    let hips = -0.150*w.supple*hind;
    let ribs = -0.095*w.supple*fore;
    var t = Trunk {};
    t.bend = (ribs-hips)/2.4;
    t.yaw = hips+t.bend;
    // The side without a leg under it drops.
    let lean = 6.2831853;
    let hip_roll = 0.075*w.supple*trig::sin(lean*(cycle-w.phases[2]-0.02));
    let rib_roll = 0.055*w.supple*trig::sin(lean*(cycle-w.phases[0]-0.02));
    t.twist = rib_roll-hip_roll;
    t.roll = 0.5*(rib_roll+hip_roll);
    t.bow = w.supple*(0.05+0.02*trig::cos(2*lean*(cycle-0.1)));
    let shoulders = shape.fore.height-w.sink.x+wave(heights[0][..],cycle);
    let haunches = shape.hind.height-w.sink.y+wave(heights[1][..],cycle);
    hang(shape,t,shape.origin.y+haunches,shape.origin.y+shoulders);
    t.centre.x = shape.origin.x+h*0.022*w.supple*(trig::sin(lean*(cycle-w.phases[2]-0.02))+trig::sin(lean*(cycle-w.phases[0]-0.02)));
    t.centre.z = shape.origin.z+cycle*w.stride;
    for i in 2 {
        let phase = cycle-w.phases[i];
        t.glide[i] = v(0,h*(0.010*trig::cos(6.2831853*(phase-0.36))),h*blade_slide(w,phase));
    }
    t.tail = w.tail;
    t
}

// Where the bones put the foot joint, in the trunk's moving frame.
fn hung_paw(actor: const rig::Skeleton&, shape: const quad::Shape&, w: const Walk&, i: i64, phase: f32, travel: f32) -> float3 {
    let leg = leg_of(shape,i);
    var hang = swing_of(leg,bend_at(w,i < 2,phase).bones);
    if w.natural > 0 {
        let middle = if i < 2 { w.middle.x } else { w.middle.y };
        hang.z = middle+(hang.z-middle)*min(w.stride/w.natural,1);
    }
    let at = place_of(actor,quad::Ids {}.legs[i].root)+hang;
    v(0,at.y,at.z-travel)
}

// Choose the prints and measure what the legs leave to correct.
fn mark_steps(actor: rig::Skeleton&, shape: const quad::Shape&, w: const Walk&, heights: const f32[BEATS][2]&) -> Mark[4] {
    var out: Mark[4] = [Mark {};4];
    for &m,i in out {
        let duty = if i < 2 { w.duty.x } else { w.duty.y };
        for k in 24 {
            let phase = duty*(k+0.5)/24;
            let cycle = w.phases[i]+phase;
            let back = walking(shape,w,cycle,heights);
            carry(actor,shape,back);
            let r = grounded(shape,w,i,bend_at(w,i < 2,phase).pitch,0);
            m.print += (hung_paw(actor,shape,w,i,phase,cycle*w.stride).z+phase*w.stride-r.z)/24;
        }
        let step: f32 = 0.004;
        var miss: float3[4] = [float3_0;4];
        for &e,k in miss {
            let phase = [duty-step,duty,0.0,step][k];
            let cycle = w.phases[i]+phase;
            let back = walking(shape,w,cycle,heights);
            carry(actor,shape,back);
            e = grounded(shape,w,i,bend_at(w,i < 2,phase).pitch,m.print-phase*w.stride)-hung_paw(actor,shape,w,i,phase,cycle*w.stride);
        }
        m.off = miss[1];
        m.off_rate = (miss[1]-miss[0])*(0.5*(1-duty)/step);
        m.on = miss[2];
        m.on_rate = (miss[3]-miss[2])*(0.5*(1-duty)/step);
    }
    out
}

// Share of the swing in which a paw leaves its print, or finds the next.
const EASE: f32 = 0.5;

// Place the paws for a trunk that carry() has set.
fn place_paws(s: Stance&, actor: const rig::Skeleton&, shape: const quad::Shape&, w: const Walk&, cycle: f32, marks: const Mark[4]&) {
    for &p,i in s.paws {
        let fore = i < 2;
        let leg = leg_of(shape,i);
        let m = marks[i];
        let duty = if fore { w.duty.x } else { w.duty.y };
        let phase = cycle-w.phases[i]-floor(cycle-w.phases[i]);
        let side: f32 = if i%2 == 0 { 1 } else { -1 };
        let b = bend_at(w,fore,phase);
        let travel = cycle*w.stride;
        p = Paw { pitch:b.pitch,tilt:-b.bones.z,splay:if fore { 0.10 } else { 0.16 } };
        if phase < duty {
            p.at = grounded(shape,w,i,b.pitch,m.print-phase*w.stride);
            p.planted = b.pitch <= 0;
            // Over a stride the paws carry one body weight, more of it in front.
            p.force = shove(phase/duty,w.dip)*(if fore { 0.58 } else { 0.42 })/(2*duty*(0.6366+0.2122*w.dip));
        } else {
            let u = (phase-duty)/(1-duty);
            p.at = hung_paw(actor,shape,w,i,phase,travel);
            // Mid-swing the leg is the one in the tables.
            let go = min(u/EASE,1);
            let come = max((u-1)/EASE+1,0);
            p.at.y += glide_to(m.off.y,m.off_rate.y*EASE,0,0,go)+glide_to(0,0,m.on.y,m.on_rate.y*EASE,come);
            p.at.z += glide_to(m.off.z,m.off_rate.z*EASE,0,0,go)+glide_to(0,0,m.on.z,m.on_rate.z*EASE,come);
            // Toes clear the ground.
            let low = grounded(shape,w,i,b.pitch,0).y+0.05*shape.fore.height*4*u*(1-u);
            let room = 0.02*shape.fore.height;
            let x = p.at.y-low;
            if x < room { p.at.y = low+(if x <= -room { 0.0 } else { (x+room)*(x+room)/(4*room) }); }
        }
        if w.natural > 0 && fore && phase > duty {
            // A forefoot in the air that is lower than the bones hang it takes
            // the last one along, so that the elbow keeps its bend.
            let u = (phase-duty)/(1-duty);
            let lag = max(hung_paw(actor,shape,w,i,phase,travel).y-p.at.y,0)/leg.distal*soft(min(u,1-u)/0.15);
            let lean = trig::sin(b.bones.z);
            p.tilt += lag*lean/(lean*lean+0.15);
        }
        p.at.z += travel;
        p.at.x = shape.origin.x+side*leg.width*(if fore { w.track.x } else { w.track.y });
    }
}

// Steady the head at the height it has with the shoulders at `mean` and the
// neck at its usual rise. The neck gives up to NOD either way for that. The
// rest of the shoulders' motion carries on into the head.
const NOD: f32 = 0.20;

fn hold(actor: rig::Skeleton&, shape: const quad::Shape&, t: Trunk&, mean: f32, rise: f32, bob: f32 = 0) {
    carry(actor,shape,t);
    let from = actor.joints[quad::Ids {}.neck].world.translation;
    let long = length(shape.head);
    let goal = shape.origin.y+mean+shape.neck.y+long*trig::sin(rise)+bob;
    let want = trig::asin(clamp((goal-from.y)/long,-1.0,1.0));
    t.neck = rise+give(want-rise,NOD);
}

// Rise of the neck at a run. Cats stretch it out until the head is level
// with the back. Dogs and horses lower it only a little.
fn stretched(shape: const quad::Shape&, rise: f32) -> f32 {
    if quad::feline(shape) { clamp(trig::atan2(shape.head.y,shape.head.z)-0.75,0.35,0.55) }
    else { rise-(if shape.hoof { 0.35 } else { 0.18 }) }
}

// The step within one cycle where the bones turn most evenly. A loop that
// starts there has no corner at its seam.
fn calmest(turns: const floatq[25][:], stride: i64) -> i64 {
    let n = turns.len;
    var best = 0;
    var least: f32 = 1e30;
    for k in n {
        var corner: f32 = 0;
        for j in 25 {
            let a = turns[(k+n-stride)%n][j];
            let b = turns[k][j];
            let c = turns[(k+stride)%n][j];
            corner = max(corner,1-abs(dot(mul(conjugate(a),b),mul(conjugate(b),c))));
        }
        if corner < least { least = corner; best = k; }
    }
    best
}

fn bones_of(actor: const rig::Skeleton&) -> floatq[25] {
    var out: floatq[25] = [floatq_identity;25];
    for &q,i in out { q = actor.joints[i].delta.rotation; }
    out
}

// Shorten the steps until every paw reaches its print. The weight on the
// paws sets how the shoulders and hips ride.
fn fit_steps(actor: rig::Skeleton&, shape: const quad::Shape&, w: Walk&, heights: f32[BEATS][2]&, marks: Mark[4]&) -> const u8[:] {
    if !mesh_positive(w.stride) || !mesh_positive(w.period) || !(w.duty.x > 0.1 && w.duty.x < 0.9 && w.duty.y > 0.1 && w.duty.y < 0.9) {
        return "invalid walk";
    }
    for p in w.phases { if !(p >= 0 && p < 1) { return "invalid walk"; } }
    for g in 2 {
        var load: f32[BEATS] = [0;BEATS];
        for k in BEATS {
            for i in [2*g,2*g+1] {
                let x = (k as f32)/BEATS-w.phases[i];
                load[k] += shove((x-floor(x))/(if g == 0 { w.duty.x } else { w.duty.y }),w.dip);
            }
        }
        heights[g] = ride(load,w.period);
    }
    let low = w.sink;
    let asked = w.stride;
    for trial in 60 {
        marks = mark_steps(actor,shape,w,heights);
        var miss: f32 = 0;
        var open: f32[2] = [0;2];
        var press: f32[2] = [0;2]; // the same while the paw is down
        for k in 60 {
            var s = Stance { walking(shape,w,k/60.0,heights) };
            carry(actor,shape,s.trunk);
            place_paws(s,actor,shape,w,k/60.0,marks);
            miss = max(miss,stand(actor,shape,s));
            for i in 4 {
                let bent = angles(actor,i).y;
                let phase = k/60.0-w.phases[i];
                open[i/2] = max(open[i/2],bent);
                if phase-floor(phase) < (if i < 2 { w.duty.x } else { w.duty.y }) { press[i/2] = max(press[i/2],bent); }
            }
        }
        // A leg that locks straight snaps when it bends again.
        let reaches = miss < 0.001*shape.fore.height;
        if reaches && open[0] < w.stiff && open[1] < w.stiff { return ""; }
        // Crouch a little before taking shorter steps, as far as tables
        // from another animal leave open.
        var crouched = false;
        if w.natural > 0 {
            let drop = 0.01*shape.fore.height;
            if (!reaches || press[0] >= w.stiff) && w.sink.x < low.x+4.5*drop { w.sink.x += drop; crouched = true; }
            if (!reaches || press[1] >= w.stiff) && w.sink.y < low.y+4.5*drop { w.sink.y += drop; crouched = true; }
        }
        if crouched { continue; }
        w.stride *= 0.97;
        if w.stride < 0.5*asked { break; }
    }
    "the legs are too short or too straight for these steps"
}

// Mean height of the shoulders over a stride that moves them.
fn withers(w: const Walk&) -> f32 {
    var sum: f32 = 0;
    for x in w.bones.shoulders { sum += x/TICKS; }
    w.bones.rise[0].x+w.bones.rise[0].y*sum-w.sink.x
}

// Pose one moment of fitted steps. Returns how far the worst planted paw
// is from its print.
fn step_at(s: Stance&, actor: rig::Skeleton&, shape: const quad::Shape&, w: const Walk&, cycle: f32,
           heights: const f32[BEATS][2]&, marks: const Mark[4]&) -> f32 {
    let h = shape.fore.height;
    s.trunk = walking(shape,w,cycle,heights);
    s.trunk.glance = -s.trunk.yaw;
    if w.bones.back {
        // The eyes stay on the goal while the shoulders pitch.
        s.trunk.gaze = 0.10+0.05*trig::sin(6.2831853*(cycle-0.06));
        hold(actor,shape,s.trunk,withers(w)-0.035*h,stretched(shape,trig::asin(w.head)));
    } else {
        s.trunk.gaze = 0.13+0.025*trig::sin(12.5663706*(cycle-0.12));
        hold(actor,shape,s.trunk,h-w.sink.x,trig::asin(w.head),0.012*h*trig::sin(12.5663706*(cycle-0.05)));
    }
    carry(actor,shape,s.trunk);
    place_paws(s,actor,shape,w,cycle,marks);
    stand(actor,shape,s)
}

// Carry the head and the tail as this animal does when it stands, and
// bend the trunk less than a cat.
fn manner(shape: const quad::Shape&, w: Walk&) {
    w.head = shape.head.y/length(shape.head);
    for link,i in shape.tail { w.tail[max(i-1,0)] = trig::atan2(link.y,-link.z); }
    w.tail[3] = w.tail[2];
    w.supple = if shape.hoof { 0.25 } else { 0.55 };
}

// What one pair of legs asks for while its paws are down: the height of
// its girdle, or how far the trunk tables are above that, the stride and
// how far ahead of the joint the paws stand on average.
fn support(shape: const quad::Shape&, w: const Walk&, fore: bool) -> float3 {
    let leg = if fore { shape.fore } else { shape.hind };
    let duty = if fore { w.duty.x } else { w.duty.y };
    let g = if fore { 0 } else { 1 };
    var tall: f32 = 0;
    var slope: f32 = 0;
    var spread: f32 = 0;
    var ahead: f32 = 0;
    for k in 24 {
        // The middle of the support, where the paw is surely still.
        let x = 0.6*((k+0.5)/24.0-0.5) as f32;
        let phase = duty*(x+0.5);
        let b = bend_at(w,fore,phase);
        let at = swing_of(leg,b.bones);
        let sole = rolled(leg.sole,if fore { w.toes.x } else { w.toes.y },b.pitch);
        var high = sole.y-at.y;
        if w.bones.back {
            let cycle = w.phases[2*g]+phase;
            let t = if fore { wave(w.bones.shoulders[..],cycle) } else { wave(w.bones.hips[..],cycle) };
            high = w.bones.rise[g].x+w.bones.rise[g].y*t-high;
        }
        tall += high/24;
        let z = at.z-sole.x+(if fore { shape.fore.height*blade_slide(w,phase) } else { 0.0 });
        slope += z*x;
        ahead += z/24;
        spread += x*x;
    }
    v(tall,-slope/spread/duty,ahead)
}

// Take the stride and the height of the trunk from what the legs do, for
// tables that come from another animal.
fn suit(shape: const quad::Shape&, w: Walk&) {
    w.stride = 0;
    for g in 2 {
        let fore = g == 0;
        let leg = if fore { shape.fore } else { shape.hind };
        var level: f32 = 0; // mean height the trunk tables ask for
        if w.bones.back {
            for k in TICKS { level += (w.bones.rise[g].x+w.bones.rise[g].y*(if fore { w.bones.shoulders[k] } else { w.bones.hips[k] }))/TICKS; }
        }
        if fore && w.bones.placed {
            // This shoulder joint can sit higher than the measured one. Swing
            // the arm until the paws stand under it as they did there.
            for k in 6 {
                let off = w.bones.ahead*(leg.upper+leg.lower+leg.distal)-support(shape,w,true).z;
                w.bones.lean = clamp(w.bones.lean+off/(leg.upper+0.7*leg.lower),-0.6,0.6);
            }
        }
        var need = float3_0;
        for k in 25 {
            // Bend legs that would lift the body above where it stands.
            if fore { w.bones.fold.x = 0.02*k; } else { w.bones.fold.y = 0.02*k; }
            need = support(shape,w,fore);
            if (if w.bones.back { level-need.x } else { need.x }) < 0.975*leg.height { break; }
        }
        let down = if w.bones.back { need.x } else { leg.height-need.x };
        if fore { w.sink.x = down; } else { w.sink.y = down; }
        w.stride += 0.5*need.y;
        if fore { w.middle.x = need.z; } else { w.middle.y = need.z; }
    }
    w.stride = max(w.stride,0.2*shape.fore.height);
    w.natural = w.stride;
}

// Tables of 20 angles per bone, measured on another animal. The blade is
// how far the shoulder slides along the ribs, against a cat's.
fn traced(fore: const f32[20][3]&, hind: const f32[20][3]&, duty: float2, blade: f32) -> Bones {
    Bones {
        fore:[even(fore[0][..]),even(fore[1][..]),even(fore[2][..])],
        hind:[even(hind[0][..]),even(hind[1][..]),even(hind[2][..])],
        down:duty,blade:blade,
    }
}

// Steps for a shape from such tables, ready for stroll(). The carriage,
// stride and height of the trunk follow from the shape.
fn paced(shape: const quad::Shape&, b: const Bones&, period: f32, phases: f32[4], track: float2, dip: f32) -> Walk {
    let h = shape.fore.height;
    var w = Walk {
        stride:h,period:period,duty:b.down,phases:phases,track:track,
        toes:(if shape.hoof { float2 { 0.05,0.05 } } else { float2 { 0.09,0.09 } })*h,dip:dip,bones:b,stiff:162,
    };
    manner(shape,w);
    suit(shape,w);
    w
}

// Work out a loop of two strides with a walk, trot or run.
fn stroll(out: Take&, actor: rig::Skeleton&, shape: const quad::Shape&, var w: Walk) -> const u8[:] {
    let soft_body = actor.joints.len >= 25+FLESH;
    if !quad::matches(actor,shape) { return "the actor and the shape are not the same animal"; }
    clear(out,true);
    rig::reset(actor);
    let list = flesh(shape,actor);
    var heights: f32[BEATS][2] = [[0;BEATS];2];
    var marks: Mark[4] = [Mark {};4];
    var issue: const u8[:] = "";
    for trial in 4 {
        var fitted = w;
        issue = fit_steps(actor,shape,fitted,heights,marks);
        if issue == "" { w = fitted; break; }
        if !(w.natural > 0) { break; }
        // Photos show a foot on the ground up to a frame after it has let
        // go, and that asks the leg for more than it reaches.
        w.duty *= 0.94;
        w.bones.down *= 0.94;
        let far = w.stride;
        suit(shape,w);
        w.stride = min(w.stride,far);
    }
    if issue != "" { return issue; }
    let steps = max(48,floor(240*w.period+0.5) as i64);
    let dt = w.period/steps;
    out.rate = 1/dt;
    var turns: floatq[25][>..] = [];
    for k in steps {
        var s = Stance {};
        step_at(s,actor,shape,w,(k as f32)/steps,heights,marks);
        turns.push(bones_of(actor));
    }
    var soft = Soft {};
    let from = (if w.bones.back { 12 } else { 6 })*steps+calmest(turns[..],if w.bones.back { steps/36 } else { 3 });
    for k in from+2*steps+1 {
        // The pose repeats, so a long warm-up costs no precision.
        let cycle = (k as f32)/steps;
        var s = Stance {};
        let miss = step_at(s,actor,shape,w,cycle,heights,marks);
        // Two strides hold whole breaths and heartbeats and close the loop.
        soft.vitals = if w.bones.back { Vitals { 0.9,90/w.period,60/w.period,cycle*1.5,cycle+0.35 } }
                      else { Vitals { 0.08,60/(w.period*0.4),30/w.period,cycle*2.5,cycle*0.5 } };
        var force: f32[4] = [0;4];
        for p,i in s.paws { force[i] = p.force; }
        if soft_body { settle(soft,actor,shape,list,force,dt); }
        if k < from { continue; }
        out.miss = max(out.miss,miss);
        record(out,actor,s,soft);
    }
    // Start at the origin.
    let shift = v(0,0,(from as f32)/steps*w.stride);
    for f in out.frames { out.poses[f*out.joints].translation -= shift; }
    out.travel = v(0,0,2*w.stride);
    rig::reset(actor);
    ""
}
