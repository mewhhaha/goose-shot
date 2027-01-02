import shot from "../src";

// The low panel has T = +Y, B = +X, N = +Z. This is intentionally
// independent of its UV axes. Both bakers must use the exported frame.
fn repaint(s: const Scene&, pt: baker::Point, var source: baker::Maps) -> baker::Maps {
    assert(length(source.normal-v(0.6,0,0.8)) < 0.00001);
    source.normal = v(0,0.6,0.8);
    source
}

fn direction(s: const Scene&) -> float3 {
    var w = World {};
    bake(w,s);
    let pt = surface(w,0,float3_0,v(0,0,-1),0.25,0.25);
    let m = s.materials[s.instances[0].material];
    let uv = if m.uv_sets.normal == 1 { pt.uv1 } else { pt.uv };
    mapped_normal(s,m,w,0,uv,pt.p,pt.n,v(0,0,1),pt.tangent)
}

// Changing the destination chart rotates a generated tangent from X to
// Y. The input normal stays in the first chart until the bake succeeds.
fn change_chart() {
    for mode in 2 {
        var s = Scene {};
        var mesh = Mesh {};
        panel(mesh);
        for uv in mesh.uvs { mesh.uvs1.push(float2 { uv.y,1-uv.x }); }
        let image,err = texture_linear(s,1,1,[v(0.8,0.5,0.9)]);
        assert(err == "");
        let model = add_mesh(s,mesh);
        instance(s,model,Transform {},Material { normal_texture:image });
        instance(s,model,at(v(2,0,0)),0);
        assert(asset::finish_frames(s,[]) == "");
        let original = s.instances[0];
        let expected = v(0.6,0,0.8);
        assert(distance(direction(s),expected) < 1e-6);
        if mode == 0 {
            let cfg = baker::Settings { width:8,height:8,uv_set:1,channels:baker::Channels { normal:true } };
            assert(baker::save(s,0,"build/missing-baker-directory/frame.glb",cfg) != "");
            assert(s.instances[0] == original && s.tangent_streams.len == 1 && s.tangents.len == 4);
            assert(baker::bake(s,0,cfg) == "");
        } else {
            for &n in mesh.normals { n = expected; }
            instance(s,add_mesh(s,mesh),Transform {},Material {});
            var out = normal_bake::Result {};
            let _,issue = normal_bake::bake(s,out,2,0,normal_bake::Settings { width:8,height:8,uv_set:1 });
            assert(issue == "");
        }
        assert(s.instances[1].tangent == original.tangent && s.instances[0].tangent != original.tangent);
        assert(distance(direction(s),expected) < 1e-6);
        let path = "build/tests/changed-chart.glb";
        assert(save_scene(s,path) == "");
        var loaded = Scene {};
        assert(load_scene(loaded,path) == "");
        assert(distance(direction(loaded),expected) < 0.006);
    }
}

// A tilted upper corner makes averaged and triangle-local frames
// different even on the first triangle. Both bakers must encode with
// the same basis as the writer, including when a variant keeps UV0.
fn mixed_charts() {
    for authored in [false,true] {
        for project in [false,true] {
            for mirror in [false,true] {
                var s = Scene {};
                var mesh = Mesh {};
                panel(mesh);
                for uv in mesh.uvs { mesh.uvs1.push(float2 { uv.y,1-uv.x }); }
                mesh.uvs1[3] = float2 { 0,0.4 };
                let image,err = texture_linear(s,1,1,[v(0.8,0.5,0.9)]);
                assert(err == "");
                let model = add_mesh(s,mesh);
                let xf = Transform { scale:v(if mirror { -1 } else { 1 },1,1) };
                instance(s,model,xf,Material { normal_texture:image });
                if authored {
                    s.tangent_streams.push(TangentStream { model,0 });
                    s.instances[0].tangent = 0;
                    s.tangents.resize(mesh.positions.len,float4 { 0,1,0,-1 });
                }
                assert(asset::finish_frames(s,[]) == "");
                let expected = direction(s);
                assert(add_variant(s,"Change") == "");
                assert(bind_variant(s,0,"Change",0) == "");
                if project {
                    for &n in mesh.normals { n = expected/xf.scale; }
                    instance(s,add_mesh(s,mesh),xf,Material {});
                    var out = normal_bake::Result {};
                    let _,issue = normal_bake::bake(s,out,1,0,normal_bake::Settings { width:64,height:64,uv_set:1 });
                    assert(issue == "");
                } else {
                    let cfg = baker::Settings { width:64,height:64,uv_set:1,channels:baker::Channels { normal:true } };
                    assert(baker::bake(s,0,cfg) == "");
                }
                assert(distance(direction(s),expected) < 1e-6);
                assert(select_variant(s,"Change") == "");
                assert(distance(direction(s),expected) < 1e-6);
                let path = "build/tests/mixed-charts.glb";
                assert(save_scene(s,path) == "");
                var loaded = Scene {};
                assert(load_scene(loaded,path) == "");
                assert((loaded.instances[0].tangent >= 0) == authored);
                // 8-bit storage has a half-step error per component.
                assert(distance(direction(loaded),expected) < 0.006);
                assert(select_variant(loaded,"Change") == "");
                assert(distance(direction(loaded),expected) < 0.006);
            }
        }
    }
}

fn edit_chart() {
    for edit_uv in [false,true] {
        var s = Scene {};
        var mesh = Mesh {};
        panel(mesh);
        for uv in mesh.uvs { mesh.uvs1.push(float2 { uv.y,1-uv.x }); }
        let image,err = texture_linear(s,1,1,[v(0.8,0.5,0.9)]);
        assert(err == "");
        instance(s,add_mesh(s,mesh),Transform {},Material { normal_texture:image });
        assert(asset::finish_frames(s,[]) == "");
        assert(distance(direction(s),v(0.6,0,0.8)) < 1e-6);
        if edit_uv { for &uv,i in s.uvs { uv = s.uvs1[i]; } }
        else { s.materials[0].uv_sets.normal = 1; }
        // The panel stores V downwards. Rotating U onto V selects -Y.
        let expected = v(0,-0.6,0.8);
        assert(distance(direction(s),expected) < 1e-6);
        let cfg = baker::Settings { width:8,height:8,channels:baker::Channels { normal:true } };
        assert(baker::bake(s,0,cfg) == "");
        assert(distance(direction(s),expected) < 1e-6);
        let path = "build/tests/edited-chart.glb";
        assert(save_scene(s,path) == "");
        var loaded = Scene {};
        assert(load_scene(loaded,path) == "");
        assert(distance(direction(loaded),expected) < 0.006);
    }
}

// An override after import can touch thousands of separate render meshes
// under one non-uniform parent. Resolve that hierarchy once per build.
fn shear_cache() {
    var s = Scene {};
    var mesh = Mesh {};
    panel(mesh);
    let model = add_mesh(s,mesh);
    let slot = add_material(s,Material {});
    let parent = Transform { scale:v(1.6,0.7,1) };
    add_node(s,-1,parent);
    var jobs: asset::ShearedPlacement[>..] = [];
    for i in 128 {
        let turn = Transform { translation:v(i,0,0),rotation:spin(v(0,0,1),0.1+0.006*i) };
        instance(s,model,Transform {},slot);
        let child = add_node(s,0,turn,"",i);
        s.nodes[child].source_mesh = model;
        jobs.push(asset::ShearedPlacement { i,mul(asset::matrix(parent),asset::matrix(turn)) });
    }
    assert(asset::finish_frames(s,jobs) == "");
    let image,err = texture_linear(s,1,1,[v(0.8,0.5,0.9)]);
    assert(err == "");
    s.materials[slot].normal_texture = image;
    var cache = asset::FrameCache {};
    for pass in 2 {
        for job,i in jobs {
            let t,issue = asset::current_frame(s,i,[],cache);
            assert(issue == "" && t.len == 4);
            let axis = normalize(mul(to3x3(job.world),v(1,0,0)));
            assert(distance(xyz(t[0]),axis) < 1e-6);
            assert(cache.owner[i] == i+1 && cache.world.len == jobs.len+1);
        }
        assert(cache.values.len == jobs.len*4);
    }
}

fn procedural_chart() {
    var s = Scene {};
    var mesh = Mesh {};
    panel(mesh);
    for uv in mesh.uvs { mesh.uvs1.push(float2 { uv.y,1-uv.x }); }
    instance(s,add_mesh(s,mesh),Transform {},Material { anisotropy:0.8 });
    assert(asset::finish_frames(s,[]) == "");
    let n = v(0.68,0.74,0.9);
    s.materials[0].normal_texture = pattern_texture(s,Pattern { kind:PatternKind.Checker,a:n,b:n });
    s.materials[0].uv_sets.normal = 1;
    let expected = v(-0.48,-0.36,0.8);
    assert(distance(direction(s),expected) < 1e-6);
    let cfg = baker::Settings { width:32,height:32,uv_set:1,channels:baker::Channels { normal:true } };
    assert(baker::bake(s,0,cfg) == "");
    assert(distance(direction(s),expected) < 1e-6);
}

fn main() {
    change_chart();
    mixed_charts();
    edit_chart();
    shear_cache();
    procedural_chart();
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
