namespace lod;
import .lod;
import .costs;
import .asset_images;

struct Source {
    name: const u8[:],          // ASCII file stem
    asset: const u8[:],         // source file or logical asset identifier
    mesh: i64,                  // zero-based mesh in the source
}

// The scene provides a palette indexed by the material IDs given to build.
// Place one draw per slot. The default transform preserves source-local space.
fn draw(scene: Scene&, chain: const Chain&, level: i64, transform: Transform = Transform {}) -> const u8[:] {
    if level < 0 || level >= chain.levels.len || chain.slots.len == 0 ||
       !asset::valid_transform(transform) { return "invalid LOD draw"; }
    for id in chain.slots {
        if id < 0 || id >= scene.materials.len { return "missing material for LOD draw"; }
    }
    var mesh = Mesh {};
    for id in chain.slots {
        let error = extract(mesh,chain,level,if chain.slots.len == 1 { -1 } else { id });
        if error != "" { return error; }
        instance(scene,add_mesh(scene,mesh),transform,id as i32);
    }
    return "";
}

fn valid_name(name: const u8[:]) -> bool {
    if name.len == 0 { return false; }
    for c in name {
        if !ascii::is_alpha(c) && !(c >= '0' && c <= '9') && c != '-' && c != '_' { return false; }
    }
    true
}

// Publish a manifest only after exporting all levels. Reuse the same
// immutable texture descriptors, texels and material slots for each GLB.
fn save(folder: const u8[:], source: Source, chain: const Chain&, palette: const Scene&,
        budget: cost::Check = cost::Check {}) -> const u8[:] {
    if folder.len == 0 || !valid_name(source.name) || source.mesh < 0 || chain.levels.len == 0 ||
       source.asset.len == 0 || !events::valid_text(source.asset) { return "invalid LOD source or folder"; }
    let path = str(folder,"/",source.name,".lod.json");
    if !regular_or_missing(path) || cost::overlap(path,source.asset) || cost::overlap(path,budget.budgets) {
        return "choose a separate LOD manifest path";
    }
    for i in chain.levels.len {
        let stem = str(folder,"/",source.name,"-LOD",i);
        if cost::overlap(str(stem,".glb"),source.asset) || cost::overlap(str(stem,".json"),source.asset) {
            return "LOD output would replace the source";
        }
    }
    var out: u8[>..] = [];
    out.append("{\"version\":1,\"source\":{\"asset\":");
    json::format_string(out,source.asset);
    format(out,",\"mesh\":",source.mesh,"},\"space\":\"source-local\",\"materials\":[");
    for id,i in chain.slots {
        if id < 0 || id >= palette.materials.len { return "missing LOD material"; }
        let m = palette.materials[id];
        if m.wear_layer >= 0 || m.shader_id >= 0 { return "bake layered or graph materials before saving LODs"; }
        if i > 0 { out.push(','); }
        format(out,id);
    }
    format(out,"],\"locked_vertices\":",chain.features.locked,",\"levels\":[");
    for item,i in chain.levels {
        var scene = Scene {};
        scene.materials.append(palette.materials);
        scene.material_names.append(palette.material_names);
        scene.look_text.append(palette.look_text);
        scene.map_labels.append(palette.map_labels);
        scene.texture_labels.append(palette.texture_labels);
        scene.file_images = palette.file_images;
        scene.textures.append(palette.textures);
        scene.texels.append(palette.texels);
        let problem = draw(scene,chain,i);
        if problem != "" { return problem; }
        let tag = str("LOD",i);
        let model = str(source.name,"-",tag,".glb");
        let costs = str(source.name,"-",tag,".json");
        let check = cost::Check { budget.profile,budget.budgets,tag,budget.strict };
        let err = cost::save(scene,str(folder,"/",model),str(folder,"/",costs),check);
        if err != "" { return err; }
        if i > 0 { out.push(','); }
        format(out,"{\"level\":\"",tag,"\",\"file\":\"",model,"\",\"report\":\"",costs,
               "\",\"budget\":",item.budget,",\"triangles\":",scene.faces.len,",\"vertices\":",scene.positions.len,
               ",\"reached\":",item.status == Status.Reached,",\"reason\":\"",reason(item.status),"\",",
               "\"rejected\":{\"topology\":",item.rejected.topology,",\"winding\":",item.rejected.winding,
               ",\"uv\":",item.rejected.uv,"}}");
    }
    out.append("]}\n");
    if !write_file_atomic(path,out) { return "unable to write LOD manifest"; }
    return "";
}
