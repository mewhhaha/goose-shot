import shot from "../src";

fn compare(s: const Scene&, a: f32, b: f32) {
    for &item,i in s.instances {
        let start = s.meshes[item.mesh].first_vertex;
        let w: f32 = if i == 0 { a } else { -0.5 };
        let z: f32 = if i == 0 { b } else { 0.25 };
        assert(length(s.positions[start]-v(w,0,z)) < 1e-5);
        assert(length(s.normals[start]-normalize(v(0,w,1))) < 1e-5);
        assert(s.positions[start+1] == v(1,0,0));
    }
}

// A sampled surface can have one target per frame. Exercise a late
// lane in the mesh defaults, a node override and an interpolated track.
fn long_clip(s: const Scene&, id: i32) {
    let count = 256;
    let early = [rig::Delta { 0,v(1,0,0) }];
    let middle = [rig::Delta { 0,v(0,1,0) }];
    let last = [rig::Delta { 0,v(0,0,1) }];
    var names: u8[>..] = [];
    for i in count+1 {
        names.push(('A'+i/26) as u8);
        names.push(('a'+i%26) as u8);
    }
    var targets: MorphTarget[>..] = [];
    for i in count+1 {
        let changes = if i == count-1 { last[..] } else if i == 128 { middle[..] } else { early[..] };
        targets.push(MorphTarget { names[i*2..i*2+2],changes,if i == count-1 { 0.25 } else { 0.0 } });
    }
    var over: f32[>..] = [];
    over.resize(count,0);
    over[128] = -0.5;
    var keys: f32[>..] = [];
    keys.resize(count*2,0);
    keys[2*count-1] = 1;
    let times: f32[2] = [0,1];
    let track = CurveTrack { 0,"weights",times[..],keys[..] };
    let path = "build/long-morph.glb";
    let err, _ = save_morphs(s,path,id,targets[..count],[MorphOverride { 1,over[..] }],[track]);
    if err != "" { abort(err); }
    let bad, _ = save_morphs(s,path,id,targets);
    assert(bad == "expected 1 to 256 morph targets");
    var loaded = Scene {};
    assert(load_scene(loaded,path) == "");
    assert(loaded.positions[loaded.meshes[loaded.instances[0].mesh].first_vertex].z == 0.25);
    for time in [0.0,0.5,1.0] {
        assert(load_scene_at(loaded,path,0,time as f32) == "");
        for &item,i in loaded.instances {
            let at = loaded.meshes[item.mesh].first_vertex;
            assert(loaded.positions[at] == (if i == 0 { v(0,0,time as f32) } else { v(0,-0.5,0) }));
        }
    }
}

fn main() {
    var m = Mesh {};
    m.positions.append([v(0,0,0),v(1,0,0),v(0,1,0)]);
    m.normals.append([v(0,0,1);3]);
    m.uvs.append([float2_0;3]);
    m.faces.push(int3 {0,1,2});
    var s = Scene {};
    let id = add_mesh(s,m);
    let slot = add_material(s,Material {});
    for i in 2 { instance(s,id,at(v(2*i,0,0)),slot); }
    long_clip(s,id);
    let changes = [rig::Delta { 0,v(1,0,0),v(0,1,0) }];
    let puff = [rig::Delta { 0,v(0,0,1) }];
    let targets = [MorphTarget { "Slide",changes[..],0.25 }, MorphTarget { "Puff",puff[..],0.1 }];
    let other: f32[2] = [-0.5,0.25];
    let override = [MorphOverride { 1,other[..] }];
    let times: f32[3] = [0,1,2];
    let keys: f32[6] = [0,0,0.6,0.2,-0.4,0.8];
    let curve = CurveTrack { 0,"weights",times[..],keys[..] };
    for path in ["build/expressions.glb","build/expressions.gltf"] {
        let err, index = save_morphs(s,path,id,targets,override,[curve]);
        if err.len > 0 { abort(err); }
        assert(index == -1);
        let invalid = [rig::Delta { 3,v(1,0,0) }];
        let bad, which = save_morphs(s,path,id,[targets[0],MorphTarget { "Bad",invalid[..] }]);
        assert(which == 1 && bad == "invalid or repeated morph vertex");
        var t = Scene {};
        assert(load_scene(t,path) == "" && t.instances.len == 2);
        compare(t,0.25,0.1);
        for time,i in [0.0,0.5,1.0,1.5,2.0] {
            assert(load_scene_at(t,path,0,time as f32) == "");
            let a: f32[5] = [0,0.3,0.6,0.1,-0.4];
            let b: f32[5] = [0,0.1,0.2,0.5,0.8];
            compare(t,a[i],b[i]);
        }
    }
    var arm = rig::Skeleton {};
    rig::joint(arm,-1,float3_0);
    let weights = [rig::Weights { links: [rig::Influence {0,1}] };3];
    let bend = rig::Pose { rotation: spin(v(0,0,1),1.570796327) };
    let path = "build/skinned-morph.glb";
    let err = save_rig(path,m,Material {},arm,weights,["Bone"],[0.0,1.0],[rig::Pose {},bend],[],true,[],targets);
    if err != "" { abort(err); }
    var t = Scene {};
    assert(load_scene_at(t,path,0,1) == "");
    let start = t.meshes[t.instances[0].mesh].first_vertex;
    assert(length(t.positions[start] - v(0,0.25,0.1)) < 1e-5);
    assert(length(t.normals[start] - normalize(v(-0.25,0,1))) < 1e-5);
    var result: rig::Delta[>..] = [];
    var error: u8[>..] = [];
    var sample = Mesh {};
    rig::morph(sample,m,[rig::Morph { changes[..],0.25 }]);
    assert(capture_morph(m,sample,[0,1,2],4,9,result,error) && result.len == 1);
    assert(!capture_morph(m,sample,[1,0,2],4,10,result,error));
    assert(result.len == 1 && error[..] == "mesh 4 frame 10 changed vertex order");
    sample.faces[0] = int3 { 0,2,1 };
    assert(!capture_morph(m,sample,[0,1,2],4,11,result,error));
    assert(error[..] == "mesh 4 frame 11 changed topology, UVs or vertex count");
    // Two finite positions can have a delta outside float32 range.
    sample.faces[0] = m.faces[0];
    m.positions[0].x = -2.0e38;
    sample.positions[0].x = 2.0e38;
    assert(!capture_morph(m,sample,[0,1,2],4,12,result,error));
    assert(result.len == 1 && error[..] == "mesh 4 frame 12 nonfinite morph delta");

    // The writer normalizes the base normal. The delta must follow the
    // same scale to preserve the direction of their weighted sum.
    s.normals[0] = v(0,0,2);
    let scaled = "build/scaled-morph.glb";
    let problem, index = save_morphs(s,scaled,id,targets);
    assert(problem == "" && index == -1 && load_scene(t,scaled) == "");
    let first = t.meshes[t.instances[0].mesh].first_vertex;
    assert(length(t.normals[first]-normalize(v(0,0.25,2))) < 1e-5);
    print("morph export tests passed");
}
