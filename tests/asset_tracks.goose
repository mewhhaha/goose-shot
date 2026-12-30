import shot from "../src";

fn expect_error(s: const Scene&, times: const f32[:], poses: const Transform[:]) {
    var out: u8[>..] = [31];
    let err = asset::write_animation(out,s,true,times,poses);
    assert(err.len > 0 && out.len == 1 && out[0] == 31);
}

fn check_pose_changes(base: const Scene&) {
    var other = Scene {};
    assert(apply_model(other,base) == "");
    other.instances[0].transform.translation.x = 2;
    other.camera.eye.y = 3;
    assert(check_animation_pose(base,other) == "");
    other.materials[0].metallic = 1;
    assert(check_animation_pose(base,other) != "");
    other.materials[0] = base.materials[0];
    other.texels[0].z = 1;
    assert(check_animation_pose(base,other) != "");
    other.texels[0] = base.texels[0];
    other.instances[0].material = 1;
    assert(check_animation_pose(base,other) != "");
    other.instances[0].material = base.instances[0].material;
    other.positions[0].y = 0.1;
    assert(check_animation_pose(base,other) != "");
    other.positions[0] = base.positions[0];
    assert(check_animation_pose(base,other) == "");
    other.instances.clear();
    assert(check_animation_pose(base,other) != "");
}

fn main() {
    var m = Mesh {};
    m.positions.append([v(0,0,0),v(1,0,0),v(0,1,0)]);
    m.normals.append([v(0,0,1),v(0,0,1),v(0,0,1)]);
    m.uvs.append([float2 {0,0},float2 {1,0},float2 {0,1}]);
    m.faces.push(int3 {0,1,2});
    var s = Scene {};
    let id = add_mesh(s,m);
    let tex,e1 = texture_rgb(s,1,1,[128,30,40]);
    let map,e2 = texture_rgb(s,1,1,[128,128,255],false);
    assert(e1 == "" && e2 == "");
    let mat = Material { texture:tex,normal_texture:map,uv_scale:float2 {1.5,2} };
    let slot = add_material(s,mat);
    instance(s,id,Transform {},slot);
    instance(s,id,Transform {scale:v(-1,1,1)},slot);
    m.positions[1].x = 2;
    let other = add_mesh(s,m);
    instance(s,other,at(v(0,-2,0)),Material {});
    assert(asset::check_scene(s) == "");
    check_pose_changes(s);
    var poses: Transform[>..] = [];
    let times: f32[4] = [0,0.5,1.25,2.0];
    for frame in times.len {
        for &obj in s.instances { poses.push(obj.transform); }
    }
    var out: u8[>..] = [];
    poses[5].rotation = -floatq_identity;
    let idle = asset::write_animation(out,s,true,times,poses);
    assert(idle.len > 0 && out.len == 0);
    poses[3].translation = v(2,0,4);
    poses[3].rotation = floatq {0,0,-1e30,-1e30};
    poses[6].rotation = floatq {0,0,1e-30,0};
    poses[9].rotation = floatq {0,0,-1,1};
    poses[7].scale = v(-3,4,0.5);
    for path in ["build/animated.glb","build/animated.gltf"] {
        assert(save_animation(s,path,times,poses) == "");
        var loaded = Scene {};
        assert(load_scene(loaded,path) == "" && loaded.instances.len == 3);
        assert(loaded.materials[0] == mat && loaded.texels == s.texels);
        assert(loaded.instances[0].mesh == loaded.instances[1].mesh);
        assert(loaded.instances[0].transform.translation == float3_0);
        let err = load_scene_at(loaded,path,0,0.25);
        if err.len > 0 { print(err); }
        assert(err == "");
        assert(loaded.instances[0].transform.translation == v(1,0,2));
        let v1 = rotate(loaded.instances[0].transform.rotation,v(1,0,0));
        assert(length_sq(v1-v(0.7071068,0.7071068,0)) < 1e-8);
        assert(load_scene_at(loaded,path,0,1.25) == "");
        assert(loaded.instances[1].transform.scale == v(-3,4,0.5));
        assert(load_scene_at(loaded,path,0,2.0) == "");
        let v2 = rotate(loaded.instances[0].transform.rotation,v(1,0,0));
        assert(length_sq(v2-v(0,-1,0)) < 1e-8);
        assert(loaded.instances[2].transform.translation == v(0,-2,0));
    }
    assert(save_animation(s,"build/motion.obj",times,poses).len > 0);
    // Failing validation leaves the existing animated file intact.
    var before: u8[>..] = [];
    var after: u8[>..] = [];
    assert(read_file("build/animated.glb",before));
    assert(save_animation(s,"build/animated.glb",times[..1],poses[..3]).len > 0);
    assert(read_file("build/animated.glb",after) && before == after);
    expect_error(s,times[..1],poses[..3]);
    expect_error(s,[0 as f32,0.5,0.5,1],poses);
    expect_error(s,[1 as f32,2,3,4],poses);
    expect_error(s,[0 as f32,0.5,0.2,1],poses);
    expect_error(s,times,poses[..11]);
    let nan = binary::f32_of_bits(0x7fc00000);
    expect_error(s,[0 as f32,nan,1,2],poses);
    poses[1].translation.x = 1;
    expect_error(s,times,poses);
    poses[1].translation.x = 0;
    poses[7].scale.x = 1;
    expect_error(s,times,poses);
    poses[7].scale.x = 0;
    expect_error(s,times,poses);
    poses[7].scale.x = -1;
    poses[5].rotation = floatq { 0,0,0,0 };
    expect_error(s,times,poses);
    poses[5].rotation = floatq_identity;
    poses[11].translation.x = nan;
    expect_error(s,times,poses);
    print("track writer tests passed");
}
