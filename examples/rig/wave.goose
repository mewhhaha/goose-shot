// Windup courier. The feet keep marching while the right arm waves.
import shot from "../../src";

fn turn(t: f32, axis: float3, angle: f32) -> Key<rig::Pose> {
    Key<rig::Pose> { t,rig::Pose { rotation: spin(axis,angle) } }
}

fn piece(s: Scene&, rigging: const rig::Skeleton&, joint: i32,
         offset: float3, size: float3, color: float3, radius: f32 = 0.045) {
    var m = Mesh {};
    rounded_box(m,size,radius,3);
    instance(s,add_mesh(s,m),rig::place(rigging,joint,at(offset)),Material { albedo:color,roughness:0.31 });
}

fn draw(s: Scene&, f: Frame) {
    var toy = rig::Skeleton {};
    let hips = rig::joint(toy,-1,v(0,0.46,-0.42));
    let chest = rig::joint(toy,hips,v(0,0.19,0));
    let left = rig::joint(toy,hips,v(-0.115,0,0));
    let right = rig::joint(toy,hips,v(0.115,0,0));
    let arm = rig::joint(toy,chest,v(0.305,0.12,0));
    let other = rig::joint(toy,chest,v(-0.305,0.12,0));
    let x = v(1,0,0);
    let z = v(0,0,1);
    var idle = action::Clip {};
    var walk = action::Clip {};
    let start = Key<rig::Pose> { 0,rig::Pose {},Ease.Linear };
    let finish = Key<rig::Pose> { 2,rig::Pose { translation:v(0,0,0.84) } };
    assert(action::add(walk,hips,[start,finish]).len == 0);
    for id in [left,right,arm,other] {
        let a: f32 = if id == left || id == arm { 0.31 } else { -0.31 };
        let stride = [turn(0,x,a),turn(0.5,x,-a),turn(1,x,a),turn(1.5,x,-a),turn(2,x,a)];
        assert(action::add(walk,id,stride).len == 0);
    }
    var wave = action::Clip {};
    let greeting = [turn(0,z,0),turn(0.3,z,2.4),turn(0.5,z,2.96),turn(0.7,z,2.4),
                    turn(0.9,z,2.96),turn(1.1,z,2.4),turn(1.4,z,0)];
    assert(action::add(wave,arm,greeting,action::Channel.Rotation).len == 0);
    var nod = action::Clip {};
    assert(action::add(nod,chest,[turn(0,x,0.1),turn(0.15,x,0.32),turn(0.4,x,0.1)]).len == 0);
    var pose = action::Pose {};
    let upper: f32[6] = [0,1,0,0,1,1];
    let t = f.time;
    assert(action::sample(pose,toy,idle,t).len == 0);
    assert(action::crossfade(pose,walk,t,ramp(t,0,0.3)).len == 0);
    let lift = min(ramp(t,0.3,0.56),1.0-ramp(t,1.44,1.7));
    assert(action::overlay(pose,wave,t-0.3,lift,upper).len == 0);
    assert(action::additive(pose,nod,t-0.65,0,0.75,upper).len == 0);
    // Set hip height from the lowest rounded sole in this stride.
    var height: f32 = 0.0;
    for id in [left,right] {
        let q = pose.deltas[id].rotation;
        let center = rotate(q,v(0,-0.36,0.035));
        let up = rotate(conjugate(q),v(0,1,0));
        height = max(height,-center.y + 0.025*abs(up.y) + 0.08*abs(up.z) + 0.045);
    }
    pose.deltas[hips].translation.y = height-toy.joints[hips].bind.translation.y;
    assert(action::apply(toy,pose).len == 0);

    let ink = v(0.018,0.043,0.052);
    let saffron = v(0.99,0.41,0.035);
    let cream = v(0.91,0.85,0.67);
    piece(s,toy,chest,float3_0,v(0.42,0.46,0.25),saffron);
    piece(s,toy,chest,v(0,0.45,0),v(0.55,0.39,0.38),cream,0.105);
    for i in 2 {
        let side: f32 = if i == 0 { -1 } else { 1 };
        piece(s,toy,chest,v(side*0.103,0.47,0.184),v(0.049,0.086,0.04),ink,0.018);
    }
    for id in [left,right] {
        piece(s,toy,id,v(0,-0.16,0),v(0.14,0.33,0.14),ink);
        piece(s,toy,id,v(0,-0.36,0.035),v(0.196,0.14,0.25),cream);
    }
    for id in [arm,other] {
        piece(s,toy,id,v(0,-0.13,0),v(0.135,0.37,0.15),saffron);
        piece(s,toy,id,v(0,-0.37,0),v(0.15,0.15,0.16),ink,0.07);
    }
    var studio = Mesh {};
    cyclorama(studio,12,6,-3,1.4,6);
    instance(s,add_mesh(s,studio),Transform {},Material { albedo:v(0.05,0.21,0.19) });
    let focus = v(0.09,0.71,0);
    let eye = v(1.25,1.18,3.8);
    s.camera = Camera { eye:eye,aim:focus,fov:32,focus:distance(eye,focus) };
    area_light(s,v(-2,3,2),focus,v(0,1,0),2,2,v(58,54,49));
    area_light(s,v(2,2,-1),focus,v(0,1,0),1.8,1.8,v(23,29,33));
}

fn main() {
    film(Film { title:"Windup courier",frames:61,fps:30 },draw);
}
