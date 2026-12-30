import shot from "../src";
import stunt from "../studies";
import binary;

fn limits() {
    var state = rigid::State {};
    let sphere = rigid::Shape.Sphere { 0.1 };
    let a = rigid::Body { shape:sphere,mass:0 };
    let b = rigid::Body { shape:sphere,angular_velocity:v(0,0,3) };
    let cfg = rigid::Config { gravity:float3_0,planes:[] };
    var j = rigid::Joint { kind:rigid::Kind.Hinge,a:0,b:1,damping:1.75 };
    assert(rigid::solve(state,[a,b],cfg,1,[j]));
    assert(abs(rigid::pose(state,1).angular_velocity.z-3*trig::exp2(-1.75*1.44269504)) < 0.00005);
    assert(state.contacts.len == 0);
    j.collide = true;
    assert(rigid::solve(state,[a,b],cfg,1,[j]) && state.contacts.len == 1);
    j.collide = false;
    j.lower = -0.5;
    j.upper = 0.64;
    assert(rigid::solve(state,[a,b],cfg,1,[j]) && abs(rigid::measure(state,0).angle-0.64) < 0.00001);
    j.upper = 0.12;
    assert(rigid::solve(state,[a,b],cfg,1,[j]) && abs(rigid::measure(state,0).angle-0.12) < 0.00001);
    j.lower = j.upper;
    assert(rigid::solve(state,[a,b],cfg,1,[j]) && rigid::measure(state,0).limit < 0.00001);
    j.lower = 0.4;
    assert(!rigid::solve(state,[a,b],cfg,1,[j]));
    j.lower = -0.2;
    j.local_a.frame = floatq { 1,1,1,1 };
    assert(!rigid::solve(state,[a,b],cfg,1,[j]));
    j.local_a = rigid::Anchor {};
    j.damping = -1;
    assert(!rigid::solve(state,[a,b],cfg,1,[j]));
    j.damping = 0;
    j.local_b.offset.x = binary::f32_of_bits(0x7fc00000);
    assert(!rigid::solve(state,[a,b],cfg,1,[j]));
    j.local_b = rigid::Anchor {};
    assert(!rigid::solve(state,[a,a],cfg,1,[j]));
    j.a = 1;
    assert(!rigid::solve(state,[a,b],cfg,1,[j]));
    j.a = -1;
    assert(!rigid::solve(state,[a,b],cfg,1,[j]));
    let invalid,ok = rigid::connect([a,b],rigid::Kind.Hinge,0,1,float3_0,float3_0);
    assert(!ok);
    // Initial body rotations need not agree. The joint captures a common
    // world frame and the solver preserves total linear momentum.
    var first = b;
    first.rotation = spin(v(0,1,0),1.2);
    first.position = v(-0.2,0.2,0);
    first.velocity = v(0.5,0.43,-0.1);
    // Keep an almost axial hinge aligned even though the body frames differ.
    let axis = normalize(v(1,0.0002,-0.00004));
    let tilt,aligned = rigid::connect([first,b],rigid::Kind.Hinge,0,1,float3_0,axis);
    assert(aligned);
    assert(distance(rotate(mul(first.rotation,tilt.local_a.frame),v(0,0,1)),axis) < 1e-6);
    assert(distance(rotate(mul(b.rotation,tilt.local_b.frame),v(0,0,1)),axis) < 1e-6);
    let link,valid = rigid::connect([first,b],rigid::Kind.Fixed,0,1,v(-0.1,0.1,0));
    assert(valid && rigid::solve(state,[first,b],cfg,0.8,[link]));
    let drift = rigid::measure(state,0);
    assert(drift.axis < 0.0001 && drift.gap < 0.0001);
    assert(distance(rigid::pose(state,0).velocity+rigid::pose(state,1).velocity,first.velocity) < 0.00001);
    assert(rigid::save_joints("build/tests/hardware.json",[a,b],["same","same"],[link]).len != 0);
}

fn strike_clock() {
    var s = rigid::State {};
    let shape = rigid::Shape.Sphere { 0.1 };
    let bodies = [rigid::Body { shape:shape,mass:0 },rigid::Body { shape:shape }];
    let joints = [rigid::Joint { kind:rigid::Kind.Hinge,a:0,b:1 }];
    var cfg = rigid::Config { gravity:float3_0,planes:[],hz:100,
        impacts:[rigid::Impact { 0.15,1,v(0,0.04,0),v(0.1,0,0) }] };
    // At 100 Hz, 0.15f * 100 rounds just above tick 15 in f32.
    assert(rigid::solve(s,bodies,cfg,0.15,joints) && s.tick == 15 && s.blend == 1);
    assert(rigid::solve(s,bodies,cfg,0.155,joints) && abs(rigid::pose(s,1).angular_velocity.z-0.5) < 1e-5);
    assert(rigid::solve(s,bodies,cfg,0.16,joints) && abs(rigid::pose(s,1).angular_velocity.z-1) < 1e-5);
    cfg.impacts[0].time = binary::f32_of_bits(binary::bits_of_f32(0.15)+1);
    assert(rigid::solve(s,bodies,cfg,0.16,joints) && rigid::pose(s,1).angular_velocity == float3_0);
    assert(rigid::solve(s,bodies,cfg,0.17,joints) && abs(rigid::pose(s,1).angular_velocity.z-1) < 1e-5);
}

fn props() {
    var setup = stunt::Setup {};
    stunt::props(setup);
    let bodies = setup.bodies[..];
    let joints = setup.joints[..];
    let names = stunt::hardware();
    assert(rigid::save_joints("build/tests/hardware.json",bodies,names,joints).len == 0);
    var s = rigid::State {};
    var trajectory: rigid::Pose[>..] = [];
    var door = rigid::Error {};
    var chain = rigid::Error {};
    var minimum: f32 = 0;
    var lowest: f32 = 2;
    for pass in 2 {
        for tick in 420 {
            assert(rigid::solve(s,bodies,setup.config,tick/120.0,joints));
            for i in bodies.len {
                let pose = rigid::pose(s,i);
                if pass == 0 { trajectory.push(pose); }
                else { assert(pose == trajectory[tick*bodies.len+i]); }
            }
            lowest = min(lowest,rigid::pose(s,10).position.y);
            let hinge = rigid::measure(s,0);
            door.gap = max(door.gap,hinge.gap);
            door.axis = max(door.axis,hinge.axis);
            door.angle = max(door.angle,hinge.angle);
            door.limit = max(door.limit,hinge.limit);
            minimum = min(minimum,hinge.angle);
            for j in 1..joints.len {
                let e = rigid::measure(s,j);
                chain.gap = max(chain.gap,e.gap);
                chain.axis = max(chain.axis,e.axis);
            }
        }
    }
    print("door drift ",door.gap," axis ",door.axis," angles ",minimum," to ",door.angle," limit ",door.limit);
    print("chain drift ",chain.gap," fixed rotation ",chain.axis," lowest weight ",lowest);
    assert(door.gap < 0.0001 && door.axis < 0.0001 && door.limit < 0.0001);
    assert(door.angle >= 1.209 && minimum < -0.099);
    assert(chain.gap < 0.0005 && chain.axis < 0.001 && lowest > 0.43 && lowest < 0.49);
    var fresh = rigid::State {};
    assert(rigid::solve(fresh,bodies,setup.config,1.25,joints));
    for i in bodies.len { assert(rigid::pose(fresh,i) == trajectory[150*bodies.len+i]); }
}

fn transitions() {
    var setup = stunt::Setup {};
    stunt::robot(setup);
    var before = rig::Skeleton {};
    var release = rig::Skeleton {};
    stunt::animate(before,stunt::RELEASE-stunt::STEP);
    stunt::animate(release,stunt::RELEASE);
    let bodies = setup.bodies[..];
    let bindings = setup.bindings[..];
    let names = stunt::labels();
    let path = "build/tests/actor.json";
    assert(rigid::save_joints(path,bodies,names,setup.joints[..],bindings,release.joints.len).len == 0);
    assert(rigid::save_joints(path,bodies,names,setup.joints[..],bindings,3).len != 0);
    for pair in bindings {
        let p = bodies[pair.body];
        let now = rig::combine(release.joints[pair.joint].world,pair.local);
        let last = rig::combine(before.joints[pair.joint].world,pair.local);
        assert(p.position == now.translation && p.rotation == now.rotation);
        assert(distance(last.translation+p.velocity*stunt::STEP,p.position) < 0.000001);
        let restored = rigid::orientation(last.rotation,p.angular_velocity*stunt::STEP);
        assert(abs(dot(restored,p.rotation)) > 0.999999);
    }
    assert(length(bodies[2].angular_velocity) > 2);
    let bad = [bindings[0],bindings[0]];
    assert(!rigid::launch(bodies,bad,before,release,stunt::STEP));
    assert(!rigid::launch(bodies,bindings,before,release,0));
    var state = rigid::State {};
    var s = rig::Skeleton {};
    var old: rig::Joint[>..] = [];
    var recovery: rig::Joint[>..] = [];
    var travel: f32 = 0;
    var angle: f32 = 0;
    var gap: f32 = 0;
    var stop: f32 = 0;
    for tick in 420 {
        let t: f32 = tick/120.0;
        assert(stunt::sample(s,state,setup,t));
        if tick == 60 {
            for &j,i in s.joints {
                let target = release.joints[i].world;
                assert(distance(j.world.translation,target.translation) < 0.000001);
                assert(abs(dot(j.world.rotation,target.rotation)) > 0.999999);
            }
            assert(!rigid::puppet(s,state,bad) && !rigid::puppet(s,state,bindings,-1));
        }
        if t >= stunt::RELEASE && t <= stunt::RETURN {
            for pair in bindings {
                let p = rigid::pose(state,pair.body);
                let world = rig::combine(s.joints[pair.joint].world,pair.local);
                assert(distance(world.translation,p.position) < 0.000001);
                assert(abs(dot(world.rotation,p.rotation)) > 0.999999);
            }
            for i in setup.joints.len {
                let e = rigid::measure(state,i);
                gap = max(gap,e.gap);
                stop = max(stop,e.limit);
            }
        }
        if tick > 0 {
            for &j,i in s.joints {
                let p = old[i].world;
                travel = max(travel,distance(p.translation,j.world.translation));
                angle = max(angle,length(rigid::rotation_vector(mul(j.world.rotation,conjugate(p.rotation)))));
            }
        }
        if tick == 204 { assert(s.joints[0].world.translation.y < 0.35); }
        if tick == 283 { recovery.append(s.joints[..]); }
        if tick == 342 {
            stunt::animate(release,stunt::END);
            assert(s.joints == release.joints);
        }
        old.clear();
        old.append(s.joints[..]);
    }
    print("dummy drift ",gap," stop ",stop," travel ",travel," turn ",angle);
    assert(gap < 0.002 && stop < 0.012 && travel < 0.047 && angle < 0.16);
    assert(stunt::sample(s,state,setup,0.58) && stunt::sample(s,state,setup,283.0/120.0));
    assert(s.joints == recovery);
    // An unbound socket follows the final parent and keeps its local pose.
    let socket = rig::joint(s,1,v(0,0.13,0.14));
    let delta = s.joints[socket].delta;
    assert(rigid::puppet(s,state,bindings) && s.joints[socket].delta == delta);
    assert(distance(s.joints[1].world.translation,s.joints[socket].world.translation) > 0.18);
}

fn main() {
    limits();
    strike_clock();
    props();
    transitions();
}
