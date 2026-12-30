import shot from "../src";

fn near(a: float3,b: float3) { assert(distance(a,b) < 0.000002); }
fn mirror(p: float3) -> float3 { v(-p.x,p.y,p.z) }

fn mark(m: const bone::Model&, s: const rig::Skeleton&, name: const u8[:]) -> float3 {
    let point,ok = bone::point(m,s,bone::find(m,name));
    assert(ok);
    point
}

fn verify(m: const bone::Model&, s: const rig::Skeleton&, ids: arm::Rig) {
    for &b in m.bones {
        let f = bone::frame(s,b);
        let edge = f.distal-f.proximal;
        assert(abs(length(edge)-distance(b.distal,b.proximal)) < 1e-6);
        near(normalize(edge),f.axis);
        near(cross(f.axis,f.up),f.side);
        assert(abs(dot(f.up,f.side)) < 1e-6);
        let capsule = bone::capsule(s,b);
        let center = f.proximal+0.5*edge;
        assert(abs(bone::clearance(capsule,center)+b.radius) < 1e-6);
        assert(abs(bone::clearance(capsule,center+f.up*(2*b.radius))-b.radius) < 1e-6);
        near(bone::closest(capsule,f.distal+edge),f.distal);
    }
    for &item,i in m.landmarks {
        let parent = s.joints[m.bones[item.bone].joint].world;
        let p,ok = bone::point(m,s,i as i32);
        assert(ok);
        near(rotate(conjugate(parent.rotation),p-parent.translation),item.local);
    }
    near(mark(m,s,"elbow"),rig::place(s,ids.elbow).translation);
    let center = 0.5*(mark(m,s,"wrist.ulna")+mark(m,s,"wrist.radius"));
    near(center,rig::place(s,ids.palm).translation);
}

fn check_arm() {
    var m = bone::Model {};
    var s = rig::Skeleton {};
    let ids,err = arm::build(s,m);
    assert(err.len == 0 && m.bones.len == 4 && m.landmarks.len == 11);
    assert(arm::pose(s,ids,0,0));
    verify(m,s,ids);
    near(mark(m,s,"elbow"),v(0.31,0,0));
    near(rig::place(s,ids.palm).translation,v(0.57,0,0));
    assert(arm::pose(s,ids,1.57079633,0));
    verify(m,s,ids);
    near(rig::place(s,ids.palm).translation,v(0.31,0.26,0));
    let ulna = mark(m,s,"wrist.ulna");
    let radius = mark(m,s,"wrist.radius");
    let origin = mark(m,s,"radial.head");
    let elbow = mark(m,s,"elbow");
    assert(arm::pose(s,ids,1.57079633,1.57079633));
    verify(m,s,ids);
    near(mark(m,s,"wrist.ulna"),ulna);
    near(mark(m,s,"elbow"),elbow);
    near(mark(m,s,"radial.head"),origin);
    let rotated = mark(m,s,"wrist.radius");
    assert(distance(rotated,radius) > 0.03);
    near(rotated,origin+rotate(spin(ulna-origin,1.57079633),radius-origin));
    let bend = s.joints[ids.elbow].delta;
    let twist = s.joints[ids.radial].delta;
    assert(!arm::pose(s,ids,0,1e15) && !arm::pose(s,ids,1e15,0));
    assert(s.joints[ids.elbow].delta == bend && s.joints[ids.radial].delta == twist);
    near(mark(m,s,"wrist.radius"),rotated);
    s.joints[ids.shoulder].delta = rig::Pose { v(2,0.5,-1),spin(v(1,1,1),0.92) };
    rig::evaluate(s);
    verify(m,s,ids);
    var scene = Scene {};
    for &b in m.bones { assert(bone::draw(scene,s,b,Material {})); }
    assert(bone::inspect(scene,s,m) && asset::check_scene(scene).len == 0);
    assert(scene.instances.len == 4+4*3+11);
}

fn check_mirror() {
    var a = rig::Skeleton {};
    var b = rig::Skeleton {};
    var left = bone::Model {};
    var right = bone::Model {};
    let shape = arm::Shape { upper:0.36,forearm:0.282,width:0.92 };
    let r,err = arm::build(a,right,shape);
    var mirrored = shape;
    mirrored.left = true;
    let l,problem = arm::build(b,left,mirrored);
    assert(err.len == 0 && problem.len == 0);
    for i in 21 {
        let t: f32 = i*0.05;
        assert(arm::pose(a,r,1.6*t,2*t-1));
        assert(arm::pose(b,l,1.6*t,2*t-1));
        verify(right,a,r);
        verify(left,b,l);
        near(mark(right,a,"elbow"),v(0.36,0,0));
        for &landmark in right.landmarks {
            let name = landmark.name[..];
            near(mirror(mark(right,a,name)),mark(left,b,name));
        }
        for &source,j in right.bones {
            let first = bone::frame(a,source);
            let second = bone::frame(b,left.bones[j]);
            near(mirror(first.axis),second.axis);
            near(mirror(first.up),second.up);
            near(-mirror(first.side),second.side);
        }
    }
}

fn check_custom() {
    var s = rig::Skeleton {};
    let j = rig::joint(s,-1,v(1,0,0));
    var m = bone::Model {};
    var scene = Scene {};
    var custom = Mesh {};
    box(custom,v(0.17,0.06,0.07));
    let id = add_mesh(scene,custom);
    let rib = bone::Bone { name:"rib",joint:j,proximal:v(-0.085,0,0),distal:v(0.085,0,0),
                          roll:v(0,0,1),radius:0.025,mesh:id };
    let slot = bone::add(m,s,rib);
    assert(slot == 0 && bone::add(m,s,rib) == -1);
    let clip = bone::Landmark { "clip",slot,v(0,0.03,0) };
    assert(bone::attach(m,clip) == 0 && bone::attach(m,clip) == -1);
    near(mark(m,s,"clip"),v(1,0.03,0));
    assert(bone::draw(scene,s,rib,Material {}));
    assert(scene.meshes.len == 1 && scene.instances[0].mesh == id);
    assert(scene.instances[0].transform == rig::place(s,j));
    var invalid = rib;
    invalid.name.clear();
    invalid.name.append("bad");
    invalid.roll = v(1,0,0);
    assert(bone::add(m,s,invalid) == -1 && !bone::surface(custom,invalid));
    let p,ok = bone::point(m,s,bone::find(m,"absent"));
    assert(!ok);
    for bad in [arm::Shape { forearm:0 },arm::Shape { upper:1e-22 },
                arm::Shape { forearm:1e17,width:1e10 }] {
        let none,err = arm::build(s,m,bad);
        assert(err.len != 0 && m.bones.len == 1 && s.joints.len == 1);
        near(mark(m,s,"clip"),v(1,0.03,0));
    }
}

fn main() {
    check_arm();
    check_mirror();
    check_custom();
    print("bone and landmark tests passed");
}
