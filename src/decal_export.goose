// A portable fallback GLB and one self-contained image/placement file.
// Resolve instances through the same node table and primitive interning
// used by the GLB writer. GLB mesh indices can differ from scene IDs.
namespace decal;
import .decal_bake;
import .file_info;
import .inspect;
import base64;
import os;

fn triple(out: u8[>..]&, p: float3) { format(out,"[",p.x,",",p.y,",",p.z,"]"); }

fn mark_data(out: u8[>..]&, p: const Projector&) {
    format(out,"{\"id\":",p.id,",\"order\":",p.order,",\"center\":");
    triple(out,p.center);
    out.append(",\"outward\":");
    triple(out,p.outward);
    out.append(",\"up\":");
    triple(out,p.up);
    let channel = match p.channel { Red => 0,Green => 1,Blue => 2,Alpha => 3 };
    format(out,",\"size\":[",p.size.x,",",p.size.y,"],\"behind\":",p.behind,",\"ahead\":",p.ahead,
           ",\"cutoff_deg\":",p.cutoff_deg,",\"edge\":",p.edge,",\"opacity\":",p.opacity,
           ",\"mask\":",p.mask,",\"channel\":",channel,",\"paint\":{\"color\":");
    let a .= p.paint;
    triple(out,a.color);
    format(out,",\"color_mix\":",a.color_mix,",\"color_map\":",a.color_map,",\"roughness\":",a.roughness,
           ",\"roughness_mix\":",a.roughness_mix,",\"metallic\":",a.metallic,
           ",\"metallic_mix\":",a.metallic_mix,",\"normal\":");
    triple(out,a.normal);
    format(out,",\"normal_mix\":",a.normal_mix,",\"normal_map\":",a.normal_map,",\"emission\":");
    triple(out,a.emission);
    format(out,",\"emission_mix\":",a.emission_mix,"}}");
}

// The projector description is engine-neutral. The small Godot adapter
// checks this field before it would replace an unsupported GLB material.
fn limit(s: const Scene&, item: Instance, m: const Material&) -> const u8[:] {
    if item.mapping >= 0 { return "material variants"; }
    if s.meshes[item.mesh].has_color { return "vertex color"; }
    if m.uv_scale != float2_1 || m.uv_offset != float2_0 || m.uv_rotation != 0 ||
        m.uv_sets != (UVSets {}) { return "transformed or secondary UVs"; }
    if m.normal_texture >= 0 { return "base normal maps"; }
    if m.alpha_mask || m.alpha_blend || m.alpha != 1 { return "alpha"; }
    if m.occlusion_texture >= 0 { return "ambient occlusion"; }
    if m.clearcoat > 0 || m.transmission > 0 || m.thickness >= 0 || has_layer_maps(m) || custom_specular(m) { return "material layers"; }
    if m.sheen_color != float3_0 || m.anisotropy > 0 || m.subsurface > 0 { return "fiber or subsurface response"; }
    if m.ior != 1.5 { return "custom IOR"; }
    ""
}

fn record(out: u8[>..]&, used: bool[:], s: const Scene&, node: i64, mesh: i64, receiver: i32, start: i64) {
    let item = s.instances[receiver];
    let m .= s.materials[item.material];
    format(out,"{\"instance\":",receiver,",\"node\":",node,",\"mesh\":",mesh,",\"material\":",item.material,
           ",\"unsupported_godot\":\"",limit(s,item,m),"\",\"base\":{\"color\":");
    triple(out,m.albedo);
    format(out,",\"roughness\":",m.roughness,",\"metallic\":",m.metallic,",\"emission\":");
    triple(out,m.emission);
    format(out,",\"color_map\":",m.texture,",\"orm_map\":",m.metallic_roughness_texture,
           ",\"emission_map\":",m.emission_texture,"},\"stack\":[");
    for id in [m.texture,m.metallic_roughness_texture,m.emission_texture] { if id >= 0 { used[id] = true; } }
    for &p,i in s.decals[start..] {
        if p.receiver != receiver { break; }
        if i > 0 { out.push(','); }
        mark_data(out,p);
        for id in [p.mask,p.paint.color_map,p.paint.normal_map] { if id >= 0 { used[id] = true; } }
    }
    out.append("]}");
}

fn images(out: u8[>..]&, s: const Scene&, used: const bool[:]) -> const u8[:] {
    var table = [GradeStep { 0.0,0 };2048];
    grade_table(Curve.Linear,table);
    var png: u8[>..] = [];
    var first_image = true;
    for enabled,i in used {
        if !enabled { continue; }
        match s.textures[i] {
            Image img => {
                let pixels = image_pixels(s,i);
                for texel in pixels[img.first..img.first+img.width*img.height] {
                    if peak(texel) > 1 { return "decal PNG exceeds linear [0,1] range"; }
                }
                png.clear();
                let err = asset::write_image(png,s,asset::ImageUse { i as i32,false },table);
                if err != "" { return err; }
                if !first_image { out.push(','); }
                first_image = false;
                format(out,"{\"id\":",i,",\"width\":",img.width,",\"height\":",img.height,",\"png\":\"");
                base64::encode(out,png);
                out.append("\"}");
            },
            Procedural _ => { return "bake procedural textures before exporting editable decals"; },
        }
    }
    ""
}

fn save(s: const Scene&, prefix: const u8[:]) -> const u8[:] {
    if prefix.len == 0 { return "missing decal bundle prefix"; }
    if s.decals.len == 0 { return "no live decals to export"; }
    let model_path = str(prefix,".glb");
    let meta_path = str(prefix,".decals.json");
    if !regular_or_missing(model_path) || !regular_or_missing(meta_path) {
        return "decal model and sidecar paths must name regular files";
    }
    let scene = validate(s);
    if scene != "" { return scene; }
    var nodes: SceneNode[>..] = [];
    let invalid = asset::node_table(s,nodes);
    if invalid != "" { return invalid; }
    var model: u8[>..] = [];
    var costs = asset::ExportCosts {};
    costs.node_meshes.resize(nodes.len,-1);
    let issue = asset::encode_document(model,s,true,asset::TransformClip {},costs,asset::SkinData {},[],[],asset::Shapes {},false,true);
    if issue != "" { return issue; }
    var used: bool[>..] = [];
    used.resize(s.textures.len,false);
    var meta: u8[>..] = [];
    meta.append("{\"format\":\"goose-shot.decals\",\"version\":1,\"space\":\"instance-local\",");
    meta.append("\"uv\":\"top-left, clamp\",\"transfer\":\"linear\",\"receivers\":[");
    var count = 0;
    for &node,i in nodes {
        let id = node.instance_id as i32;
        if id < 0 { continue; }
        let start = first(s,id);
        if start >= s.decals.len || s.decals[start].receiver != id { continue; }
        if node.source_mesh >= 0 { return "editable decals need unsheared local meshes"; }
        if s.instances[id].original >= 0 { return "reset variants before decal export"; }
        if count > 0 { meta.push(','); }
        record(meta,used,s,i,costs.node_meshes[i],id,start);
        count++;
    }
    meta.append("],\"images\":[");
    let problem = images(meta,s,used);
    if problem != "" { return problem; }
    meta.append("]}\n");
    if !write_file_atomic(model_path,model) || !write_file_atomic(meta_path,meta) {
        return "unable to write decal model or sidecar";
    }
    ""
}
