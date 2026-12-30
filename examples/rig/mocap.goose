// Preview the same BVH take on its original bones and shorter bones.
import shot from "../../src";

var take = bvh::Take {};
var source = rig::Skeleton {};
var puppet = rig::Skeleton {};
var motion = action::Clip {};
var pose = action::Pose {};

fn bones(scene: Scene&, actor: const rig::Skeleton&, offset: float3, color: float3) {
    var cap = Mesh {};
    uv_sphere(cap,0.091,28,14);
    let pivot = add_mesh(scene,cap);
    let enamel = Material { albedo:color,roughness:0.27 };
    let brass = Material { albedo:v(0.82,0.49,0.11),metallic:0.72,roughness:0.28 };
    for &joint in actor.joints {
        let p = joint.world.translation+offset;
        instance(scene,pivot,at(p),brass);
        if joint.parent >= 0 {
            let from = actor.joints[joint.parent].world.translation+offset;
            let rot = rig::swing(v(0,1,0),normalize(p-from),v(1,0,0));
            var rod = Mesh {};
            cylinder(rod,0.06,length(joint.bind.translation),24,true);
            instance(scene,add_mesh(scene,rod),Transform { translation:(p+from)*0.5,rotation:rot },enamel);
        }
    }
}

fn draw(s: Scene&, f: Frame) {
    assert(action::sample(pose,source,motion,f.time).len == 0);
    assert(action::apply(source,pose).len == 0);
    // This second character uses matching indices and rest axes. Keep
    // the same root translation and apply the rotations to its own bind.
    assert(action::apply(puppet,pose).len == 0);
    bones(s,source,v(-2,0,0),v(0.02,0.4,0.47));
    bones(s,puppet,v(1.2,0,0),v(0.95,0.18,0.027));
    let center = source.joints[0].world.translation + v(0,1.15,0);
    let eye = center+v(2.8,2.4,8.0);
    s.camera = Camera { eye:eye,aim:center,fov:28.5,focus:distance(eye,center) };
    area_light(s,center+v(-2,4,3),center,v(0,1,0),3,3,v(121,113,98));
    area_light(s,center+v(3,3,-2),center,v(0,1,0),2,2,v(69,83,98));
}

fn main() {
    let d = bvh::load(take,source,motion,"examples/rig/reach.bvh",bvh::Space { scale:0.01 });
    if d.message.len > 0 {
        print("reach.bvh line ",d.line," column ",d.column);
        fail(d.message);
    }
    for &joint in take.joints {
        let factor: f32 = if joint.parent < 0 { 1.0 } else { 0.65 };
        rig::joint(puppet,joint.parent,joint.offset*factor);
    }
    film(Film { title:"Motion capture",fps:30,frames:31 },draw);
}
