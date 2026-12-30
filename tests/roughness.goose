import shot from "../src";

fn close(got: f32, expected: f32) { assert(abs(got-expected) < 0.000002); }

fn inspect(s: const Scene&, inverted: bool) {
    var pixels: float3[>..] = [];
    let cfg = Render { width:3,height:1,spp:1,pass:Pass.Roughness };
    render(s,cfg,pixels);
    for value,i in [0,128,255] {
        let q = float2 { (i+0.5)/3,0.5 };
        let a = sample_material(s,s.materials[0],q,float3_0);
        let b = sample_material(s,s.materials[1],q,float3_0);
        let expected: f32 = ((if inverted { 255-value } else { value }) as f32)*0.8/255;
        close(a.roughness,expected);
        close(pixels[i].x,expected);
        close(a.metallic,b.metallic);
        close(a.occlusion,b.occlusion);
        close(a.coat_roughness,b.coat_roughness);
        close(b.roughness,0.8*55/255);
    }
}

fn main() {
    var s = Scene {};
    var plate = Mesh {};
    rectangle(plate,float3_0,v(3,0,0),v(0,1,0));
    let old,problem = texture_rgb(s,3,1,[75,55,225, 15,55,200, 190,55,173],false);
    assert(problem == "");
    let m = Material { roughness:0.8,metallic:0.95,clearcoat:0.42,coat_roughness:0.6,
        metallic_roughness_texture:old,coat_roughness_texture:old,occlusion_texture:old };
    let id = add_mesh(s,plate);
    instance(s,id,Transform {},m);
    instance(s,id,at(v(0,-2,0)),m);
    s.camera = Camera { eye:v(0,0,3),aim:float3_0,ortho_height:1 };
    assert(save_scene(s,"build/rough-original.glb") == "");
    let scalar,err = texture_rgba(s,3,1,[0,45,2,255,128,76,15,127,255,99,81,0],false);
    assert(err == "");
    assert(roughness_map(s,0,scalar) == "");
    inspect(s,false);
    assert(roughness_map(s,0,scalar,ScalarChannel.Red,true) == "");
    inspect(s,true);
    assert(roughness_map(s,0,scalar,ScalarChannel.Alpha) == "");
    inspect(s,true);
    assert(s.materials[1] == m && s.materials[0].coat_roughness_texture == old);
    assert(save_scene(s,"build/rough-api.glb") == "");
    var copy = Scene {};
    copy.camera = s.camera;
    assert(load_scene(copy,"build/rough-api.glb") == "");
    inspect(copy,true);
    let tiny,one = texture_rgb(s,1,1,[1,7,128],false);
    assert(one == "");
    assert(roughness_map(s,0,tiny,ScalarChannel.Blue) == "");
    close(sample_material(s,s.materials[0],float2_0,float3_0).roughness,0.8*128/255);
    let bad,two = texture_rgb(s,2,1,[0,1,2,3,4,5],false);
    assert(two == "");
    let hdr,three = texture_linear(s,1,1,[rgb(1.3)]);
    let proc = pattern_texture(s,Pattern { kind:PatternKind.Checker });
    assert(three == "");
    let before = s.materials[0];
    let count = s.textures.len;
    let size = s.texels.len;
    for invalid in [bad,hdr,proc,-1 as i32] { assert(roughness_map(s,0,invalid) != ""); }
    assert(roughness_map(s,2,scalar) != "");
    assert(s.materials[0] == before && s.textures.len == count && s.texels.len == size);
    print("linear roughness channels, inversion, metallic isolation and rollback passed");
}
