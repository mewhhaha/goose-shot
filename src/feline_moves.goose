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
    }
}

// Two diagonal pairs of legs with a short flight between them.
fn trot(shape: const quad::Shape&) -> Walk {
    let h = shape.fore.height;
    Walk {
        stride:2.15*h,period:0.42*sqrt(h/0.24),
        duty:float2 { 0.46,0.45 },phases:[0.5,0,0,0.5],
        sink:float2 { 0.135,0.110 }*h,toes:float2 { 0.09,0.10 }*h,dip:0,
    }
}

// Trunk at one moment. Cycle counts strides from the first touchdown of
// the left hind paw.
fn walking(shape: const quad::Shape&, w: const Walk&, cycle: f32, heights: const f32[BEATS][2]&) -> Trunk {
    if w.run { return running(shape,w,cycle); }
    let h = shape.fore.height;
    var reach: f32[4] = [0;4];
    for &r,i in reach {
        let duty = if i < 2 { w.duty.x } else { w.duty.y };
        r = trig::cos(6.2831853*(cycle-w.phases[i]+0.5*(1-duty)-0.01));
    }
    let fore = 0.5*(reach[0]-reach[1]);
    let hind = 0.5*(reach[2]-reach[3]);
    // Each girdle turns with its leading leg, so the spine snakes.
    let hips = -0.150*hind;
    let ribs = -0.095*fore;
    var t = Trunk {};
    t.bend = (ribs-hips)/2.4;
    t.yaw = hips+t.bend;
    // The side without a leg under it drops.
    let lean = 6.2831853;
    let hip_roll = 0.075*trig::sin(lean*(cycle-w.phases[2]-0.02));
    let rib_roll = 0.055*trig::sin(lean*(cycle-w.phases[0]-0.02));
    t.twist = rib_roll-hip_roll;
    t.roll = 0.5*(rib_roll+hip_roll);
    t.bow = 0.05+0.02*trig::cos(2*lean*(cycle-0.1));
    let shoulders = shape.fore.height-w.sink.x+wave(heights[0][..],cycle);
    let haunches = shape.hind.height-w.sink.y+wave(heights[1][..],cycle);
    hang(shape,t,shape.origin.y+haunches,shape.origin.y+shoulders);
    t.centre.x = shape.origin.x+h*0.022*(trig::sin(lean*(cycle-w.phases[2]-0.02))+trig::sin(lean*(cycle-w.phases[0]-0.02)));
    t.centre.z = shape.origin.z+cycle*w.stride;
    for i in 2 {
        let phase = cycle-w.phases[i];
        t.glide[i] = v(0,h*(0.010*trig::cos(6.2831853*(phase-0.36))),h*blade_slide(w,phase));
    }
    t.tail = [0.30,0.02,0.05,0.75];
    t
}

// Where the bones put the foot joint, in the trunk's moving frame.
fn hung_paw(actor: const rig::Skeleton&, shape: const quad::Shape&, w: const Walk&, i: i64, phase: f32, travel: f32) -> float3 {
    let leg = leg_of(shape,i);
    let at = place_of(actor,quad::Ids {}.legs[i].root)+swing_of(leg,bend_at(w,i < 2,phase).bones);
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
            p.at.y += glide_to(m.off.y,m.off_rate.y,m.on.y,m.on_rate.y,u);
            p.at.z += glide_to(m.off.z,m.off_rate.z,m.on.z,m.on_rate.z,u);
            // Toes clear the ground.
            let low = grounded(shape,w,i,b.pitch,0).y+0.05*shape.fore.height*4*u*(1-u);
            let room = 0.02*shape.fore.height;
            let x = p.at.y-low;
            if x < room { p.at.y = low+(if x <= -room { 0.0 } else { (x+room)*(x+room)/(4*room) }); }
        }
        p.at.z += travel;
        p.at.x = shape.origin.x+side*leg.width*(if fore { w.track.x } else { w.track.y });
    }
}

// Rise of the neck that holds the head at a height, however the chest moves.
fn hold(actor: rig::Skeleton&, shape: const quad::Shape&, t: Trunk&, height: f32) {
    carry(actor,shape,t);
    let from = actor.joints[quad::Ids {}.neck].world.translation;
    t.neck = trig::asin((height-from.y)/length(shape.head));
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
    for trial in 20 {
        marks = mark_steps(actor,shape,w,heights);
        var miss: f32 = 0;
        var open: f32 = 0;
        for k in 60 {
            var s = Stance { walking(shape,w,k/60.0,heights) };
            carry(actor,shape,s.trunk);
            place_paws(s,actor,shape,w,k/60.0,marks);
            miss = max(miss,stand(actor,shape,s));
            for i in 4 { open = max(open,angles(actor,i).y); }
        }
        // A leg that locks straight snaps when it bends again.
        if miss < 0.001*shape.fore.height && open < 158 { return ""; }
        w.stride *= 0.97;
    }
    "the legs are too short or too straight for a cat's steps"
}

// Pose one moment of fitted steps. Returns how far the worst planted paw
// is from its print.
fn step_at(s: Stance&, actor: rig::Skeleton&, shape: const quad::Shape&, w: const Walk&, cycle: f32,
           heights: const f32[BEATS][2]&, marks: const Mark[4]&) -> f32 {
    let h = shape.fore.height;
    s.trunk = walking(shape,w,cycle,heights);
    s.trunk.glance = -s.trunk.yaw;
    if w.run {
        // The eyes stay on the goal while the shoulders pitch.
        s.trunk.gaze = 0.10+0.05*trig::sin(6.2831853*(cycle-0.06));
        hold(actor,shape,s.trunk,shape.origin.y+0.76*h+shape.neck.y+0.20*length(shape.head));
    } else {
        s.trunk.gaze = 0.13+0.025*trig::sin(12.5663706*(cycle-0.12));
        hold(actor,shape,s.trunk,shape.origin.y+h-w.sink.x+shape.neck.y+0.60*length(shape.head)+0.012*h*trig::sin(12.5663706*(cycle-0.05)));
    }
    carry(actor,shape,s.trunk);
    place_paws(s,actor,shape,w,cycle,marks);
    stand(actor,shape,s)
}

// Work out a loop of two strides with a walk, trot or run.
fn stroll(out: Take&, actor: rig::Skeleton&, shape: const quad::Shape&, var w: Walk) -> const u8[:] {
    if actor.joints.len != 25+FLESH || !quad::matches(actor,shape) { return "expected a cat with flesh, call feline::build"; }
    clear(out,true);
    rig::reset(actor);
    let list = flesh(shape,actor);
    var heights: f32[BEATS][2] = [[0;BEATS];2];
    var marks: Mark[4] = [Mark {};4];
    let issue = fit_steps(actor,shape,w,heights,marks);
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
    let from = (if w.run { 12 } else { 6 })*steps+calmest(turns[..],if w.run { steps/36 } else { 3 });
    for k in from+2*steps+1 {
        // The pose repeats, so a long warm-up costs no precision.
        let cycle = (k as f32)/steps;
        var s = Stance {};
        let miss = step_at(s,actor,shape,w,cycle,heights,marks);
        // Two strides hold whole breaths and heartbeats and close the loop.
        soft.vitals = if w.run { Vitals { 0.9,90/w.period,60/w.period,cycle*1.5,cycle+0.35 } }
                      else { Vitals { 0.08,60/(w.period*0.4),30/w.period,cycle*2.5,cycle*0.5 } };
        var force: f32[4] = [0;4];
        for p,i in s.paws { force[i] = p.force; }
        settle(soft,actor,shape,list,force,dt);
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
