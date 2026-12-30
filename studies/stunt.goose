namespace stunt;
import shot from "../src";

const RELEASE: f32 = 0.5;
const STEP: f32 = 1.0/120.0;
const RETURN: f32 = 1.85;
const END: f32 = 2.85;

root struct Setup {
    bodies: rigid::Body[>..] = [],
    joints: rigid::Joint[>..] = [],
    bindings: rigid::Binding[>..] = [],
    config: rigid::Config = rigid::Config {},
}

fn hardware() -> const u8[:][11] {
    ["Post","Door","Hook","LinkA","LinkB","LinkC","LinkD","LinkE","LinkF","LinkG","Weight"]
}

fn labels() -> const u8[:][10] {
    ["Chest","Helmet","LeftArm","LeftForearm","RightArm","RightForearm","LeftLeg","LeftShin","RightLeg","RightShin"]
}

fn join(s: Setup&, kind: rigid::Kind, a: i64, b: i64, pivot: float3, damping: f32 = 0,
        axis: float3 = float3 { 0,0,1 }, lower: f32 = -rigid::HALF_TURN, upper: f32 = rigid::HALF_TURN) {
    let j,ok = rigid::connect(s.bodies[..],kind,a,b,pivot,axis,lower,upper,damping);
    assert(ok);
    s.joints.push(j);
}

fn props(s: Setup&) {
    s.bodies.clear();
    s.joints.clear();
    s.bindings.clear();
    let post = v(-1.58,0.93,0);
    s.bodies.push(rigid::Body { shape:rigid::Shape.Box { v(0.044,0.93,0.044) },position:post,mass:0 });
    s.bodies.push(rigid::Body { shape:rigid::Shape.Box { v(0.42,0.82,0.037) },position:post+v(0.46,0,0),mass:1.6 });
    join(s,rigid::Kind.Hinge,0,1,post,0.65,v(0,1,0),-0.1,1.21);
    let pivot = v(0.62,1.78,0);
    s.bodies.push(rigid::Body { shape:rigid::Shape.Sphere { 0.067 },position:pivot,mass:0 });
    for i in 7 {
        let start = pivot+v(i*0.18,0,0);
        s.bodies.push(rigid::Body { shape:rigid::Shape.Box { v(0.082,0.035,0.038) },
            position:start+v(0.09,0,0),velocity:v(0,0,0.035*i),mass:0.18 });
        join(s,rigid::Kind.Ball,i+2,i+3,start,0.9);
    }
    s.bodies.push(rigid::Body { shape:rigid::Shape.Sphere { 0.096 },position:pivot+v(1.34,0,0),mass:0.29 });
    join(s,rigid::Kind.Fixed,9,10,pivot+v(1.26,0,0));
    s.config = rigid::Config { iterations:32,position_iterations:26,angular_damping:0.17,
        impacts:[rigid::Impact { 0.15,1,v(0.23,0.15,-3.3),v(0.36,0.24,0) },
                 rigid::Impact { 1.36,1,v(3.21,0.22,1.26),v(0.36,0.08,0) }] };
}

fn skeleton(r: rig::Skeleton&) {
    r.joints.clear();
    let pelvis = rig::joint(r,-1,v(0,0.91,0));
    rig::joint(r,pelvis,v(0,0.465,0));
    for n in 2 {
        let shoulder = rig::joint(r,pelvis,v(if n == 0 { -0.237 } else { 0.237 },0.352,0));
        rig::joint(r,shoulder,v(0,-0.295,0));
    }
    for n in 2 {
        let hip = rig::joint(r,pelvis,v(if n == 0 { -0.101 } else { 0.101 },0,0));
        rig::joint(r,hip,v(0,-0.386,0));
    }
}

fn animate(r: rig::Skeleton&, t: f32) {
    if r.joints.len == 0 { skeleton(r); }
    for &j in r.joints { j.delta = rig::Pose {}; }
    let time = t-RELEASE;
    let stride = trig::sin(5.2*time);
    let x = v(1,0,0);
    let z = v(0,0,1);
    let travel = if time < 0 { time } else { time/(1+0.28*time) };
    r.joints[0].delta = rig::Pose { v(0.92*travel,0.034*stride,0),spin(z,-0.11+0.09*stride) };
    r.joints[1].delta.rotation = floatq_identity;
    for n in 2 {
        let sign: f32 = if n == 0 { -1 } else { 1 };
        let phase = sign*stride;
        r.joints[2+2*n].delta.rotation = mul(spin(z,0.22*sign),spin(x,0.68*phase));
        r.joints[3+2*n].delta.rotation = spin(x,-0.63+0.21*phase);
        r.joints[6+2*n].delta.rotation = spin(x,-0.48*phase-0.19);
        r.joints[7+2*n].delta.rotation = spin(x,0.28+0.24*phase);
    }
    rig::evaluate(r);
}

fn robot(s: Setup&) {
    s.bodies.clear();
    s.joints.clear();
    s.bindings.clear();
    var before = rig::Skeleton {};
    var release = rig::Skeleton {};
    animate(before,RELEASE-STEP);
    animate(release,RELEASE);
    let box = rigid::Shape.Box { v(0.163,0.211,0.112) };
    for &j,i in release.joints {
        let half: f32 = if i < 6 { 0.134 } else { 0.178 };
        let width: f32 = if i < 6 { 0.057 } else { 0.068 };
        let shape: rigid::Shape = if i == 0 { box } else if i == 1 { rigid::Shape.Sphere { 0.145 } }
                    else { rigid::Shape.Box { v(width,half,width) } };
        let mass: f32 = if i == 0 { 2.1 } else if i == 1 { 0.62 } else if i < 6 { 0.34 } else { 0.54 };
        let offset: f32 = if i == 0 { 0.212 } else if i == 1 { 0.13 } else if i < 6 { -0.1475 } else { -0.193 };
        s.bodies.push(rigid::Body { shape:shape,mass:mass,friction:0.62 });
        s.bindings.push(rigid::Binding { i,i as i32,rig::Pose { v(0,offset,0) } });
    }
    assert(rigid::launch(s.bodies[..],s.bindings[..],before,release,STEP));
    for &j,i in release.joints {
        if i == 0 { continue; }
        if i == 1 { join(s,rigid::Kind.Fixed,0,i,j.world.translation); }
        else if i%2 == 0 { join(s,rigid::Kind.Ball,0,i,j.world.translation,2.1); }
        else {
            let axis = rotate(j.world.rotation,v(1,0,0));
            let arm = i < 6;
            let minimum: f32 = if arm { -1.75 } else { -0.28 };
            let maximum: f32 = if arm { 0.63 } else { 2.0 };
            join(s,rigid::Kind.Hinge,j.parent,i,j.world.translation,1.25,axis,minimum,maximum);
        }
    }
    s.config = rigid::Config { iterations:32,position_iterations:20,angular_damping:0.42,
        impacts:[rigid::Impact { 0.165,0,v(3.54,0.42,0.28),v(0.11,0.21,0.08) }] };
}

fn sample(r: rig::Skeleton&, state: rigid::State&, s: const Setup&, t: f32) -> bool {
    // Hold the settled physics pose and a single authored recovery
    // target. A moving target crossing a half turn could flip the
    // shorter interpolation arc. Ease the clock back in at the end.
    let resumed = max(0,t-END);
    let sample_time = if t < RETURN { t } else { END+resumed*resumed/(resumed+0.12) };
    animate(r,sample_time);
    if t < RELEASE || t >= END { return true; }
    let weight = 1-ease(ramp(t,RETURN,END),Ease.Smooth);
    rigid::solve(state,s.bodies[..],s.config,min(t,RETURN)-RELEASE,s.joints[..]) &&
    rigid::puppet(r,state,s.bindings[..],weight)
}
