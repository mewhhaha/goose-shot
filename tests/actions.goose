import shot from "../src";

fn main() {
    var s = Scene {};
    var m = Mesh {};
    box(m,v(0.5,1,0.5));
    instance(s,add_mesh(s,m),Transform {},Material {});
    add_node(s,-1,Transform {},"Walker",0);
    let path = "build/actions.glb";
    let rest = Transform {};
    let poses = [rest,rest,rest,at(v(0.4,0,0)),at(v(1,0,0))];
    let times: f32[5] = [0,0.5,1,1.5,2];
    let actions = [ActionRange { "Idle",0,2,0,true },ActionRange { "Walk",2,4,0,true },
                   ActionRange { "InPlace",2,4,0,true,true }];
    let err = save_actions(s,path,times,poses,actions);
    if err != "" { abort(err); }
    assert(save_actions(s,"build/actions.gltf",times,poses,actions) == "");
    assert(save_actions(s,path,times,poses,[actions[0],actions[0]]) == "duplicate action name");
    assert(save_actions(s,path,times,poses,[ActionRange { "bad",3,5,0 }]) == "invalid action key range");
    assert(save_actions(s,path,times,poses,[ActionRange { "bad",0,1,1 }]) == "invalid action root node");
    var choices: u8[>..] = [];
    assert(load_action(s,path,"Walk",1,choices) == "");
    assert(choices[..] == "0 \"Idle\", 1 \"Walk\", 2 \"InPlace\"");
    assert(s.instances[0].transform.translation == v(1,0,0));
    assert(load_action(s,path,"Gone",1,choices) == "missing animation name");
    assert(s.instances[0].transform.translation == v(1,0,0));
    assert(load_action(s,path,"InPlace",1,choices) == "");
    assert(s.instances[0].transform.translation == float3_0);
    assert(load_action(s,path,"Idle",0.5,choices) == "");
    assert(s.instances[0].transform.translation == float3_0);
    var arm = rig::Skeleton {};
    rig::joint(arm,-1,float3_0);
    var weights: rig::Weights[>..] = [];
    for i in m.positions.len { weights.push(rig::Weights { links: [rig::Influence {0,1}] }); }
    var deltas: rig::Pose[>..] = [];
    for pose in poses { deltas.push(rig::Pose { translation: pose.translation }); }
    let rig_path = "build/rig-actions.glb";
    assert(save_rig(rig_path,m,Material {},arm,weights,["Hip"],times,deltas,[],true,actions) == "");
    // A wholly stationary action still needs a channel on the chosen root.
    // Node zero is the armature, while Hip is the first actual joint.
    assert(save_rig("build/rig-idle.gltf",m,Material {},arm,weights,["Hip"],
                    times[..3],deltas[..3],[],true,actions[..1]) == "");
    assert(load_action(s,rig_path,"Walk",1,choices) == "");
    let start = s.meshes[s.instances[0].mesh].first_vertex;
    assert(s.positions[start] == m.positions[0]+v(1,0,0));
    print("action export tests passed");
}
