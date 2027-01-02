import shot from "../src";

let path = "build/character.gltf";
fn fixture(scale: const u8[:] = "1,1,1", mixed: bool = false, extra_parent: bool = false,
           stretch: bool = false) {
    var data: u8[>..] = [];
    for p in [v(2.25,1,0),v(3.25,1,0),v(2.25,2,0)] { asset::write3(data,p); }
    for i in 3 { asset::write3(data,v(0,0,1)); }
    for i in 3 { data.append([0,0,0,0]); }
    for i in 3 { for w in [1,0,0,0] { binary::write_f32le(data,w); } }
    for p in [v(-2.25,-1,0),v(-1,-1,0),v(-2,1,0),v(-1,1,0)] {
        let m = asset::matrix(at(p));
        data.append(bytes_of(m));
    }
    for t in [0,1] { binary::write_f32le(data,t); }
    for x in [0,1,0,0,3,0] { asset::write3(data,v(x,0,0)); }
    data.append(bytes_of([floatq_identity,spin(v(0,0,1),1.57079633)]));
    for i in 3 { asset::write3(data,v(0,0,0.4)); }
    for w in [0,1] { binary::write_f32le(data,w); }
    for p in [v(0.25,0,0),v(0.5,0,0)] { asset::write3(data,p); }
    for v0 in [0.0,0.0,1.0,0.0,0.0,1.0,0.125,0.25,0.875,0.25,0.125,0.75] {
        binary::write_f32le(data,v0 as f32);
    }
    for i in 3 {
        binary::write_f32le(data,0.125);
        binary::write_f32le(data,0.0625);
    }
    // A helper between the nonuniform parent and the turning wrist.
    for p in [v(1,1,1),v(-1,0.5,2)] { asset::write3(data,p); }
    for p in [float3_0,v(1,1,1),v(0,2,0),float3_0,v(1,2,1),float3_0] { asset::write3(data,p); }
    assert(data.len == 736 && write_file_atomic("build/character.bin",data));
    var text: u8[>..] = [];
    text.append("{\"asset\":{\"version\":\"2.0\"},\"buffers\":[{\"byteLength\":736,\"uri\":\"character.bin\"}],");
    let offset = [0,36,72,84,132,388,396,468,500,536,544,568,592,616,640,664,736];
    let components = [5126,5126,5121,5126,5126,5126,5126,5126,5126,5126,5126,5126,5126,5126,5126,5126];
    let types = ["VEC3","VEC3","VEC4","VEC4","MAT4","SCALAR","VEC3","VEC4","VEC3","SCALAR","VEC3","VEC2","VEC2","VEC2","VEC3","VEC3"];
    let counts = [3,3,3,3,4,2,6,2,3,2,2,3,3,3,2,6];
    text.append("\"bufferViews\":[");
    for i in offset.len-1 {
        if i > 0 { text.push(','); }
        format(text,"{\"buffer\":0,\"byteOffset\":",offset[i],",\"byteLength\":",offset[i+1]-offset[i],"}");
    }
    text.append("],\"accessors\":[");
    for kind,i in types {
        if i > 0 { text.push(','); }
        format(text,"{\"bufferView\":",i,",\"componentType\":",components[i],",\"count\":",counts[i],",\"type\":\"",kind,"\"");
        if i == 0 { text.append(",\"min\":[2.25,1,0],\"max\":[3.25,2,0]"); }
        if i == 5 { text.append(",\"min\":[0],\"max\":[1]"); }
        if i == 8 { text.append(",\"min\":[0,0,0.4],\"max\":[0,0,0.4]"); }
        text.push('}');
    }
    text.append("],\"materials\":[{\"pbrMetallicRoughness\":{\"baseColorFactor\":[0.4,0.5,0.6,0.75],\"roughnessFactor\":0.35,\"metallicFactor\":0.42},");
    text.append("\"alphaMode\":\"MASK\",\"alphaCutoff\":0.6,\"emissiveFactor\":[0.1,0.2,0.3]}],");
    text.append("\"meshes\":[{\"extras\":{\"targetNames\":[\"lift\"]},\"weights\":[0.25],\"primitives\":[");
    let single = "{\"attributes\":{\"POSITION\":0,\"NORMAL\":1,\"TEXCOORD_0\":11,\"JOINTS_0\":2,\"WEIGHTS_0\":3},\"targets\":[{\"POSITION\":8}]}";
    if mixed { text.append(single); text.push(','); }
    text.append("{\"material\":0,\"attributes\":{\"POSITION\":0,\"NORMAL\":1,");
    text.append("\"TEXCOORD_0\":11,\"TEXCOORD_1\":12,\"JOINTS_0\":2,\"WEIGHTS_0\":3},\"targets\":[{\"POSITION\":8,\"TEXCOORD_1\":13}]}");
    if mixed { text.push(','); text.append(single); }
    text.append("]}],");
    text.append("\"skins\":[{\"joints\":[1,2,5,3],\"skeleton\":0,\"inverseBindMatrices\":4},{\"joints\":[1,2,5,3]}],");
    text.append("\"scene\":0,\"scenes\":[{\"nodes\":[0,6,7]}],\"nodes\":[");
    format(text,"{\"name\":\"Rig\",\"children\":[2,3],\"translation\":[1,0,0],\"scale\":[",scale,"]},");
    text.append("{\"name\":\"Wrist\",\"translation\":[1,0,0]},");
    text.append("{\"name\":\"Left\",\"children\":[4],\"translation\":[0,1,0]},");
    text.append("{\"name\":\"Right\",\"children\":[5");
    if extra_parent { text.append(",1"); }
    text.append("],\"translation\":[0,-1,0]},");
    text.append("{\"name\":\"Spacer\",\"children\":[1],\"translation\":[0.25,0,0]},");
    text.append("{\"name\":\"Wrist\",\"translation\":[1,0,0]},");
    text.append("{\"mesh\":0,\"skin\":0},{\"mesh\":0,\"skin\":1}],\"animations\":[{\"name\":\"Reach\",\"samplers\":[");
    text.append("{\"input\":5,\"output\":6,\"interpolation\":\"CUBICSPLINE\"},{\"input\":5,\"output\":7},");
    text.append("{\"input\":5,\"output\":9,\"interpolation\":\"STEP\"},{\"input\":5,\"output\":10}],\"channels\":[");
    text.append("{\"sampler\":0,\"target\":{\"node\":0,\"path\":\"translation\"}},");
    text.append("{\"sampler\":1,\"target\":{\"node\":1,\"path\":\"rotation\"}},");
    text.append("{\"sampler\":2,\"target\":{\"node\":6,\"path\":\"weights\"}},");
    text.append("{\"sampler\":3,\"target\":{\"node\":4,\"path\":\"translation\"}}]}");
    if stretch {
        for mode in ["LINEAR","STEP","CUBICSPLINE"] {
            let out = if mode == "CUBICSPLINE" { 15 } else { 14 };
            format(text,",{\"samplers\":[{\"input\":5,\"output\":",out,",\"interpolation\":\"",mode,"\"}],");
            text.append("\"channels\":[{\"sampler\":0,\"target\":{\"node\":4,\"path\":\"scale\"}}]}");
        }
    }
    text.append("]}");
    assert(write_file_atomic(path,text));
}

fn ok(d: character::Diagnostic) {
    if d.message.len != 0 { print(d.message," mesh ",d.mesh," joint ",d.joint); }
    assert(d.message.len == 0);
}

fn near(a: float3,b: float3) { assert(distance(a,b) < 1e-5); }

fn compare(m: const Mesh&, reference: const Scene&, instance: i64) {
    let r = reference.meshes[reference.instances[instance].mesh];
    assert(r.vertex_count == m.positions.len && r.has_uv1 && m.uvs1.len == r.vertex_count);
    for p,i in m.positions {
        near(p,reference.positions[r.first_vertex+i]);
        near(m.normals[i],reference.normals[r.first_vertex+i]);
        assert(m.uvs[i] == reference.uvs[r.first_vertex+i]);
        assert(m.uvs1[i] == reference.uvs1[r.first_vertex+i]);
    }
}

fn check_edit() {
    fixture();
    var model = character::Model {};
    ok(character::load(model,path));
    assert(model.nodes.len == 6 && model.palette.len == 4 && model.parts.len == 1);
    let material = model.parts[0].material;
    near(material.albedo,v(0.4,0.5,0.6));
    near(material.emission,v(0.1,0.2,0.3));
    assert(material.roughness == 0.35 && material.metallic == 0.42);
    assert(material.alpha_mask && material.alpha == 0.75 && material.alpha_cutoff == 0.6);
    let controls = character::target_names(model);
    assert(controls.len == 1 && controls[0] == "lift");
    let left = character::find(model,"/Rig/Left/Spacer/Wrist");
    let right = character::find(model,"/Rig/Right/Wrist");
    assert(left >= 0 && right >= 0 && left != right && character::find(model,"Wrist") == -2);
    assert(character::find(model,"/Rig/Left/Wrist") == -1);
    assert(model.nodes[left].source == 1 && model.palette[0] == left);
    near(xyz(model.inverse_binds[0][3]),v(-2.25,-1,0));
    let helper = model.joints[left].parent;
    assert(model.nodes[helper].palette == -1);
    near(model.nodes[helper].local.translation,v(0.25,0,0));
    var a = rig::Skeleton {};
    var b = rig::Skeleton {};
    character::instantiate(a,model);
    character::instantiate(b,model);
    var raw = Mesh {};
    ok(character::bind_mesh(raw,model));
    var weights: rig::Weights[>..] = [];
    ok(character::native(weights,model));
    assert(weights.len == 3 && weights[0].links[0].joint == left);
    var rest = Mesh {};
    var live = Mesh {};
    ok(character::deform(rest,model,b));
    near(raw.positions[1],v(3.25,1,0));
    near(rest.positions[1],v(3.25,1,0.1));
    assert(raw.uvs1[0] == float2 { 0.125,0.25 } && raw.uvs1 == model.uvs1);
    assert(rest.uvs1[0] == float2 { 0.15625,0.265625 });
    a.joints[left].delta.rotation = spin(v(0,0,1),1.57079633);
    rig::evaluate(a);
    let tool = rig::place(a,left,at(v(1,0,0)));
    near(tool.translation,v(2.25,2,0));
    near(rig::place(a,right).translation,v(2,-1,0));
    ok(character::deform(live,model,a));
    near(live.positions[1],v(2.25,2,0.1));
    assert(b.joints[left].delta == rig::Pose {} && model.joints[left].delta == rig::Pose {});
    assert(model.positions == raw.positions);
    rig::reset(a);
    ok(character::deform(live,model,a));
    assert(live.positions == rest.positions && live.normals == rest.normals);
    let labels = character::names(model);
    assert(labels[left] == "Wrist" && labels[helper] == "Spacer");
    assert(model.clips.len == 1 && character::label(model,model.clips[0].name) == "Reach");
    assert(model.tracks.len == 4 && model.clips[0].duration == 1);
    assert(character::sample(a,model,0,1).message.len > 0);
    var expression: f32[1] = [0.25];
    var reference = Scene {};
    for t in [1.0,0.25,0.0,0.5,1.5,1.0] {
        ok(character::sample(a,model,0,t as f32,expression));
        assert(expression[0] == (if t < 1 { 0 } else { 1 }));
        ok(character::deform(live,model,a,0,expression));
        assert(load_scene_at(reference,path,0,t as f32).len == 0);
        compare(live,reference,0);
        if t == 0.25 { near(a.joints[0].world.translation,v(1.3125,0,0)); }
    }
    ok(character::deform(live,model,b));
    assert(live.positions == rest.positions);
}

fn check_selection() {
    fixture();
    var model = character::Model {};
    ok(character::load(model,path,1,7));
    assert(model.skin == 1 && model.parts[0].node == 7 && model.tracks.len == 3);
    var actor = rig::Skeleton {};
    character::instantiate(actor,model);
    var mesh = Mesh {};
    ok(character::sample(actor,model,0,0.5));
    ok(character::deform(mesh,model,actor));
    var reference = Scene {};
    assert(load_scene_at(reference,path,0,0.5).len == 0);
    compare(mesh,reference,1);
    var weights: rig::Weights[>..] = [];
    let converted = character::native(weights,model);
    assert(converted.message.len > 0 && converted.mesh == 0 && converted.joint == 1);
    assert(character::load(model,path,1,6).message.len > 0);
    assert(character::load(model,path,4).message.len > 0);
    assert(model.skin == 1 && model.parts[0].node == 7);
    fixture("2,2,2");
    ok(character::load(model,path,0,6));
    character::instantiate(actor,model);
    assert(model.nodes[0].world_scale == 2);
    var expression: f32[1] = [0];
    for t in [0.0,0.5,1.0] {
        ok(character::sample(actor,model,0,t as f32,expression));
        ok(character::deform(mesh,model,actor,0,expression));
        assert(load_scene_at(reference,path,0,t as f32).len == 0);
        compare(mesh,reference,0);
    }
    fixture("1,2,1");
    let unsupported = character::load(model,path);
    assert(unsupported.message.len > 0 && unsupported.mesh == 0 && unsupported.joint == 0);
    assert(model.nodes[0].world_scale == 2);
    assert(character::sample(actor,model,9,0).message.len > 0);
    assert(character::deform(mesh,model,actor,-1).message.len > 0);
    assert(character::load(model,"missing-character.glb").message.len > 0);
    fixture("1,1,1",false,true);
    assert(character::load(model,path).message == "invalid child or parent");
    assert(model.nodes[0].world_scale == 2);
    fixture("1,1,1",true);
    ok(character::load(model,path));
    character::instantiate(actor,model);
    assert(model.parts.len == 3 && model.uvs1.len == 9);
    for i in [0,1,2] {
        ok(character::bind_mesh(mesh,model,i));
        if i == 1 { assert(mesh.uvs1[0] == float2 { 0.125,0.25 }); }
        else { assert(mesh.uvs1.len == 0); }
        ok(character::deform(mesh,model,actor,i));
        if i == 1 { assert(mesh.uvs1[0] == float2 { 0.15625,0.265625 }); }
        else { assert(mesh.uvs1.len == 0); }
    }
    fixture();
}

fn check_affine() {
    var model = character::Model {};
    fixture("1,1,1",false,false,true);
    let problem = character::load(model,path);
    assert(problem.message.len > 0 && problem.joint == 4 && problem.clip == 1);
    fixture("1,2,1",false,false,true);
    ok(character::load_affine(model,path));
    assert(model.affine && model.clips.len == 4 && model.clips[3].duration == 1);
    let wrist = model.palette[0];
    let helper = model.joints[wrist].parent;
    var actor = rig::Skeleton {};
    character::instantiate(actor,model);
    var scales = character::rest_scales(model);
    var weights: f32[1] = [0];
    var mesh = Mesh {};
    var world: float4x4[>..] = [];
    var native: rig::Weights[>..] = [];
    assert(character::native(native,model).message.len > 0);
    assert(character::sample(actor,model,1,0.5).message.len > 0);
    assert(character::deform(mesh,model,actor).message.len > 0);
    assert(character::world_matrices(world,model,actor,scales[..1]).message.len > 0);

    var reference = Scene {};
    for c in [1,3,2,0] {
        for t in [1.0,0.25,0.0,0.75] {
            ok(character::sample(actor,model,c,t as f32,weights,scales[..]));
            ok(character::deform(mesh,model,actor,0,weights,scales[..]));
            assert(load_scene_at(reference,path,c,t as f32).len == 0);
            compare(mesh,reference,0);
        }
    }
    // A flattened axis is valid for a joint. It has no inverse to take.
    ok(character::sample(actor,model,1,0.5,weights,scales[..]));
    near(scales[helper],v(0,0.75,1.5));
    ok(character::deform(mesh,model,actor,0,weights,scales[..]));
    near(mesh.positions[1],mesh.positions[0]);
    ok(character::sample(actor,model,3,0.5,weights,scales[..]));
    near(scales[helper],v(1,1.75,1));
    ok(character::sample(actor,model,2,0.5,weights,scales[..]));
    near(scales[helper],v(1,1,1));

    // Edit the helper scale and turn its child. Check world-space prop
    // placement independently of the single-pose importer.
    scales[helper] = v(2,1.5,1);
    actor.joints[wrist].delta.rotation = spin(v(0,0,1),1.57079633);
    rig::evaluate(actor);
    ok(character::world_matrices(world,model,actor,scales[..]));
    near(xyz(world[wrist][3]),v(3.25,2,0));
    near(xyz(world[wrist][0]),v(0,3,0));
    ok(character::deform(mesh,model,actor,0,weights,scales[..]));
    near(mesh.positions[1],v(3.25,5,0.1));
    assert(character::sample(actor,model,0,0.5,[],scales[..]).message.len > 0);
    near(scales[helper],v(2,1.5,1));
    ok(character::sample(actor,model,0,0,weights,scales[..]));
    near(scales[helper],v(1,1,1));
    assert(character::load(model,path).message.len > 0 && model.affine);
    fixture();
    ok(character::load(model,path));
    assert(!model.affine && character::rest_scales(model).len == 0);
}

fn check_glb() {
    var s = rig::Skeleton {};
    var panel0 = Mesh {};
    panel(panel0);
    for uv in panel0.uvs { panel0.uvs1.push(uv*0.5); }
    var sets: rig::Weights[>..] = [];
    for k in 4 {
        var record = rig::Weights {};
        for i in 4 {
            let id = rig::joint(s,-1,float3_0);
            record.links.push(rig::Influence { id,1 });
        }
        for i in panel0.positions.len { sets.push(record); }
    }
    let names = ["A","B","C","D","E","F","G","H","I","J","K","L","M","N","O","P"];
    let file = "build/editable-16.glb";
    assert(save_rig_sets(file,panel0,Material {},s,sets[..],names).len == 0);
    var model = character::Model {};
    ok(character::load(model,file));
    assert(model.palette.len == 16 && model.bindings[0].count == 16);
    var actor = rig::Skeleton {};
    character::instantiate(actor,model);
    let id = character::find(model,"/Armature/P");
    assert(id >= 0);
    actor.joints[id].delta.translation = v(0,0,1.6);
    rig::evaluate(actor);
    var live = Mesh {};
    ok(character::deform(live,model,actor));
    for p,i in live.positions { near(p,panel0.positions[i]+v(0,0,0.1)); }
    assert(live.uvs1 == panel0.uvs1);
    var weights: rig::Weights[>..] = [];
    weights.push(rig::pair(0,1,0.5));
    let problem = character::native(weights,model);
    assert(problem.message.len > 0 && problem.mesh == 0 && problem.vertex == 0);
    assert(problem.joint == model.nodes[model.palette[4]].source);
    assert(weights.len == 1 && weights[0].links[1].joint == 1);
}

fn main() {
    check_selection();
    check_affine();
    check_glb();
    check_edit();
    print("editable character tests passed");
}
