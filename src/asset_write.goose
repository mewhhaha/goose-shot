namespace asset;
import .asset_variants;
import .asset_cameras;
import .asset_image_write;
import .asset_tangents;
import .asset_rig_write;
import .asset_scene_skin;
import .asset_morph_write;
import dictionary;
import base64;

// The GLB and embedded glTF writers share accessor and material generation.
let GLB_MAGIC: u32 = 0x46546c67;
let GLB_JSON: u32 = 0x4e4f534a;
let GLB_BIN: u32 = 0x004e4942;

fn align4(out: u8[>..]&, padding: u8) {
    while out.len % 4 != 0 { out.push(padding); }
}

fn write3(out: u8[>..]&, p: float3) {
    binary::write_f32le(out, p.x);
    binary::write_f32le(out, p.y);
    binary::write_f32le(out, p.z);
}

// Interleave attributes, use 16-bit indices when possible, and keep each
// view aligned. The maximum representable index is reserved by glTF.
fn geometry(s: const Scene&, bin: u8[>..]&, views: u8[>..]&, acc: u8[>..]&) -> bool {
    for r, k in s.meshes {
        let start = bin.len;
        let small = r.vertex_count <= 65535;
        let size = r.face_count * (if small { 6 } else { 12 });
        if start + 32 * r.vertex_count + size > 1500000000 { return false; }
        var lo = s.positions[r.first_vertex];
        var hi = lo;
        for i in r.first_vertex..r.first_vertex + r.vertex_count {
            let p = s.positions[i];
            lo = v(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z));
            hi = v(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z));
            write3(bin, p);
            write3(bin, file_normal(s.normals[i]));
            binary::write_f32le(bin, s.uvs[i].x);
            binary::write_f32le(bin, s.uvs[i].y);
        }
        let offset = bin.len;
        for f in s.faces[r.first_face..r.first_face + r.face_count] {
            for j in [f.x, f.y, f.z] {
                let idx = j - r.first_vertex;
                if small { binary::write_u16le(bin, idx as u16); }
                else { binary::write_u32le(bin, idx as u32); }
            }
        }
        align4(bin, 0);
        if k != 0 { views.push(','); acc.push(','); }
        format(views, "{\"buffer\":0,\"byteOffset\":", start, ",\"byteLength\":", offset - start,
               ",\"byteStride\":32,\"target\":34962},{\"buffer\":0,\"byteOffset\":", offset,
               ",\"byteLength\":", size, ",\"target\":34963}");
        let a = k * 2;
        format(acc, "{\"bufferView\":", a, ",\"componentType\":5126,\"count\":", r.vertex_count,
               ",\"type\":\"VEC3\",\"min\":[", lo.x, ",", lo.y, ",", lo.z, "],\"max\":[",
               hi.x, ",", hi.y, ",", hi.z, "]},");
        format(acc, "{\"bufferView\":", a, ",\"byteOffset\":12,\"componentType\":5126,\"count\":",
               r.vertex_count, ",\"type\":\"VEC3\"},");
        format(acc, "{\"bufferView\":", a, ",\"byteOffset\":24,\"componentType\":5126,\"count\":",
               r.vertex_count, ",\"type\":\"VEC2\"},");
        format(acc, "{\"bufferView\":", a + 1, ",\"componentType\":", if small { 5123 } else { 5125 },
               ",\"count\":", r.face_count * 3, ",\"type\":\"SCALAR\"}");
    }
    return true;
}

fn fraction(x: f32) -> bool { finite(x) && x >= 0.0 && x <= 1.0 }
fn valid_material(m: Material) -> bool {
    !(m.alpha_mask && m.alpha_blend) && valid_volume(m) && valid_specular(m) && valid_fibers(m) && fraction(m.subsurface) && finite(m.subsurface_radius) &&
    m.subsurface_radius.x >= 0 && m.subsurface_radius.y >= 0 && m.subsurface_radius.z >= 0 &&
    fraction(m.occlusion_strength) && fraction(m.alpha) && finite(m.alpha_cutoff) && m.alpha_cutoff >= 0.0 &&
    fraction(m.albedo.x) && fraction(m.albedo.y) && fraction(m.albedo.z) &&
    fraction(m.metallic) && fraction(m.roughness) && fraction(m.clearcoat) &&
    fraction(m.coat_roughness) && fraction(m.transmission) &&
    finite(m.ior) && m.ior >= 1.0 && finite(m.emission) &&
    m.emission.x >= 0.0 && m.emission.y >= 0.0 && m.emission.z >= 0.0
}

fn write_materials(out: u8[>..]&, s: const Scene&, indices: const ImageIndices[:], strengths: const f32[:]) -> bool {
    var transformed = false;
    var unlit = false;
    var lit = false;
    var brushed = false;
    var velvet = false;
    var reflectance = false;
    var volume = false;
    out.append(",\"materials\":[");
    for m, i in s.materials {
        if !valid_material(m) { return false; }
        if i != 0 { out.push(','); }
        out.push('{');
        let label = material_name(s,i);
        if label.len > 0 {
            out.append("\"name\":");
            json::format_string(out,label);
            out.push(',');
        }
        let wax = m.subsurface > 0 || m.subsurface_radius != float3_0;
        if wax || m.rough_transmission {
            out.append("\"extras\":{");
            if wax {
                let r = m.subsurface_radius;
                format(out,"\"gooseShotSubsurface\":{\"version\":1,\"weight\":",m.subsurface,
                       ",\"radius\":[",r.x,",",r.y,",",r.z,"]}");
            }
            if m.rough_transmission {
                if wax { out.push(','); }
                out.append("\"gooseShotRoughTransmission\":1");
            }
            out.append("},");
        }
        if m.double_sided { out.append("\"doubleSided\":true,"); }
        if m.alpha_blend { out.append("\"alphaMode\":\"BLEND\","); }
        if m.unlit_base {
            // COLOR_0 multiplies base color in glTF, never emissiveFactor.
            // Restore the original slot, including UV selection and coverage.
            let e = m.emission;
            if e.x > 1 || e.y > 1 || e.z > 1 { return false; }
            var base = m;
            base.texture = m.emission_texture;
            base.uv_sets.base_color = m.uv_sets.emission;
            format(out,"\"pbrMetallicRoughness\":{\"baseColorFactor\":[",e.x,",",e.y,",",e.z,",",m.alpha,"]");
            if !write_map(out,base,MapSlot.BaseColor,indices,transformed) { return false; }
            out.push('}');
            if m.alpha_mask { format(out,",\"alphaMode\":\"MASK\",\"alphaCutoff\":",m.alpha_cutoff); }
            out.append(",\"extensions\":{\"KHR_materials_unlit\":{}}}");
            unlit = true;
            continue;
        }
        lit = true;
        let c = m.albedo;
        let e = m.emission;
        let minimum = if strengths.len > 0 { strengths[i] } else { 1.0 };
        let strength = max(max(e.x,e.y),max(e.z,minimum));
        let color = e / strength;
        format(out, "\"pbrMetallicRoughness\":{\"baseColorFactor\":[", c.x, ",", c.y, ",", c.z,
               ",",m.alpha,"],\"roughnessFactor\":", m.roughness, ",\"metallicFactor\":", m.metallic);
        if !write_map(out, m, MapSlot.BaseColor, indices, transformed) ||
           !write_map(out, m, MapSlot.MetallicRoughness, indices, transformed) { return false; }
        out.push('}');
        if m.alpha_mask { format(out,",\"alphaMode\":\"MASK\",\"alphaCutoff\":",m.alpha_cutoff); }
        format(out, ",\"emissiveFactor\":[", color.x, ",", color.y, ",", color.z, "]");
        if !write_map(out, m, MapSlot.Occlusion, indices, transformed) ||
           !write_map(out, m, MapSlot.Normal, indices, transformed) ||
           !write_map(out, m, MapSlot.Emission, indices, transformed) { return false; }
        format(out, ",\"extensions\":{\"KHR_materials_ior\":{\"ior\":", m.ior,
               "},\"KHR_materials_transmission\":{\"transmissionFactor\":", m.transmission);
        if !write_map(out, m, MapSlot.Transmission, indices, transformed) { return false; }
        format(out, "},\"KHR_materials_clearcoat\":{\"clearcoatFactor\":", m.clearcoat,
               ",\"clearcoatRoughnessFactor\":", m.coat_roughness);
        if !write_map(out, m, MapSlot.Clearcoat, indices, transformed) ||
           !write_map(out, m, MapSlot.CoatRoughness, indices, transformed) { return false; }
        format(out, "},\"KHR_materials_emissive_strength\":{\"emissiveStrength\":", strength, "}");
        if m.thickness >= 0 {
            volume = true;
            let tint = m.attenuation_color;
            format(out,",\"KHR_materials_volume\":{\"thicknessFactor\":",m.thickness,
                   ",\"attenuationColor\":[",tint.x,",",tint.y,",",tint.z,"]");
            if m.attenuation_distance > 0 { format(out,",\"attenuationDistance\":",m.attenuation_distance); }
            if !write_map(out,m,MapSlot.Thickness,indices,transformed) { return false; }
            out.push('}');
        }
        if custom_specular(m) {
            reflectance = true;
            let tint = m.specular_color;
            format(out,",\"KHR_materials_specular\":{\"specularFactor\":",m.specular,
                   ",\"specularColorFactor\":[",tint.x,",",tint.y,",",tint.z,"]");
            if !write_map(out,m,MapSlot.Specular,indices,transformed) ||
               !write_map(out,m,MapSlot.SpecularColor,indices,transformed) { return false; }
            out.push('}');
        }
        if m.anisotropy > 0 || m.anisotropy_rotation != 0 || m.anisotropy_texture >= 0 {
            brushed = true;
            format(out,",\"KHR_materials_anisotropy\":{\"anisotropyStrength\":",m.anisotropy,
                   ",\"anisotropyRotation\":",m.anisotropy_rotation);
            if !write_map(out,m,MapSlot.Anisotropy,indices,transformed) { return false; }
            out.push('}');
        }
        if m.sheen_color != float3_0 || m.sheen_roughness > 0 || m.sheen_color_texture >= 0 || m.sheen_roughness_texture >= 0 {
            velvet = true;
            let f = m.sheen_color;
            format(out,",\"KHR_materials_sheen\":{\"sheenColorFactor\":[",f.x,",",f.y,",",f.z,
                   "],\"sheenRoughnessFactor\":",m.sheen_roughness);
            if !write_map(out,m,MapSlot.SheenColor,indices,transformed) ||
               !write_map(out,m,MapSlot.SheenRoughness,indices,transformed) { return false; }
            out.push('}');
        }
        out.append("}}");
    }
    out.append("],\"extensionsUsed\":[");
    if lit {
        out.append("\"KHR_materials_ior\",\"KHR_materials_transmission\",");
        out.append("\"KHR_materials_clearcoat\",\"KHR_materials_emissive_strength\"");
    }
    if unlit {
        if lit { out.push(','); }
        out.append("\"KHR_materials_unlit\"");
    }
    if reflectance { out.append(",\"KHR_materials_specular\""); }
    if volume { out.append(",\"KHR_materials_volume\""); }
    if brushed { out.append(",\"KHR_materials_anisotropy\""); }
    if velvet { out.append(",\"KHR_materials_sheen\""); }
    if strengths.len > 0 { out.append(",\"KHR_animation_pointer\""); }
    if s.variant_names.len > 0 { out.append(",\"KHR_materials_variants\""); }
    if s.punctual.len > 0 { out.append(",\"KHR_lights_punctual\""); }
    if transformed { out.append(",\"KHR_texture_transform\""); }
    out.push(']');
    return true;
}

// The importer gives each primitive a pickable instance. A static export
// can put them back on the owning node while all those synthetic leaves
// still have identity poses. Preserve edits to any one leaf as a node.
fn group_length(nodes: const SceneNode[:], first: const i64[:], owner: i64) -> i64 {
    let node .= nodes[owner];
    let length = node.primitive_count as i64;
    if length < 2 || length >= nodes.len-owner || node.instance_id >= 0 ||
       node.physics_root || node.camera >= 0 || node.light >= 0 || first[owner] != owner+1 { return 0; }
    for i in owner+1..owner+1+length {
        let part .= nodes[i];
        if part.parent != owner || part.instance_id < 0 || part.local != (Transform {}) ||
           part.name_len != 0 || part.extras_len != 0 || part.camera >= 0 ||
           part.light >= 0 || first[i] >= 0 { return 0; }
    }
    length
}

fn write_instances(out: u8[>..]&, s: const Scene&, tangents: const i64[:], sets: const i32[:], nodes: const SceneNode[:],
                   first_pair: i64, pairs: i64, shapes: Shapes, first_shape: i64, lightmap: const i64[:], colors: const i64[:], costs: ExportCosts&,
                   skins: const SceneSkins&, compact: bool) {
    // Link siblings in reverse order for a linear-time walk in scene order.
    var first: i64[>..] = [];
    var sibling: i64[>..] = [];
    first.resize(nodes.len,-1);
    sibling.resize(nodes.len,-1);
    for j in nodes.len {
        let i = nodes.len-1-j;
        let parent = nodes[i].parent;
        if parent >= 0 {
            sibling[i] = first[parent];
            first[parent] = i;
        }
    }
    var remap: i64[>..] = [];
    var hidden = 0;
    var index = 0;
    for &node,i in nodes {
        if i < hidden { remap.push(-1); continue; }
        let count = if compact { group_length(nodes,first,i) } else { 0 };
        remap.push(index);
        index++;
        if count > 0 {
            first[i] = sibling[i+count];
            hidden = i+count+1;
        }
    }
    var override: i64[>..] = [];
    if shapes.overrides.len > 0 {
        override.resize(nodes.len,-1);
        for &entry,i in shapes.overrides { override[entry.node] = i; }
    }
    // Independent bind_variant calls can produce identical override lists.
    // Intern each suffix once, using the validated backwards link order.
    var maps = dictionary<VariantMap,i32> {};
    var heads: i32[>..] = [];
    for entry,i in s.variant_maps {
        let next = if entry.next < 0 { -1 } else { heads[entry.next] };
        heads.push(maps.get_or_insert(VariantMap { entry.variant,entry.material,next },i as i32));
    }
    var variants = dictionary<LookKey,i64> {};
    var tails = dictionary<LookKey,i64> {};
    var meshes: u8[>..] = [];
    out.append(",\"scene\":0,\"scenes\":[{\"nodes\":[");
    var comma = false;
    for &n,i in nodes {
        if n.parent >= 0 { continue; }
        if comma { out.push(','); }
        format(out,remap[i]);
        comma = true;
    }
    out.append("]}],\"nodes\":[");
    for &n,i in nodes {
        if remap[i] < 0 { continue; }
        if remap[i] != 0 { out.push(','); }
        out.push('{');
        if n.name_len > 0 {
            out.append("\"name\":");
            let names = if i < s.nodes.len { s.node_text[..] } else { skins.names[..] };
            json::format_string(out,names[n.start..n.start+n.name_len]);
            out.push(',');
        }
        if n.camera >= 0 { format(out,"\"camera\":",n.camera,","); }
        if n.light >= 0 {
            format(out,"\"extensions\":{\"KHR_lights_punctual\":{\"light\":",n.light,"}},");
        }
        if n.extras_len > 0 {
            out.append("\"extras\":");
            out.append(node_extras(s,i));
            out.push(',');
        }
        if first[i] >= 0 {
            out.append("\"children\":[");
            var child = first[i];
            while child >= 0 {
                format(out,remap[child]);
                child = sibling[child];
                if child >= 0 { out.push(','); }
            }
            out.append("],");
        }
        let grouped = i+1 < remap.len && remap[i+1] == -1;
        if n.instance_id >= 0 || grouped {
            let start = if grouped { i+1 } else { i };
            let count = if grouped { n.primitive_count as i64 } else { 1 };
            if pairs > 0 { out.append("\"skin\":0,"); }
            if skins.palette.len > 0 {
                let mesh = export_instance(s,n).mesh;
                if skins.palette[mesh] >= 0 { format(out,"\"skin\":",skins.palette[mesh],","); }
            }
            if override.len > 0 && override[i] >= 0 {
                out.append("\"weights\":[");
                for w,k in shapes.overrides[override[i]].weights {
                    if k != 0 { out.push(','); }
                    format(out,w);
                }
                out.append("],");
            }
            // Intern ordered suffixes, so e.g. [A,B] and [A,C] stay
            // distinct while two placements of [A,B] still share a mesh.
            var tail = -1;
            var id = -1;
            let next = variants.count;
            for j in count {
                let item = export_instance(s,nodes[start+count-j-1]);
                let mapping = if item.mapping < 0 { -1 } else { heads[item.mapping] };
                let key = LookKey { item.mesh,item.material,mapping,item.tangent,tail };
                if j+1 == count { id = variants.get_or_insert(key,next); }
                else { tail = tails.get_or_insert(key,tails.count); }
            }
            if i < costs.node_meshes.len { costs.node_meshes[i] = id; }
            for j in count {
                let item = export_instance(s,nodes[start+j]);
                if costs.enabled {
                    costs.meshes[item.mesh].placements += 1;
                    if id == next { costs.meshes[item.mesh].primitives += 1; }
                }
                if id != next { continue; }
                if j == 0 {
                    if id != 0 { meshes.push(','); }
                    meshes.append("{\"primitives\":[");
                } else { meshes.push(','); }
                let a = (item.mesh as i64) * 4;
                format(meshes, "{\"attributes\":{\"POSITION\":", a, ",\"NORMAL\":", a + 1,
                       ",\"TEXCOORD_0\":", a + 2);
                if colors[item.mesh] >= 0 { format(meshes,",\"COLOR_0\":",colors[item.mesh]); }
                if lightmap[item.mesh] >= 0 { format(meshes,",\"TEXCOORD_1\":",lightmap[item.mesh]); }
                if skins.attributes.len > 0 && skins.attributes[item.mesh] >= 0 {
                    let joints = skins.attributes[item.mesh];
                    format(meshes,",\"JOINTS_0\":",joints,",\"WEIGHTS_0\":",joints+1);
                }
                for lane in pairs {
                    format(meshes,",\"JOINTS_",lane,"\":",first_pair+2*lane,
                           ",\"WEIGHTS_",lane,"\":",first_pair+2*lane+1);
                }
                let tangent = tangent_key(s,item,sets);
                if tangent >= 0 {
                    format(meshes, ",\"TANGENT\":", tangents[tangent]);
                }
                format(meshes, "},\"indices\":", a + 3, ",\"material\":", item.material);
                write_mappings(meshes,s,item.mapping);
                if item.mesh == shapes.mesh && shapes.targets.len > 0 {
                    shape_keys(meshes,first_shape,shapes);
                } else if j+1 == count { meshes.append("}]}"); }
                else { meshes.push('}'); }
            }
            format(out,"\"mesh\":",id,",");
        }
        let t = n.local.translation;
        let k = n.local.scale;
        format(out, "\"translation\":[", t.x, ",", t.y, ",", t.z, "],\"rotation\":[");
        write_rotation(out,n.local.rotation,first[i] >= 0);
        format(out, "],\"scale\":[", k.x, ",", k.y, ",", k.z, "]}");
    }
    out.append("],\"meshes\":[");
    out.append(meshes);
    out.push(']');
}

fn write_rotation(out: u8[>..]&, rotation: floatq, parent: bool) {
    let q = file_rotation(rotation);
    if !parent {
        format(out,q.x,",",q.y,",",q.z,",",q.w);
        return;
    }
    let a = parent_rotation(q);
    format(out,a[0],",",a[1],",",a[2],",",a[3]);
}

fn write_gltf(out: u8[>..]&, s: const Scene&, glb: bool) -> const u8[:] {
    return write_document(out, s, glb, TransformClip {});
}

fn write_animation(out: u8[>..]&, s: const Scene&, glb: bool,
                   times: const f32[:], poses: const Transform[:], name: const u8[:] = "",
                   materials: MaterialKeys = MaterialKeys {}) -> const u8[:] {
    if !events::valid_text(name) { return "invalid UTF-8 animation name"; }
    var targets: TransformTarget[>..] = [];
    let err = transform_targets(s,times,poses,targets,true,materials.targets.len > 0);
    if err.len != 0 { return err; }
    return write_document(out, s, glb, TransformClip { times,poses,targets[..],name,materials });
}

fn write_document(out: u8[>..]&, s: const Scene&, glb: bool, clip: TransformClip,
                  skin: SkinData = SkinData {}, actions: const ActionRange[:] = [],
                  curves: const CurveTrack[:] = [], shapes: Shapes = Shapes {}) -> const u8[:] {
    var costs = ExportCosts {};
    return encode_document(out,s,glb,clip,costs,skin,actions,curves,shapes);
}

fn encode_document(out: u8[>..]&, s: const Scene&, glb: bool, clip: TransformClip, costs: ExportCosts&,
                   skin: SkinData = SkinData {}, actions: const ActionRange[:] = [],
                   curves: const CurveTrack[:] = [], shapes: Shapes = Shapes {}, shader_fallback: bool = false,
                   decal_fallback: bool = false) -> const u8[:] {
    if !decal_fallback && s.decals.len > 0 { return "use decal::bake or --export-decals for live projectors"; }
    let optics = cutscene::check(s);
    if optics != "" { return optics; }
    var strengths: f32[>..] = [];
    let invalid = factor_plan(s,clip.times.len,clip.materials,strengths);
    if invalid.len > 0 { return invalid; }
    var nodes: SceneNode[>..] = [];
    let issue = node_table(s,nodes);
    for item in s.instances {
        if s.materials[looks::original(item)].projection.space != triplanar::Space.UV {
            return "call triplanar::bake on a UV atlas before exporting projected maps";
        }
        if !shader_fallback && s.materials[looks::original(item)].shader_id >= 0 { return "bake the shader or select its fallback before export"; }
        if s.materials[looks::original(item)].wear_layer >= 0 { return "call wear::bake before exporting a mixed surface"; }
    }
    if issue.len != 0 { return issue; }
    var bin: u8[>..] = [];
    var views: u8[>..] = [];
    var acc: u8[>..] = [];
    var bind = Scene {};
    var skins = SceneSkins {};
    let attached = s.attachments.len > 0 && (clip.times.len > 0 || curves.len > 0);
    if attached {
        if skin.inverse.len > 0 || shapes.targets.len > 0 {
            return "scene skins cannot be combined with a standalone rig or morph clip";
        }
        let err = bind_geometry(s,bind,skins,nodes,clip,curves);
        if err != "" { return err; }
    }
    let written = if attached { geometry(bind,bin,views,acc) } else { geometry(s,bin,views,acc) };
    if !written { return "glTF geometry exceeds the buffer limit"; }
    var text: u8[>..] = [];
    text.append("{\"asset\":{\"version\":\"2.0\",\"generator\":\"Goose Shot\"}");
    var tangents: i64[>..] = [];
    tangents.resize(s.meshes.len*2+s.tangent_streams.len, -1);
    var sets: i32[>..] = [];
    tangent_sets(s,sets);
    var first_view,tangent_issue = write_tangents(s,bind,bin,views,acc,tangents,nodes,sets);
    if tangent_issue != "" { return tangent_issue; }
    var lightmap: i64[>..] = [];
    lightmap.resize(s.meshes.len,-1);
    var colors: i64[>..] = [];
    colors.resize(s.meshes.len,-1);
    if !write_attributes(s,bin,views,acc,lightmap,colors,first_view) { return "glTF vertex attributes exceed buffer limit"; }
    let first_pair = first_view+3;
    var pairs = 0;
    if skin.inverse.len > 0 {
        if s.meshes.len != 1 || s.instances.len != 1 || s.positions.len != skin.count {
            return "a rig must bind a single mesh";
        }
        let problem = write_skin(text,bin,views,acc,skin,first_view);
        if problem.len != 0 { return problem; }
        pairs = skin.sets.len/skin.count;
    }
    if attached {
        let problem = write_scene_skins(text,bin,views,acc,s,nodes,skins,first_view);
        if problem != "" { return problem; }
    }
    let first_shape = first_view+2*s.meshes.len;
    if shapes.targets.len > 0 {
        let checked, _ = check_shapes(s,nodes,shapes);
        if checked.len > 0 { return checked; }
        var tangent: i64 = -1;
        if shapes.tangents {
            for &node in nodes {
                if node.instance_id < 0 { continue; }
                let item = export_instance(s,node);
                if item.mesh != shapes.mesh { continue; }
                let key = tangent_key(s,item,sets);
                if key >= 2*s.meshes.len {
                    return "automatic morph tangent deltas require generated base tangents";
                }
                if key < 0 || (tangent >= 0 && key != tangent) {
                    return "morph tangents need one shared tangent UV set on all mesh placements";
                }
                tangent = key;
            }
        }
        let failure = write_shapes(bin,views,acc,first_view,s,shapes,tangent%2 == 1);
        if failure != "" { return failure; }
    }
    if costs.enabled {
        for r,i in s.meshes {
            var stride = if lightmap[i] >= 0 { 40 } else { 32 };
            if colors[i] >= 0 { stride += 16; }
            if attached && skins.palette[i] >= 0 { stride += 24; }
            for role in 2 { if tangents[2*i+role] >= 0 { stride += 16; } }
            let bytes = stride*r.vertex_count + r.face_count*(if r.vertex_count <= 65535 { 6 } else { 12 });
            costs.meshes.push(MeshCost { bytes: bytes });
        }
        for stream,i in s.tangent_streams {
            if tangents[2*s.meshes.len+i] >= 0 {
                costs.meshes[stream.mesh].bytes += 16*s.meshes[stream.mesh].vertex_count;
            }
        }
    }
    write_cameras(text,s);
    // Skin joints, tracks and engine binding sidecars can refer to node IDs.
    let compact = clip.times.len == 0 && curves.len == 0 && actions.len == 0 && pairs == 0 &&
                  shapes.targets.len == 0 && costs.node_meshes.len == 0;
    write_instances(text,s,tangents,sets,nodes,first_pair,pairs,shapes,first_shape,lightmap,colors,costs,skins,compact);
    if curves.len != 0 {
        if !write_curves(text,bin,views,acc,curves,clip.name,s.meshes.len,first_view,shapes.targets.len,skins.mirror) {
            return "glTF curves exceed the buffer limit";
        }
    } else if actions.len != 0 {
        let problem = write_actions(text,bin,views,acc,s,clip,actions,first_view,skins.mirror);
        if problem.len != 0 { return problem; }
    } else if clip.targets.len != 0 || clip.materials.targets.len != 0 {
        text.append(",\"animations\":[{");
        if !write_tracks(text,bin,views,acc,s,clip,first_view,-1,strengths,skins.mirror) {
            return "glTF animation exceeds the buffer limit";
        }
        text.append("}]");
    }
    var indices: ImageIndices[>..] = [];
    indices.resize(s.textures.len, ImageIndices {});
    let maps = write_images(text, s, bin, views, indices, first_view,costs);
    if maps.len != 0 { return maps; }
    if !write_materials(text,s,indices,strengths) { return "invalid glTF material factors or UV transform"; }
    text.append(",\"bufferViews\":[");
    text.append(views);
    text.append("],\"accessors\":[");
    text.append(acc);
    format(text, "],\"buffers\":[{\"byteLength\":", bin.len);
    if !glb {
        out.append(text);
        out.append(",\"uri\":\"data:application/octet-stream;base64,");
        base64::encode(out, bin);
        out.append("\"}]}\n");
        return "";
    }
    text.append("}]}");
    align4(text, ' ');
    let size = 28 + text.len + bin.len;
    if size > 2147483647 { return "GLB exceeds the file size limit"; }
    binary::write_u32le(out, GLB_MAGIC);
    binary::write_u32le(out, 2);
    binary::write_u32le(out, size as u32);
    binary::write_u32le(out, text.len as u32);
    binary::write_u32le(out, GLB_JSON);
    out.append(text);
    binary::write_u32le(out, bin.len as u32);
    binary::write_u32le(out, GLB_BIN);
    out.append(bin);
    return "";
}
