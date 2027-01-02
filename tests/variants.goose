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

// A direction map without a normal map needs an explicit tangent in
// glTF. A variant on another chart cannot share a generated stream.
fn brush_variants() {
    var s = Scene {};
    var m = Mesh {};
    panel(m);
    for uv in m.uvs { m.uvs1.push(float2 { uv.y,1-uv.x }); }
    let id = add_mesh(s,m);
    let image,issue = texture_linear(s,1,1,[v(0.8,0.5,0.9)]);
    assert(issue == "");
    let base = add_material(s,Material { anisotropy:0.8,anisotropy_texture:image });
    let other = add_material(s,Material { normal_texture:image });
    instance(s,id,Transform {},base);
    assert(asset::finish_frames(s,[]) == "");
    assert(s.instances[0].tangent >= 0);
    assert(add_variant(s,"Ridges") == "" && bind_variant(s,0,"Ridges",other) == "");
    let error = "anisotropy texture requires authored tangents or one shared UV chart across variants";
    for path in ["build/brush-variants.glb","build/brush-variants.gltf"] {
        s.materials[other].uv_sets.normal = 0;
        assert(save_scene(s,path) == "");
        var saved: u8[>..] = [];
        assert(read_file(path,saved));
        var copy = Scene {};
        assert(load_scene(copy,path) == "" && copy.instances[0].tangent >= 0);
        s.materials[other].uv_sets.normal = 1;
        assert(save_scene(s,path) == error);
        assert(select_variant(s,"Ridges") == "");
        assert(save_scene(s,path) == error && s.instances[0].material == other);
        assert(select_variant(s,"") == "");
        var kept: u8[>..] = [];
        assert(read_file(path,kept) && kept == saved);
    }

    // The test follows the exported maps, including zero strength and
    // procedural maps which are omitted from the document.
    let path = "build/brush-alternative.glb";
    let pattern = pattern_texture(s,Pattern { kind:PatternKind.Checker });
    s.materials[base].anisotropy = 0;
    s.materials[base].normal_texture = pattern;
    assert(save_scene(s,path) == error);
    s.materials[base].normal_texture = image;
    assert(save_scene(s,path) == "");
    s.materials[base].normal_texture = -1;
    s.materials[base].anisotropy = 0.8;
    s.materials[base].anisotropy_texture = pattern;
    assert(save_scene(s,path) == "");
    s.materials[base].anisotropy_texture = image;
    // Unlit export carries only the base color. A dormant direction
    // map on that material imposes no tangent requirement.
    let lit = s.materials[base];
    s.materials[base] = Material { albedo:float3_0,emission:v(0.7,0.2,0.1),ior:1,unlit_base:true,
                                   anisotropy:0.8,anisotropy_texture:image };
    assert(save_scene(s,path) == "");
    var flat = Scene {};
    assert(load_scene(flat,path) == "");
    let default_material = flat.materials[flat.instances[0].material];
    assert(default_material.unlit_base && default_material.anisotropy_texture == -1);
    let active = s.materials[other];
    s.materials[other] = s.materials[base];
    s.materials[other].uv_sets.anisotropy = 1;
    s.materials[base] = lit;
    // Inert slots on an override must not prevent generating the
    // default's tangent stream.
    for unlit in [true,false] {
        if !unlit {
            s.materials[other].unlit_base = false;
            s.materials[other].anisotropy_texture = pattern;
            s.materials[other].anisotropy = 0;
        }
        assert(save_scene(s,path) == "");
        var fallback = Scene {};
        assert(load_scene(fallback,path) == "" && fallback.instances[0].tangent >= 0);
    }
    s.materials[other] = active;
    s.tangent_streams.push(TangentStream { id,s.tangents.len });
    s.instances[0].tangent = (s.tangent_streams.len-1) as i32;
    s.tangents.resize(s.tangents.len+m.positions.len,float4 { 0,1,0,-1 });
    assert(save_scene(s,path) == "");
    var copy = Scene {};
    assert(load_scene(copy,path) == "" && copy.tangents.len == m.positions.len);
    for t in copy.tangents { assert(t == float4 { 0,1,0,-1 }); }
    assert(copy.materials[copy.instances[0].material].anisotropy_texture >= 0);
    assert(select_variant(copy,"Ridges") == "");
    assert(copy.materials[copy.instances[0].material].uv_sets.normal == 1);
}

fn main() {
    brush_variants();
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
