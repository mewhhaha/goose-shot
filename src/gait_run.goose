// Asymmetric running on level ground. The clock starts on the first
// hind strike. Every event refers to that same clock, including on seeks.
namespace gait;
import .gait;

struct Run {
    stride: f32, period: f32, // metres and seconds per full cycle
    phases: f32[4], // touchdown times in cycles, ForeL ForeR HindL HindR
    duty: f32[4], // contact times in cycles, same order
    flex: f32, // extra lumbar pitch at gathering, radians per segment
}

// The leading forefoot lands last. Fast dogs and cats use opposite
// leads at the two girdles. A galloping horse uses the same side.
fn gallop(shape: quad::Shape, lead_left: bool = false) -> Run {
    let h = shape.fore.height;
    let cat = shape.fore.distal < h*0.19;
    var run = if shape.hoof {
        Run { h*4.10,0.45*sqrt(h/1.40),[0.29,0.49,0,0.175],[0.259,0.26,0.27,0.259],0.044 }
    } else if cat {
        Run { h*4.05,0.30*sqrt(h/0.25),[0.392,0.608,0.139,0],[0.253,0.241,0.253,0.266],0.19 }
    } else {
        Run { h*4.32,0.30*sqrt(h/0.55),[0.481,0.620,0.165,0],[0.215,0.228,0.241,0.266],0.183 }
    };
    if lead_left {
        for i in [0,2] {
            let first = run.phases[i];
            run.phases[i] = run.phases[i+1];
            run.phases[i+1] = first;
            let duty = run.duty[i];
            run.duty[i] = run.duty[i+1];
            run.duty[i+1] = duty;
        }
    }
    run
}

// Profile over the unsupported fraction of each leg's cycle. Coordinates
// are toe pitch, sole height and fore-aft offset in shoulder heights.
// The carpus folds on the return. The hock trails, then swings through.
fn stroke(fore: bool, hoof: bool, u: f32, half: f32, speed: f32) -> float3 {
    let start = v(0,0,-half);
    let end = v(0,0,half);
    let p: float3[9] = if fore && hoof {
        [start,v(0.71,0.238,-0.58),v(1.05,0.238,-0.44),v(1.07,0.244,-0.309),
         v(0.89,0.286,-0.081),v(0.63,0.288,0.212),v(0.33,0.226,0.516),v(-0.02,0.123,0.656),end]
    } else if fore {
        [start,v(0.78,0.32,-0.992),v(1.15,0.406,-1.102),v(1.17,0.353,-0.712),
         v(0.79,0.299,0.104),v(0.26,0.324,0.62),v(0.086,0.328,0.956),v(-0.09,0.216,0.889),end]
    } else if hoof {
        [start,v(0.58,0.169,-0.646),v(0.80,0.270,-0.613),v(0.72,0.270,-0.345),
         v(0.52,0.245,0.016),v(0.274,0.244,0.313),v(0.02,0.269,0.499),v(-0.109,0.163,0.575),end]
    } else {
        [start,v(0.73,0.265,-0.845),v(1.04,0.381,-0.928),v(0.71,0.326,-0.721),
         v(0.54,0.311,-0.243),v(0.19,0.287,0.431),v(-0.08,0.325,0.934),v(-0.214,0.350,0.981),end]
    };
    // Match the exact backwards velocity relative to the body at each
    // boundary. A stationary foot leaves the ground with zero world speed.
    let i = min(floor(8*u) as i64,7);
    let t = 8*u-i;
    let tangent = v(0,0,-speed/8);
    let a = if i == 0 { tangent } else { (p[i+1]-p[i-1])*0.5 };
    let b = if i == 7 { tangent } else { (p[i+2]-p[i])*0.5 };
    lerp(p[i],p[i+1],t*t*(3-2*t))+t*(1-t)*((1-t)*a-t*b)
}

fn step_run(shape: quad::Shape, r: Run, cycle: f64, i: i64) -> Foot {
    let h = shape.fore.height;
    let fore = i < 2;
    let leg = if fore { shape.fore } else { shape.hind };
    let duty = r.duty[i];
    let local = cycle-r.phases[i];
    let eps = min(0.25*(min(duty,1-duty) as f64),1.8e-7*(1+cycle));
    let count = floor(local+eps);
    let p = local-count;
    let phase = if abs(p) <= eps { 0.0 } else if abs(p-duty) <= eps { duty as f64 } else { p };
    let plant = phase < duty;
    let mid = count+r.phases[i]+0.5*duty;
    let leading = r.phases[i] > r.phases[if i%2 == 0 { i+1 } else { i-1 }];
    let bias: f32 = if leading { 0.035 } else { -0.035 };
    let side: f32 = if i%2 == 0 { 1 } else { -1 };
    let dog = !shape.hoof && shape.fore.distal >= h*0.19;
    // In a deep gather the paws pass each other. Keep each track at a
    // fixed lateral offset through support, including the first catch.
    let track = if !dog { 0.0 } else if fore { -0.058 } else { 0.139 };
    let base = quad::neutral(shape,i)+v(h*side*track,-leg.sole,h*bias);
    // At lift the sole is still on its anchor, with support switched off.
    // Reconstructing it from the rounded seek time can move it on long runs.
    if phase <= duty {
        let wave = if plant { trig::sin(PI*phase/duty) } else { 0.0 };
        let point = base+v(0,0,(mid*r.stride) as f32);
        return Foot { phase as f32,plant,(wave*wave) as f32,point,point+v(0,leg.sole,0) };
    }
    let u = clamp(((phase-duty)/(1-duty)) as f32,0,1);
    var stroke = stroke(fore,shape.hoof,u,0.5*r.stride*duty/h,r.stride*(1-duty)/h);
    if shape.fore.distal < h*0.19 && !shape.hoof {
        let arc = clamp(9*min(u,1-u),0,1);
        let inward = if fore { -stroke.z } else { stroke.z };
        let close = clamp(2*inward,0,1);
        stroke.z *= 1-arc*arc*(3-2*arc)*(0.106+0.099*close*close*(3-2*close));
    }
    let reach = if fore { -stroke.z } else { stroke.z };
    let across = clamp((reach-(if dog { -0.20 } else { 0.038 }))*3,0,1);
    let clear = across*across*(3-2*across);
    let angle = trig::sin(PI*u);
    let width: f32 = if dog { if fore { -0.007 } else { 0.069 } }
                     else if fore { -0.065 } else { 0.15 };
    let spread = min(1 as f32,12*min(u,1-u));
    var out = if shape.hoof { 0.0 } else { side*width*clear*spread*spread*(3-2*spread) };
    // Draw the last recovering paw in under the sternum as the hock
    // sweeps past it. The opposite paw has already swung forwards.
    if dog && fore && leading {
        let tuck = clamp(min((u-0.115)/0.086,(0.356-u)/0.093),0,1);
        out -= side*0.064*tuck*tuck*(3-2*tuck);
    }
    let turn = quad::pitch(stroke.x);
    let ground = base+v(h*out,0,(cycle*r.stride) as f32+h*stroke.z);
    let target = ground+v(0,h*stroke.y,0)+rotate(turn,v(0,leg.sole,0));
    var fold = if fore { angle*angle } else { 0.0 };
    if shape.hoof && fore {
        // Fold the carpus early after breakover, then return to the
        // ordinary extension arc. The ramp has zero slope at both ends.
        let w = clamp(min(u/0.26,(0.48-u)/0.19),0,1);
        // Express the existing ratio range [standing,1] as a fraction
        // of the deeper wrist range [standing,2].
        let extension = fold*(1-leg.ratio)/(2-leg.ratio);
        fold = lerp(extension,1 as f32,w*sqrt(w)*(2.5-1.5*w));
    } else if shape.hoof {
        // The leading hock folds earlier as its hoof sweeps through.
        let delay: f32 = if leading { 0.16 } else { 0.50 };
        let w = clamp(min((u-delay)/0.31,(1-u)/0.12),0,1);
        fold = 0.85*w*w*(3-2*w);
    }
    Foot { phase as f32,false,0,ground,target,turn,0,false,fold }
}
fn sprint_body(s: rig::Skeleton&, ids: quad::Ids, shape: quad::Shape, r: Run, report: Report) {
    let h = shape.fore.height;
    let hoof = shape.hoof;
    let cat = shape.fore.distal < h*0.19 && !hoof;
    let theta = TAU*(report.cycle-floor(report.cycle));
    let fore = report.feet[0].load-report.feet[1].load;
    let hind = report.feet[2].load-report.feet[3].load;
    let tuck = trig::cos(theta+0.58);
    let wave = trig::sin(theta+0.83);
    // The spine rounds as the hind feet pass the forefeet. Opposing
    // rotations on its two links preserve both measured bone lengths.
    // The cat still has a shallow arch at full reach.
    let bow = r.flex*(if cat { 0.63+0.37*tuck } else { 0.39+0.61*tuck });
    let pitch = if hoof { -0.052*wave } else { -0.132*wave };
    let rise = if hoof { -0.051+0.047*trig::cos(theta+0.81) }
               else { -0.099+0.037*trig::cos(2*theta+0.94) };
    let y = shape.hind.height+h*rise+shape.length*0.5*trig::sin(pitch);
    let z = report.travel-shape.length*0.5*trig::cos(bow);
    let pelvis = attitude(-0.027*hind,pitch-bow,0.029*hind);
    let spine = attitude(0.018*fore,pitch+bow,0.015*fore);
    let chest = attitude(0.029*fore,pitch+0.48*bow,0.038*fore);
    s.joints[ids.pelvis].delta = rig::Pose {
        shape.origin+v(h*(0.011*hind+0.008*fore),y,z)-s.joints[ids.pelvis].bind.translation,pelvis
    };
    s.joints[ids.spine].delta.rotation = mul(conjugate(pelvis),spine);
    s.joints[ids.chest].delta.rotation = mul(conjugate(spine),chest);
    for i in 2 {
        let f = report.feet[i];
        let reach = -trig::sin(TAU*(f.phase-r.duty[i]*0.5));
        let root = ids.legs[i].root;
        let slide = if hoof { 0.091 } else { 0.151 };
        let blade = v(0,h*(-0.017-0.037*f.load),h*slide*reach);
        s.joints[root].delta.translation = rotate(conjugate(s.joints[root].bind.rotation),blade);
    }
    // The horse lowers its head into fore support. The tail follows
    // the hips with an increasing phase lag down its length.
    let look = if hoof { 0.50 } else if cat { 0.33 } else { 0.354 };
    let drop: f32 = if hoof { 0.093 } else { 0.081 };
    let nod = trig::sin(theta-0.72);
    let pitch_head = if hoof { 0.036+0.105*nod } else { 0.051*nod };
    let neck = attitude(0.008*fore,look+drop*trig::sin(theta-0.24),0.012*fore);
    let head = attitude(0.012*hind,pitch_head,0.008*hind);
    s.joints[ids.neck].delta.rotation = mul(conjugate(chest),neck);
    s.joints[ids.head].delta.rotation = mul(conjugate(neck),head);
    // A running cat carries the tail behind and below its hips.
    // Unroll the upright bind curl, dropping the tip as the forepaws
    // catch the body and lifting it on the next hind push.
    let trail: f32[4] = if hoof { [0.2,0.56,0.42,0.18] } else if cat { [-0.52,-1.04,-1.044,-0.69] }
                         else { [0.14,0.126,0.089,0.056] };
    let bend: f32[4] = [0.026,0.098,0.161,0.174];
    for joint,i in ids.tail {
        let lag = theta-0.63*i;
        let wave = if cat { bend[i]*trig::cos(theta-0.16-0.29*i) } else { 0.087*trig::sin(lag-0.75) };
        let turn = attitude(-0.041*trig::sin(lag),trail[i]+wave,0);
        s.joints[joint].delta.rotation = if i == 0 { mul(conjugate(pelvis),turn) } else { turn };
    }
    rig::evaluate(s);
}

// Seek a gallop in seconds. Return the same per-foot anchors and limits
// as pose() for inspection or a following call to absorb().
fn run(s: rig::Skeleton&, ids: quad::Ids, shape: quad::Shape, time: f32, r: Run) -> Report {
    if !(time >= 0 && is_finite(time) && mesh_positive(r.period) && mesh_positive(r.stride) &&
         is_finite(r.stride/r.period) && r.flex >= 0 && r.flex < PI*0.5) {
        return Report { "invalid gallop time or profile" };
    }
    for i in 4 {
        if !(r.duty[i] > 0 && r.duty[i] < 1 && r.phases[i] >= 0 && r.phases[i] < 1) {
            return Report { "invalid gallop contact" };
        }
    }
    let cycle = (time as f64)/r.period;
    let travel = (cycle*r.stride) as f32;
    if cycle > 65536 || !is_finite(travel) { return Report { "gallop seek out of range" }; }
    if ids != (quad::Ids {}) || !quad::valid_shape(shape) || !quad::matches(s,shape) {
        return Report { "gallop shape must match the quadruped bind" };
    }
    for i in 9 {
        if s.joints[i].bind.rotation != floatq_identity { return Report { "expected unrotated trunk bind" }; }
    }
    var work = rig::Skeleton {};
    if !body::guard_pose(work,s) { return Report { "invalid quadruped pose" }; }
    for i in 25 { work.joints[i].delta = rig::Pose {}; }
    var report = Report { cycle:cycle as f32,travel:travel,speed:r.stride/r.period };
    for i in 4 {
        let foot = step_run(shape,r,cycle,i);
        if !mesh_finite(foot.target) { return Report { "gallop target out of range" }; }
        report.feet[i] = foot;
    }
    sprint_body(work,ids,shape,r,report);
    for &foot,i in report.feet {
        let leg = swing_leg(shape,i,foot);
        let pin = quad::plant_coupled(work,ids,shape,i,foot.target,foot.rotation,leg.ratio);
        if pin.message != "" { return Report { pin.message }; }
        foot.residual = pin.residual;
        foot.limited = pin.limited;
        report.residual = max(report.residual,pin.residual);
        report.limited = report.limited || pin.limited;
    }
    for j,i in work.joints { s.joints[i] = j; }
    report
}
