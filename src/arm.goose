// An original arm study in metres. Positive elbow flexion brings the hand
// toward +Y on either side. The palm turns about the line between the
// radial head at the elbow and the ulnar head at the wrist.
namespace arm;
import .bone;

struct Shape {
    origin: float3 = float3_0,
    upper: f32 = 0.31,
    forearm: f32 = 0.26,
    width: f32 = 1.0,
    left: bool = false,
}
struct Rig {
    shoulder: i32 = 0,
    humerus: i32 = 1,
    elbow: i32 = 2,
    radial: i32 = 3,
    palm: i32 = 4,
    side: f32 = 1,
    turn_axis: float3 = float3_0,
    shape: Shape = Shape {},
}

fn build(out: rig::Skeleton&, destination: bone::Model&, shape: Shape = Shape {}) -> Rig, const u8[:] {
    let u = shape.upper;
    let l = shape.forearm;
    let w = shape.width;
    if !mesh_positive(u*u) || !mesh_positive(l*l) || !mesh_positive(w*w) ||
       !mesh_finite(shape.origin) || !mesh_positive(u*w) || !mesh_positive(l*w) {
        return Rig {},"invalid arm origin or proportions";
    }
    let side: f32 = if shape.left { -1 } else { 1 };
    let p = v(side*u,0,0);
    let distal = v(side*l,0,0);
    let spread = v(0,0,0.052*l*w);
    let y = v(0,1,0);
    let pivot = distal-spread-spread;
    if !mesh_positive(length_sq(pivot)) { return Rig {},"invalid forearm turn axis"; }
    // Validate all four bone profiles and attachment coordinates before
    // replacing a live arm, including small offsets lost to rounding.
    var s = rig::Skeleton {};
    var model = bone::Model {};
    let shoulder = rig::joint(s,-1,shape.origin);
    let upper = rig::joint(s,shoulder,float3_0);
    let elbow = rig::joint(s,upper,p);
    let radial = rig::joint(s,elbow,spread);
    let palm = rig::joint(s,radial,distal-spread);
    let body = Rig { shoulder,upper,elbow,radial,palm,side,normalize(pivot),shape };
    let base = bone::add(model,s,bone::Bone { "shoulder",shoulder,v(-side*0.22*u,0.13*u,-0.13*u),
                                             float3_0,y,0.04*u*w,1.15,1.62,0.74 });
    let h = bone::add(model,s,bone::Bone { "humerus",upper,float3_0,p,y,0.036*u*w,1.78,1.62 });
    let a = bone::add(model,s,bone::Bone { "ulna",elbow,-spread,distal-spread,y,0.024*l*w,1.95,1.28 });
    let b = bone::add(model,s,bone::Bone { "radius",radial,float3_0,distal,y,0.022*l*w,1.38,1.88 });
    if base < 0 || h < 0 || a < 0 || b < 0 { return Rig {},"invalid arm bone proportions"; }
    let marks = [
        bone::Landmark { "shoulder",base,float3_0 },
        bone::Landmark { "elbow",h,p },
        bone::Landmark { "radial.head",b,float3_0 },
        bone::Landmark { "wrist.radius",b,distal },
        bone::Landmark { "wrist.ulna",a,distal-spread },
        bone::Landmark { "biceps.origin",base,v(side*0.025*u,0.086*u*w,0.025*u*w) },
        bone::Landmark { "biceps.guide",h,v(side*0.74*u,0.101*u*w,0.026*u*w) },
        bone::Landmark { "biceps.insertion",b,v(side*0.155*l,0.045*l*w,0) },
        bone::Landmark { "triceps.origin",h,v(side*0.065*u,-0.078*u*w,-0.02*u*w) },
        bone::Landmark { "triceps.guide",h,v(side*0.82*u,-0.087*u*w,-0.03*u*w) },
        bone::Landmark { "triceps.insertion",a,v(-side*0.042*l,-0.096*l*w,-spread.z) },
    ];
    for mark in marks {
        if bone::attach(model,mark) < 0 { return Rig {},"invalid arm landmark"; }
    }
    out.joints.clear();
    out.joints.append(s.joints);
    destination.bones.clear();
    destination.bones.append(model.bones);
    destination.landmarks.clear();
    destination.landmarks.append(model.landmarks);
    return body,"";
}

fn pose(s: rig::Skeleton&, arm: Rig, flexion: f32, turn: f32) -> bool {
    if !is_finite(flexion) || !is_finite(turn) || arm.elbow < 0 || arm.radial < 0 ||
       arm.elbow >= s.joints.len || arm.radial >= s.joints.len ||
       !mesh_positive(length_sq(arm.turn_axis)) { return false; }
    let bend = spin(v(0,0,1),arm.side*flexion);
    let twist = spin(arm.turn_axis,arm.side*turn);
    if !mesh_positive(length_sq(bend)) || !mesh_positive(length_sq(twist)) { return false; }
    s.joints[arm.elbow].delta.rotation = bend;
    s.joints[arm.radial].delta.rotation = twist;
    rig::evaluate(s);
    true
}
