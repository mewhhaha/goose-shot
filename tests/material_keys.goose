import shot from "../src";

fn unlit() {
    var s = Scene {};
    var m = Mesh {};
    panel(m);
    instance(s,add_mesh(s,m),Transform {},Material {
        albedo:float3_0,emission:v(0.1,0.2,0.3),ior:1,alpha:0.25,alpha_mask:true,unlit_base:true });
    var poses: Transform[>..] = [];
    for i in 2 { append_pose(poses,s); }
    let times: f32[2] = [0,2];
    let target = [MaterialTarget { 0,MaterialProperty.BaseColor }];
    var data: float4[>..] = [];
    let invalid = [MaterialTarget { 0,MaterialProperty.Emission }];
    assert(append_material_pose(data,s,invalid) == "material 0/emissiveFactor unlit materials use base color");
    assert(data.len == 0 && append_material_pose(data,s,target) == "");
    data.push(float4 { 0.9,0.8,0.1,0.75 });
    let path = "build/unlit-factors.glb";
    assert(save_animation(s,path,times,poses,"Neon",MaterialKeys { target[..],data[..] }) == "");
    var copy = Scene {};
    assert(load_scene_at(copy,path,0,1) == "");
    let mid = copy.materials[0];
    assert(mid.unlit_base && mid.alpha_mask && mid.alpha == 0.5);
    assert(length(mid.emission-v(0.5,0.5,0.2)) < 1e-6);
}

fn main() {
    unlit();
    var s = Scene {};
    var m = Mesh {};
    panel(m);
    let shape = add_mesh(s,m);
    let shared = add_material(s,Material { albedo:v(0.1,0.2,0.3),emission:v(0,0.5,0),alpha:0.25 });
    instance(s,shape,Transform {},shared);
    instance(s,shape,at(v(1,0,0)),shared);
    instance(s,shape,at(v(2,0,0)),Material {});
    var poses: Transform[>..] = [];
    for i in 2 { append_pose(poses,s); }
    let times: f32[2] = [0,2];
    let channels = [MaterialTarget { 0,MaterialProperty.BaseColor },MaterialTarget { 0,MaterialProperty.Emission }];
    var data: float4[>..] = [];
    assert(append_material_pose(data,s,channels) == "");
    data.append([float4 { 0.9,0.8,0.1,0.75 },float4 { 8,0,0.4,0 }]);
    let keys = MaterialKeys { channels[..],data[..] };
    let path = "build/factors-only.glb";
    assert(save_animation(s,path,times,poses,"Paint",keys) == "");
    var copy = Scene {};
    assert(load_scene(copy,path) == "");
    assert(copy.materials == s.materials);
    for t in [2,0,1] {
        assert(load_scene_at(copy,path,0,t) == "");
        assert(copy.instances[0].material == copy.instances[1].material && copy.instances[2].material == 1);
        assert(copy.materials[1] == s.materials[1]);
        let target = copy.materials[0];
        let f: f32 = t*0.5;
        assert(length(target.albedo-lerp(xyz(data[0]),xyz(data[2]),f)) < 0.000001);
        assert(length(target.emission-lerp(xyz(data[1]),xyz(data[3]),f)) < 0.000001);
        assert(abs(target.alpha-(0.25+f*0.5)) < 0.000001);
    }
    assert(check_animation_pose(s,copy) == "animation changed material or texture data");
    assert(check_animation_pose(s,copy,channels) == "");
    copy.wear_layers.push(wear::Layer { 0,0,1,wear::Mask {} });
    assert(check_animation_pose(s,copy,channels) == "animation changed a material wear mask");
    copy.wear_layers.clear();
    copy.materials[0].roughness = 0.83;
    assert(check_animation_pose(s,copy,channels) == "animation changed material or texture data");
    copy.materials[0].roughness = s.materials[0].roughness;
    copy.materials[1].texture = 0;
    assert(check_animation_pose(s,copy,channels) == "animation changed material or texture data");
    let bad = [MaterialTarget { 9,MaterialProperty.Emission },channels[1]];
    let problem = save_animation(s,path,times,poses,"Paint",MaterialKeys { bad[..],data[..] });
    assert(problem == "material 9/emissiveFactor index out of range");
    let duplicate = [channels[0],channels[0]];
    assert(save_animation(s,path,times,poses,"Paint",MaterialKeys { duplicate[..],data[..] }) != "");
    data[2].x = -1;
    assert(save_animation(s,path,times,poses,"Paint",MaterialKeys { channels[..],data[..] }) ==
           "material 0/pbrMetallicRoughness/baseColorFactor key outside [0,1]");
    data[2].x = 0.9;
    data[3].w = 1;
    assert(save_animation(s,path,times,poses,"Paint",MaterialKeys { channels[..],data[..] }) != "");
    assert(load_scene_at(copy,path,0,1) == "" && copy.materials[0].emission.x == 4);
    print("static nodes, HDR emission, alpha, shared materials, seeking and rollback passed");
}
