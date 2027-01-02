// Asymmetric running on level ground. The clock starts on the first
// hind strike. Every event refers to that same clock, including on seeks.
namespace gait;
import .gait;

struct Run {
    stride: f32, period: f32, // metres and seconds per full cycle
    phases: f32[4], // touchdown times in cycles, ForeL ForeR HindL HindR
    duty: f32[4], // contact times in cycles, same order
    flex: f32, // extra lumbar pitch at gathering, radians per segment
    toe: float2 = float2_0, // fore and hind distances to flat toe edges, metres
    crouch: f32 = 0, // metres the trunk sinks, for legs that stand almost straight
}

// Supply bind positions from one rigid hoof. Scan only its flat contact
// patch. The rounded hoof wall can project further than the toe itself.
// Zero keeps the flat-foot profile when no forward edge can be measured.
fn toe_edge(shape: quad::Shape, i: i64, positions: const float3[:]) -> f32 {
    if !shape.hoof || i < 0 || i >= 4 || !quad::valid_shape(shape) { return 0; }
    let pivot = quad::neutral(shape,i);
    var edge: f32 = 0;
    for p in positions {
        if mesh_finite(p) && abs(p.y-shape.origin.y) <= 1e-6*shape.fore.height {
            edge = max(edge,p.z-pivot.z);
        }
    }
    edge
}

// The leading forefoot lands last. Fast dogs and cats use opposite
// leads at the two girdles. A galloping horse uses the same side.
fn gallop(shape: quad::Shape, lead_left: bool = false) -> Run {
    let h = shape.fore.height;
    let cat = quad::feline(shape);
    var run = if shape.hoof {
        Run { h*4.10,0.45*sqrt(h/1.40),[0.29,0.49,0,0.175],[0.259,0.26,0.27,0.259],0.044 }
    } else if cat {
        // Milla, side camera. A 68-image cycle starts on the first
        // hind catch at 114. The second hind pushes almost to full reach.
        Run { h*3.977,0.30*sqrt(h/0.25),[0.5,45.0/68,11.0/68,0],
              [20.0/68,19.0/68,16.0/68,22.0/68],0.25 }
    } else {
        Run { h*4.95,0.30*sqrt(h/0.55),[0.481,0.620,0.165,0],[0.215,0.228,0.241,0.266],0.153 }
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
fn stroke(fore: bool, hoof: bool, u: f32, half: f32, speed: f32, cat: bool = false, leading: bool = false) -> float3 {
    let start = v(0,0,-half);
    let end = v(0,0,half);
    let p: float3[9] = if cat && fore && !leading {
        [start,v(1.525,0.361,-0.8),v(2.19,0.444,-0.533),v(1.091,0.252,-0.198),
         v(0.396,0.346,0.22),v(0.272,0.461,0.585),v(0.213,0.471,0.819),v(0.266,0.344,0.794),end]
    } else if cat && fore {
        [start,v(1.197,0.27,-0.699),v(2.162,0.449,-0.404),v(1.301,0.336,-0.133),
         v(0.5,0.264,0.222),v(0.328,0.336,0.488),v(0.24,0.348,0.603),v(0.265,0.245,0.611),end]
    } else if cat && leading {
        [start,v(1.826,0.329,-0.784),v(2.137,0.452,-0.799),v(2.162,0.571,-0.841),
         v(2.09,0.499,-0.441),v(1.315,0.427,0.187),v(0.706,0.262,0.197),v(0.043,0.102,0.48),end]
    } else if cat {
        [start,v(1.19,0.285,-0.874),v(2.088,0.462,-0.85),v(2.225,0.595,-0.897),
         v(2.221,0.655,-0.831),v(1.952,0.491,-0.381),v(0.532,0.292,0.234),v(-0.023,0.213,0.407),end]
    } else if fore && hoof {
        [start,v(0.71,0.238,-0.58),v(1.05,0.238,-0.44),v(1.07,0.244,-0.309),
         v(0.89,0.286,-0.081),v(0.63,0.288,0.212),v(0.33,0.226,0.516),v(-0.02,0.123,0.656),end]
    } else if fore && leading {
        // The second paw comes through low, toes down, under the first.
        [start,v(0.95,0.32,-0.992),v(1.65,0.29,-0.94),v(1.28,0.27,0.12),
         v(1.11,0.198,0.45),v(0.91,0.225,0.62),v(0.33,0.302,0.885),v(0.03,0.167,0.876),end]
    } else if fore {
        [start,v(0.95,0.32,-0.992),v(1.75,0.406,-1.12),v(1.81,0.345,-0.683),
         v(1.22,0.26,0.10),v(1.13,0.262,0.56),v(0.23,0.393,0.889),v(0.055,0.35,0.99),end]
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

// Eight values spaced evenly around one leg's cycle, from its touchdown.
fn around(values: f32[8], phase: f32) -> f32 {
    let x = 8*(phase-floor(phase));
    let i = min(floor(x) as i64,7);
    let t = x-i;
    let a = values[(i+7)%8];
    let b = values[i];
    let c = values[(i+1)%8];
    let d = values[(i+2)%8];
    lerp(b,c,t*t*(3-2*t))+0.5*t*(1-t)*((1-t)*(c-a)-t*(d-b))
}

// Bend of a cat's carpus or hock per radian of elbow or stifle flexion.
// The paw folds back past the forearm in recovery. The hock sinks as
// the hind leg takes the weight, then opens into the push.
fn cat_ankle(fore: bool, phase: f32) -> f32 {
    let bend: f32[8] = if fore { [0.094,-0.055,-0.266,0.822,0.954,0.254,-0.004,0.001] }
                       else { [0.94,1.239,1.492,1.271,0.845,0.413,0.374,0.62] };
    clamp(around(bend,phase),-0.42,2)
}

// The shoulder glides forwards to meet the ground and holds there while
// the body passes over the paw. Offsets are in shoulder heights.
fn cat_blade(phase: f32) -> f32 {
    around([0.188,0.074,-0.142,-0.166,-0.118,-0.006,0.099,0.164],phase)
}

fn hoof_ease(x: f32) -> f32 {
    let t = clamp(x,0,1);
    t*t*(3-2*t)
}

// From the greyhound recording, images 161 to 173. The first wrist
// opens quickly. The second paw hangs below it, then extends to land.
// Both arrive at the same slope without shifting the contact schedule.
fn dog_wrist(shape: quad::Shape, i: i64, foot: Foot, r: Run, goal: float3) -> f32 {
    let duty = r.duty[i];
    let u = (foot.phase-duty)/(1-duty);
    let loose = swing_leg(shape,i,foot).ratio;
    if u > 0.40 {
        let leading = r.phases[i] > r.phases[1-i];
        let open = if leading { hoof_ease((u-0.56)/0.25) } else { hoof_ease((u-0.62)/0.12) };
        let extension = if leading { 0.0 } else { 0.114*hoof_ease((u-0.7)/0.139)*hoof_ease((1-u)/0.095) };
        let slope = lerp(0.46 as f32,RUN_SLOPE[0]+extension,open);
        let reach = slope_coupling(shape.fore,true,goal,slope);
        return lerp(loose,reach,hoof_ease((u-0.40)/0.15));
    }
    // Stop chasing a fixed slope as the leg straightens. Release the
    // wrist smoothly through toe-off, before the next forward swing.
    let p = foot.phase/duty;
    let release = min(0.82*duty,0.50*duty+0.40*(1-duty));
    let free = hoof_ease((foot.phase-0.50*duty)/release);
    if free >= 1 { return loose; }
    let seat = slope_coupling(shape.fore,true,goal,sloped(RUN_SLOPE,p));
    let push = lerp(seat,fit_coupling(shape.fore,-0.85),hoof_ease((p-0.45)/0.38));
    lerp(push,loose,free)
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
    let side: f32 = if i%2 == 0 { 1 } else { -1 };
    let cat = quad::feline(shape);
    let dog = !shape.hoof && !cat;
    let bias: f32 = if cat { 0 } else if leading { 0.035 } else { -0.035 };
    // In a deep gather the paws pass each other. Keep each track at a
    // fixed lateral offset through support, including the first catch.
    let track = if cat { if fore { -0.032 } else { 0.127 } }
                else if !dog { 0.0 } else if fore { -0.058 } else { 0.139 };
    // Set the feet under the body to support the longer sighthound push.
    let support = if cat { if fore { if leading { -0.086 } else { -0.078 } } else if leading { 0.059 } else { 0.03 } }
                  else if !dog { 0.0 } else if fore { -0.12 } else { 0.04 };
    let coupling = if cat { fit_coupling(leg,cat_ankle(fore,phase as f32)) } else { AUTO_COUPLING };
    let base = quad::neutral(shape,i)+v(h*side*track,-leg.sole,h*(bias+support));
    let u = clamp(((phase-duty)/(1-duty)) as f32,0,1);
    let toe = if fore { r.toe.x } else { r.toe.y };
    var roll: f32 = 0;
    if toe > 0 {
        // Start late in support and keep the angular velocity continuous
        // through release. Limit the lead-in for very short duty cycles.
        let start = min(0.33*duty,(if fore { 0.115 } else { 0.095 })*(1-duty));
        let p = ((phase-duty+start)/(start+0.23*(1-duty))) as f32;
        roll = (if fore { 2.4 } else { 1.60 })*hoof_ease(p);
    }
    var cushion: f32 = 0;
    if shape.hoof {
        let p = (min(phase,duty as f64)/duty) as f32;
        if fore {
            // Let the carpus yield under load, then start folding while
            // the toe remains on its anchor. Ease the same curve through
            // release so the wrist keeps moving at breakover.
            let before = min(0.1*(1-duty),0.40*duty);
            let bend = ((phase-duty+before)/(before+0.05*(1-duty))) as f32;
            let load = 0.2*hoof_ease(p/0.32)+(if toe > 0 { 0.42 } else { 0.5 })*hoof_ease(bend);
            cushion = load*hoof_ease((0.22-u)/0.17);
        } else {
            // Bring the hock forward before landing. Extend it as the
            // hind hoof drives the body forward over the contact point.
            cushion = if phase <= duty { hoof_ease((0.91-p)/0.61) }
                      else { hoof_ease((u-0.85)/0.15) };
        }
    }
    // At lift the contact point is still anchored, with support switched off.
    // Reconstructing it from the rounded seek time can move it on long runs.
    if phase <= duty {
        let wave = if plant { trig::sin(PI*phase/duty) } else { 0.0 };
        let point = base+v(0,0,(mid*r.stride) as f32);
        var f = Foot { phase as f32,plant,(wave*wave) as f32,point,point+v(0,leg.sole,0) };
        if toe > 0 {
            f.toe = toe;
            f.ground.z += toe;
            if roll > 0 {
                f.rotation = quad::pitch(roll);
                f.target = f.ground+rotate(f.rotation,v(0,leg.sole,-toe));
            }
        }
        f.cushion = cushion;
        f.coupling = coupling;
        return f;
    }
    var stroke = stroke(fore,shape.hoof,u,0.5*r.stride*duty/h,r.stride*(1-duty)/h,cat,leading);
    if dog {
        // Lift the wrist or hock promptly after release. Ease away from
        // the stance track, then return to it before the next anchor.
        let unload = trig::sin(PI*clamp(4*u,0,1));
        stroke.y += 0.074*unload*unload;
        let arc = clamp(min((if fore { 2.6 } else { 8.0 })*u,7*(1-u)),0,1);
        stroke.z -= support*arc*arc*(3-2*arc);
    }
    if shape.hoof && fore {
        // Tuck the leading hoof higher and further back in the gather.
        let tuck = hoof_ease(min(u,0.40-u)/0.20);
        let offset = if leading { v(0,0.095,-0.10) } else { v(0,0.030,-0.06) };
        stroke += offset*tuck;
        // The shoe turns upward as the cannon folds back. Roll smoothly
        // from the flat sole, then blend back onto the long reach.
        let lift = hoof_ease(u/0.30);
        let hold = hoof_ease((0.64-u)/0.32);
        stroke.x = lerp(stroke.x,if toe > 0 { roll } else { 2*lift },hold);
        stroke.y += 0.075*lift*hold;
    } else if toe > 0 {
        stroke.x = lerp(stroke.x,roll,hoof_ease((0.60-u)/0.37));
    }
    let reach = if fore { -stroke.z } else { stroke.z };
    let across = clamp((reach-(if dog { -0.20 } else if cat && !fore { -0.35 } else { 0.038 }))*3,0,1);
    let clear = across*across*(3-2*across);
    let angle = trig::sin(PI*u);
    let open = if cat { clamp((0.823-u)/0.352,0,1) } else { 1.0 };
    let width: f32 = if dog { if fore { -0.007 } else { 0.069 } }
                     else if cat { if fore { -0.053 } else { 0.101 } }
                     else if fore { -0.065 } else { 0.15 };
    let spread = min(1 as f32,12*min(u,1-u));
    var out = if shape.hoof { 0.0 } else { side*width*clear*spread*spread*(3-2*spread) };
    // Each recovering forearm passes inside the hind thigh. Draw the
    // first paw in sooner so the shaft clears the stifle in the gather.
    if dog && fore {
        let tuck = if leading { min((u-0.115)/0.086,(0.356-u)/0.093) }
                   else { min((u-0.036)/0.11,(0.329-u)/0.11) };
        let distance = if leading { 0.064 } else { 0.055 };
        out -= side*distance*hoof_ease(tuck);
    }
    var turn = quad::pitch(stroke.x);
    var ground = base+v(h*out,0,(cycle*r.stride) as f32+h*stroke.z);
    // Shift the centre of rotation off the toe as the foot rises. The
    // blend starts flat so the departing toe has zero world velocity.
    let pivot = toe*hoof_ease((0.16-u)/0.16);
    let target = ground+v(0,h*stroke.y,pivot)+rotate(turn,v(0,leg.sole,-pivot));
    if dog && !fore {
        // Once the sole clears the trail, point the toes back along the
        // hock. Rotate about the foot joint so its path stays unchanged.
        let trail = hoof_ease(u/0.213)*hoof_ease((0.736-u)/0.28);
        turn = quad::pitch(stroke.x+1.16*trail);
    }
    var fold = if fore { angle*angle*open*open*(3-2*open) } else { 0.0 };
    if shape.hoof && fore {
        // Fold the carpus early after breakover, then return to the
        // ordinary extension arc. The ramp has zero slope at both ends.
        let w = hoof_ease(min(u/0.22,(0.48-u)/0.2));
        let extension = fold*(1-leg.ratio)/(2-leg.ratio);
        fold = lerp(extension,1 as f32,w);
    } else if shape.hoof {
        // The leading hock folds earlier as its hoof sweeps through.
        let delay: f32 = if leading { 0.16 } else { 0.50 };
        let w = clamp(min((u-delay)/0.31,(1-u)/0.12),0,1);
        fold = 0.85*w*w*(3-2*w);
    }
    // Report the same landmark throughout the cycle, including swing.
    if toe > 0 || (dog && !fore) { ground.z = target.z+rotate(turn,v(0,-leg.sole,toe)).z; }
    Foot { phase as f32,false,0,ground,target,turn,0,false,fold,cushion,toe,coupling }
}
fn sprint_body(s: rig::Skeleton&, ids: quad::Ids, shape: quad::Shape, r: Run, report: Report) {
    let h = shape.fore.height;
    let hoof = shape.hoof;
    let cat = quad::feline(shape);
    let theta = TAU*(report.cycle-floor(report.cycle));
    let fore = report.feet[0].load-report.feet[1].load;
    let hind = report.feet[2].load-report.feet[3].load;
    let tuck = trig::cos(theta+0.58);
    let wave = trig::sin(theta+0.83);
    // The spine rounds as the hind feet pass the forefeet. Opposing
    // rotations on its two links preserve both measured bone lengths.
    // Match the rounded gather, extension and the chest dipping on
    // the catch. These curves share the clock of the first hind paw.
    let bow = r.flex*(if cat { around([1.044,0.642,0.252,0.129,0.113,0.191,0.618,0.999],report.cycle) } else { 0.39+0.61*tuck });
    let pitch = if hoof { -0.052*wave }
                else if cat { around([-0.136,-0.177,-0.225,-0.101,0.108,0.237,0.252,0.056],report.cycle) }
                else { 0.034-0.172*trig::sin(theta+0.61) };
    let rise = if hoof { -0.051+0.047*trig::cos(theta+0.81) }
               else if cat { around([-0.063,-0.084,-0.075,-0.075,-0.031,0.032,0.008,-0.023],report.cycle) }
               else { -0.108+0.036*trig::cos(2*theta+0.98) };
    let y = shape.hind.height+h*rise+shape.length*0.5*trig::sin(pitch)-r.crouch;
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
        var blade = v(0,h*(-0.017-0.037*f.load),h*slide*reach);
        if cat {
            let glide = 0.026+0.083*trig::cos(TAU*(f.phase-0.845));
            blade = v(0,h*glide,h*cat_blade(f.phase));
        }
        if !hoof && !cat && !f.planted {
            let u = (f.phase-r.duty[i])/(1-r.duty[i]);
            if r.phases[i] < r.phases[1-i] {
                // Retract the trailing blade as the first paw sweeps back.
                let t = 4*u-1;
                let sweep = max(0 as f32,1-t*t);
                blade.z -= h*0.104*sweep*sweep*sweep;
            } else if r.phases[i] > r.phases[1-i] {
                // The second blade slides down and forward. Its elbow
                // drops before the paw opens, then recovers for contact.
                let lower = hoof_ease((u-0.51)/0.17)*hoof_ease((0.86-u)/0.14);
                blade += v(0,-0.071,0.076)*(h*lower);
            }
        }
        s.joints[root].delta.translation = rotate(conjugate(s.joints[root].bind.rotation),blade);
    }
    // Hold the gaze steadier than the trunk. The tail follows the hips
    // with an increasing phase lag down its length.
    let look = if cat { around([0.067,-0.052,-0.075,-0.015,0.135,0.298,0.327,0.225],report.cycle) }
               else if hoof { 0.50+0.093*trig::sin(theta-0.24) }
               else { 0.354+0.081*trig::sin(theta-0.24) };
    let neck = attitude(0.008*fore,look,0.012*fore);
    let gaze = if cat { around([0.049,-0.029,-0.019,0.025,0.104,0.214,0.198,0.137],report.cycle) }
               else if hoof { 0.036+0.105*trig::sin(theta-0.72) }
               else { 0.051*trig::sin(theta-0.72) };
    let head = attitude(0.012*hind,gaze,0.008*hind);
    s.joints[ids.neck].delta.rotation = mul(conjugate(chest),neck);
    s.joints[ids.head].delta.rotation = mul(conjugate(neck),head);
    // Milla straightens her tail on take-off. Uncurl its last links
    // relative to the preceding joint so the tip still turns back.
    let trail: f32[4] = if hoof { [0.2,0.56,0.42,0.18] } else if cat { [0.129,-0.177,-0.667,-0.849] }
                         else { [0.17,0.53,0,-0.8] };
    // The sighthound sweeps the tip up behind the gathered paws
    // and lets it drop on the hind push. The root leads the turn.
    let bend: f32[4] = if cat { [-0.186,-0.072,-0.058,-0.087] } else { [-0.156,0.48,0.35,0.4] };
    for joint,i in ids.tail {
        let lag = theta-0.63*i;
        let wave = if hoof { 0.087*trig::sin(lag-0.75) }
                   else if cat { bend[i]*trig::cos(theta+0.27-0.22*i) }
                   else { bend[i]*trig::cos(theta+(if i == 0 { -0.24 } else { 0.82-0.31*i })) };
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
    if !(r.toe.x >= 0 && r.toe.y >= 0 && is_finite(r.toe.x) && is_finite(r.toe.y)) ||
       (!shape.hoof && r.toe != float2_0) {
        return Report { "invalid gallop toe pivot" };
    }
    if !(r.crouch >= 0 && r.crouch < 0.5*shape.fore.height) { return Report { "invalid gallop crouch" }; }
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
        // The hock already swings through like the real one at this speed.
        if digitigrade(shape) && i < 2 {
            let root = work.joints[ids.legs[i].root].world.translation;
            foot.coupling = dog_wrist(shape,i,foot,r,foot.target-root);
        }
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
