import shot from "../src";

fn verify(s: Scene&) {
    assert(s.instances.len == 3 && s.meshes.len == 1 && s.textures.len == 1);
    assert(material_name(s,0) == "Brass" && material_name(s,1) == "Émail");
    assert(material_name(s,2) == "" && material_name(s,-1) == "");
    assert(variant_name(s,0) == "Red 1" && variant_name(s,1) == "Blue \"2\"");
    assert(variant_name(s,2) == "");
    assert(select_variant(s,"") == "");
    for item in s.instances { assert(item.material == 0 && item.original == -1); }
    assert(select_variant(s,"Red 1") == "");
    assert(s.instances[0].material == 1 && s.instances[1].material == 0 && s.instances[2].material == 0);
    assert(select_variant(s,"Missing") == "unknown variant name");
    assert(s.instances[0].material == 1 && s.instances[1].material == 0);
    assert(select_variant(s,"Blue \"2\"") == "");
    assert(s.instances[0].material == 0 && s.instances[1].material == 2 && s.instances[2].material == 0);
}

fn main() {
    var s = Scene {};
    var mesh = Mesh {};
    box(mesh,float3_1);
    let id = add_mesh(s,mesh);
    let base = add_material(s,Material {});
    let map,err = texture_rgb(s,1,1,[128,128,255],false);
    assert(err == "");
    let red = add_material(s,Material { albedo:v(1,0,0),normal_texture:map });
    let blue = add_material(s,Material { albedo:v(0,0,1) });
    assert(name_material(s,base,"Brass") == "" && name_material(s,red,"Émail") == "");
    assert(name_material(s,3,"Missing") != "");
    for i in 3 { instance(s,id,at(v(2*i,0,0)),base); }
    assert(add_variant(s,"Red 1") == "");
    assert(add_variant(s,"Blue \"2\"") == "");
    assert(add_variant(s,"Red 1") == "duplicate variant name" && add_variant(s,"") != "");
    assert(bind_variant(s,0,"Red 1",red) == "");
    assert(bind_variant(s,1,"Blue \"2\"",blue) == "");
    assert(bind_variant(s,0,"Red 1",blue) == "duplicate primitive variant");
    assert(bind_variant(s,2,"Missing",blue) == "unknown variant name");
    assert(bind_variant(s,2,"Red 1",99) == "unknown variant material");
    assert(bind_variant(s,-1,"Red 1",blue) != "");
    verify(s);
    s.instances[0].material = -1;
    assert(select_variant(s,"Red 1") == "invalid mesh or material index");
    assert(s.instances[1].material == blue);
    s.instances[0].material = base;
    assert(save_scene(s,"build/variants-shared.gltf") == "");
    var copy = Scene {};
    assert(load_scene(copy,"build/variants-shared.gltf") == "");
    verify(copy);
    copy.variant_maps[0].material = -1;
    assert(validate(copy) == "unknown variant material");
    copy.variant_maps[0].material = red;
    copy.variant_maps[0].next = 0;
    assert(select_variant(copy,"Red 1") == "invalid variant list");
    clear_scene(copy);
    assert(copy.variant_names.len+copy.material_names.len+copy.variant_maps.len+copy.look_text.len == 0);
    // Separate placements with the same overrides can share one primitive.
    assert(bind_variant(s,2,"Red 1",red) == "");
    assert(bind_variant(s,2,"Blue \"2\"",blue) == "");
    for i in 3..35 {
        instance(s,id,at(v(2*i,0,0)),base);
        assert(bind_variant(s,i,"Red 1",red) == "");
        assert(bind_variant(s,i,"Blue \"2\"",blue) == "");
    }
    assert(save_scene(s,"build/variants-repeat.glb") == "");
    assert(load_scene(copy,"build/variants-repeat.glb") == "");
    assert(copy.instances.len == 35 && copy.meshes.len == 1 && copy.variant_maps.len == 4);
    assert(select_variant(copy,"Blue \"2\"") == "");
    for item,i in copy.instances { assert(item.material == (if i == 0 { base } else { blue })); }
    s.materials[base].normal_texture = map;
    s.materials[base].uv_sets.normal = 1;
    assert(select_variant(s,"Red 1") == "");
    assert(validate(s) == "material 0 primitive 0 missing TEXCOORD_1");
    s.materials[base].normal_texture = -1;
    s.materials[red].uv_sets.normal = 1;
    assert(validate(s) != "");
    print("shared mesh variants, default restoration, names and map validation passed");
}
