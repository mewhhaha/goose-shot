import shot from "../src";

fn single(joint: i32, weight: f32) -> rig::Weights {
    rig::Weights { links: [rig::Influence { joint,weight }] }
}

fn check_four_sets(m: const Mesh&) {
    var arm = rig::Skeleton {};
    var sets: rig::Weights[>..] = [];
    for group in 4 {
        var w = rig::Weights {};
        for lane in 4 {
            let id = rig::joint(arm,-1,float3_0);
            w.links.push(rig::Influence { id,1 });
        }
        for i in m.positions.len { sets.push(w); }
    }
    let names = ["A","B","C","D","E","F","G","H","I","J","K","L","M","N","O","P"];
    let path = "build/rig-16.glb";
    assert(save_rig_sets(path,m,Material {},arm,sets,names) == "");
    var scene = Scene {};
    assert(load_scene(scene,path) == "");
    let start = scene.meshes[scene.instances[0].mesh].first_vertex;
    for p,i in m.positions { assert(length(scene.positions[start+i]-p) < 1e-5); }
}

fn main() {
    var arm = rig::Skeleton {};
    rig::joint(arm,-1,v(1,0,0));
    rig::joint(arm,0,v(1,0,0));
    var m = Mesh {};
    m.positions.append([v(1,0,0),v(3,0,0),v(2,1,0)]);
    m.normals.append([v(0,0,1);3]);
    m.uvs.append([float2_0;3]);
    m.faces.push(int3 { 0,1,2 });
    check_four_sets(m);
    let names = ["Shoulder","Elbow"];
    let times: f32[3] = [0,1,2];
    let still = rig::Pose {};
    let raise = rig::Pose { rotation: spin(v(0,0,1),1.570796327) };
    let shift = rig::Pose { translation: v(0,1,0) };
    let motion = [still,still,still,raise,shift,still];
    let weights = [single(0,1),single(1,1),single(0,3)];
    let more = [rig::Weights {},rig::Weights {},single(1,1)];
    let path = "build/rig.glb";
    let err = save_rig(path,m,Material {},arm,weights,names,times,motion,more);
    if err != "" { abort(err); }
    assert(save_rig(path,m,Material {},arm,weights,names,times,motion,more,true)
           == "glTF matrix blending cannot guarantee exact dual-quaternion skinning");
    var s = Scene {};
    assert(load_scene_at(s,path,0,1) == "");
    assert(length(s.positions[s.meshes[s.instances[0].mesh].first_vertex+2]-v(1.75,0.75,0)) < 1e-5);
    let combined = [single(0,1),single(1,1),rig::pair(0,1,0.25)];
    assert(save_rig("build/rig.gltf",m,Material {},arm,combined,names,times,motion) == "");
    let invalid = [single(0,1),single(2,1),single(0,1)];
    assert(save_rig(path,m,Material {},arm,invalid,names) == "invalid skin joint index");
    assert(save_rig(path,m,Material {},arm,weights,names,[],[],weights) == "duplicate nonzero skin joint");
    var too_many: rig::Weights[>..] = [];
    for i in 5 { too_many.append(weights); }
    assert(save_rig_sets(path,m,Material {},arm,too_many,names)
           == "glTF rig export supports at most 16 influences per vertex");
    assert(save_rig(path,m,Material {},arm,weights,names,times,motion[..5]) != "");
    let bad_name: u8[1] = [0xff];
    assert(save_rig(path,m,Material {},arm,weights,["Shoulder",bad_name[..]]) == "invalid UTF-8 joint name");
    arm.joints[1].inverse_bind.translation.x = -1;
    assert(save_rig(path,m,Material {},arm,weights,names) == "inverse bind does not match joint rest pose");
    // Both float32 lengths would overflow to infinity and mask this error.
    arm.joints[1].bind.translation.x = 1e20;
    assert(save_rig(path,m,Material {},arm,weights,names) == "inverse bind does not match joint rest pose");
    // All of the failing writes must preserve the previous two-set animation.
    assert(load_scene_at(s,path,0,0.5) == "");
    var angled = rig::Skeleton {};
    rig::joint(angled,-1,v(1,2,0),spin(v(1,0,0),0.63));
    rig::joint(angled,0,v(0,1,1),spin(v(0,0,1),-0.8));
    let rest = "build/rest.glb";
    assert(save_rig(rest,m,Material {},angled,weights,names,[],[],[],true) == "");
    assert(load_scene(s,rest) == "");
    let start = s.meshes[s.instances[0].mesh].first_vertex;
    for p,i in m.positions { assert(length(s.positions[start+i]-p) < 1e-5); }
    print("rig export tests passed");
}
