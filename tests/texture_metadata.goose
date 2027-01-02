import shot from "../src";

// Reusing one image under many file labels should only decode it once.
fn aliases() {
    var s = Scene {};
    let id,err = texture_rgb(s,1,1,[60,100,150]);
    assert(err == "" && id == 0);
    var mesh = Mesh {};
    box(mesh,float3_1);
    let shared = add_mesh(s,mesh);
    s.look_text.append("weave");
    s.map_labels.push(MapLabel { 0,5,0 });
    for i in 16 {
        if i > 0 { s.textures.push(Texture.Image { 0,1,1 }); }
        let label = str("copy ",i);
        s.map_labels.push(MapLabel { s.look_text.len,label.len,0 });
        s.look_text.append(label);
        s.texture_labels.push(TextureLabels { image:0,texture:(i+1) as i32 });
        instance(s,shared,at(v(2*i,0,0)),Material { texture:i as i32 });
    }
    let path = "build/map-aliases.glb";
    assert(save_scene(s,path) == "");
    var copy = Scene {};
    assert(load_scene(copy,path) == "");
    assert(copy.textures.len == 16 && copy.map_labels.len == 17 && copy.texels.len == 1);
    for &m,i in copy.materials {
        let labels = copy.texture_labels[m.texture];
        assert(labels.image == copy.texture_labels[0].image);
        let t = copy.map_labels[labels.texture];
        assert(copy.look_text[t.start..t.start+t.name_len] == str("copy ",i));
    }
}

fn verify(s: const Scene&, offset: i32) {
    let id = s.materials[0].texture;
    assert(id == offset && s.texture_labels.len == offset+1);
    if offset == 1 { assert(s.texture_labels[0] == (TextureLabels {})); }
    let labels = s.texture_labels[id];
    assert(s.map_labels.len == 3);
    let image = s.map_labels[labels.image];
    let tex = s.map_labels[labels.texture];
    let mode = s.map_labels[labels.sampler];
    assert(image.name_len == -1 && s.look_text[image.start..image.start+image.extras_len] == "{\"scale\":4}");
    assert(tex.extras_len == 0 && s.look_text[tex.start..tex.start+tex.name_len] == "rug");
    assert(mode.name_len == 0 && mode.extras_len == 0);
    assert(material_name(s,0) == "Cloth");
}

fn main() {
    aliases();
    var s = Scene {};
    let id,err = texture_rgb(s,1,1,[60,100,150]);
    assert(err == "" && id == 0);
    var mesh = Mesh {};
    box(mesh,float3_1);
    instance(s,add_mesh(s,mesh),Transform {},Material { texture:id });
    s.look_text.append("{\"scale\":4}rug");
    s.map_labels.push(MapLabel { 0,-1,11 });
    s.map_labels.push(MapLabel { 11,3,0 });
    s.map_labels.push(MapLabel { 14,0,0 });
    s.texture_labels.push(TextureLabels { 0,1,2 });
    assert(name_material(s,0,"Cloth") == "");
    let path = "build/named-map.glb";
    assert(save_scene(s,path) == "");
    var copy = Scene {};
    let sky,issue = texture_linear(copy,1,1,[float3_1]);
    assert(issue == "");
    copy.environment_texture = sky;
    for pass in 2 {
        assert(load_scene(copy,path) == "");
        verify(copy,1);
        assert(copy.textures.len == 2 && copy.texels.len == 2);
    }
    assert(save_animation(copy,path,[0.0,1.0],[Transform {},at(v(1,0,0))]) == "");
    clear_scene(copy);
    assert(copy.map_labels.len+copy.texture_labels.len+copy.look_text.len == 0);
    assert(load_scene_at(copy,path,0,0.5) == "");
    verify(copy,0);
    var pose = Scene {};
    assert(apply_model(pose,copy) == "" && check_animation_pose(copy,pose) == "");
    pose.texture_labels[0].texture = -1;
    assert(check_animation_pose(copy,pose) != "");

    // Neither malformed ranges nor a second JSON value can replace the
    // good file. All three labels can be edited by a caller.
    var before: u8[>..] = [];
    var after: u8[>..] = [];
    assert(read_file(path,before));
    s.map_labels[0].extras_len = 14;
    assert(save_scene(s,path) == "invalid glTF image metadata");
    s.map_labels[0].extras_len = 11;
    s.texture_labels[0].texture = 3;
    assert(save_scene(s,path) == "invalid glTF texture metadata");
    s.texture_labels[0].texture = 1;
    s.map_labels[2].start = -1;
    assert(save_scene(s,path) == "invalid glTF sampler metadata");
    s.map_labels[2].start = 14;
    s.look_text[11] = 255;
    assert(save_scene(s,path) == "invalid glTF texture metadata");
    assert(read_file(path,after) && before == after);
    print("Map metadata survived animation, repeated loads and panorama offsets. Invalid edits retained the file.");
}
