// An elbow curl with a held mass and an angular impulse at the hinge.
namespace lifting;
import shot from "../src";

const TILT: f32 = -0.46;
const LEVER: f32 = 0.306;

struct Controls {
    strength: f32 = 3.2, // N m
    load: f32 = 0.75, // kg
    impact: f32 = -0.48, // N m s
    hit_time: f32 = 2,
}

struct Take { ids: arm::Rig, motor: body::Sample, weight: Transform }

fn motion(time: f32, c: Controls = Controls {}) -> body::Sample {
    // At zero flexion this arm points along +X, tilted down at the
    // shoulder. Gravity needs the angle measured from the downward axis.
    let m = body::Motor { inertia:0.018,load:c.load,lever:LEVER,offset:1.57079633+TILT,
                          strength:c.strength,stiffness:16,damping:1.08,min_angle:0.12,max_angle:1.57 };
    let lift = [Key<f32> { 0,0.12 },Key<f32> { 0.15,0.12 },Key<f32> { 1,1.48 },
                Key<f32> { 3.1,1.48 },Key<f32> { 3.55,0.12 }];
    body::sample(m,time,lift,[body::Impact { c.hit_time,c.impact }])
}

fn contract(out: muscle::Sample&, s: const rig::Skeleton&, model: const bone::Model&,
            ids: arm::Rig, back: bool, m: body::Sample) {
    var path = muscle::Binding {};
    assert(muscle::upper(path,s,model,ids,back).status == muscle::Status.Ok);
    let active = if (m.torque < 0) == back { m.activation } else { 0.0 };
    assert(muscle::sample(out,path,s,model,active).status == muscle::Status.Ok);
}

// Only the requested angle is keyed. Both muscles respond to measured
// effort on the solved skeleton, including braking against a positive hit.
fn pose(s: rig::Skeleton&, model: bone::Model&, biceps: muscle::Sample&, triceps: muscle::Sample&,
        time: f32, c: Controls = Controls {}) -> Take {
    let m = motion(time,c);
    if m.message != "" { fail(m.message); }
    let ids, err = arm::build(s,model,arm::Shape { origin:v(0,0.47,0) });
    if err != "" { fail(err); }
    s.joints[ids.shoulder].delta.rotation = spin(v(0,0,1),TILT);
    assert(arm::pose(s,ids,m.angle,0));
    contract(biceps,s,model,ids,false,m);
    contract(triceps,s,model,ids,true,m);
    let weight = rig::place(s,ids.palm,at(v(LEVER-ids.shape.forearm,0,0)));
    Take { ids,m,weight }
}
