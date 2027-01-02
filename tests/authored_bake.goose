import shot from "../src";

// The low panel has T = +Y, B = +X, N = +Z. This is intentionally
// independent of its UV axes. Both bakers must use the exported frame.
fn repaint(s: const Scene&, pt: baker::Point, var source: baker::Maps) -> baker::Maps {
    assert(length(source.normal-v(0.6,0,0.8)) < 0.00001);
    source.normal = v(0,0.6,0.8);
    source
}

fn main() {
    var high = Mesh {};
    panel(high);
    for &n in high.normals { n = v(0.6,0,0.8); }
    var low = Mesh {};
    panel(low);
    var s = Scene {};
    instance(s,add_mesh(s,high),Transform {},Material {});
    let mesh = add_mesh(s,low);
    instance(s,mesh,Transform {},Material {});
    instance(s,mesh,at(v(2,0,0)),Material {});
    s.tangent_streams.push(TangentStream { mesh,0 });
    s.instances[1].tangent = 0;
    s.tangents.resize(low.positions.len,float4 { 0,1,0,-1 });
    var out = normal_bake::Result {};
    let id,err = normal_bake::bake(s,out,0,1,normal_bake::Settings { width:8,height:8 });
    assert(id == 0 && err == "" && out.stats.hits == 64);
    for p in out.pixels { assert(length(p-v(0.5,0.8,0.9)) < 0.00001); }

    let cfg = baker::Settings { width:8,height:8,channels:baker::Channels { normal:true } };
    let material = s.materials[s.instances[1].material];
    assert(baker::bake_with(s,1,cfg,material,repaint) == "");
    let bitmap = s.materials[s.instances[1].material].normal_texture;
    let color = texture::sample(s,bitmap,float2_0,float3_0);
    assert(length(color-v(0.8,0.5,0.9)) < 0.00001);
    let path = "build/tests/authored-bake.glb";
    assert(save_scene(s,path) == "");
    var copy = Scene {};
    assert(load_scene(copy,path) == "" && copy.meshes.len == 2 && copy.tangent_streams.len == 1);
    assert(copy.tangents == s.tangents && copy.instances[1].tangent == 0 && copy.instances[2].tangent == -1);

    // Every placement of a mesh must share a generated UV frame for
    // automatic tangent deltas. Don't displace an unrelated authored base.
    let delta = [rig::Delta { 0,v(0,0,0.1) }];
    let targets = [MorphTarget { "Corner",delta[..],0.5 }];
    let error,_ = save_morphs(s,path,mesh,targets,[],[],"Corner",true);
    assert(error == "automatic morph tangent deltas require generated base tangents");
    s.tangent_streams[0].mesh = 0;
    assert(save_scene(s,path) == "invalid instance tangent binding");
    s.tangent_streams[0].mesh = mesh;
    s.tangent_streams[0].first++;
    assert(save_scene(s,path) == "invalid tangent range");
    clear_scene(s);
    assert(s.tangents.len == 0 && s.tangent_streams.len == 0);
    print("Authored normal and channel bake frames passed");
}
