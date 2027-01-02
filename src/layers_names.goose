// OpenEXR Cryptomatte IDs are MurmurHash3_x86_32 of the UTF-8 name.
// The JSON manifest retains all 32 raw bits. The image has a finite,
// normalized float even when a raw exponent would be zero or 255.
namespace layers;
import .layers_types;
import .scene_nodes;
import .subjects;
import dictionary;
import binary;
import json;

inline fn mix_chunk(var k: u32) -> u32 {
    k *= 0xcc9e2d51;
    ((k << 15) | (k >> 17)) * 0x1b873593
}

fn name_hash(label: const u8[:]) -> u32 {
    var h: u32 = 0;
    let end = label.len/4*4;
    for i in end/4 {
        h ^= mix_chunk(binary::u32le(label,i*4));
        h = ((h << 13) | (h >> 19))*5 + 0xe6546b64;
    }
    var tail: u32 = 0;
    for byte,i in label[end..] { tail |= (byte as u32) << (8*i); }
    h ^= mix_chunk(tail) ^ (label.len as u32);
    h ^= h >> 16;
    h *= 0x85ebca6b;
    h ^= h >> 13;
    h *= 0xc2b2ae35;
    h ^ (h >> 16)
}

fn converted(bits: u32) -> u32 {
    let exponent = (bits >> 23) & 255;
    if exponent == 0 || exponent == 255 { return bits ^ 0x00800000; }
    bits
}

fn id(label: const u8[:]) -> f32 { binary::f32_of_bits(converted(name_hash(label))) }

root struct Names {
    ids: f32[>..] = [],
    index: dictionary<u32,LookName> = dictionary<u32,LookName> {},
    labels: u8[>..] = [],
}

fn register(names: Names&, manifest: u8[>..]&, label: const u8[:]) -> bool {
    let raw = name_hash(label);
    let bits = converted(raw);
    let entry = names.index.get_or_insert(bits,LookName { names.labels.len,label.len });
    if entry.offset == names.labels.len {
        if entry.offset != 0 { manifest.push(','); }
        json::format_string(manifest,label);
        manifest.append(":\"");
        format_uint(manifest,raw,16,8,'0');
        manifest.push('"');
        names.labels.append(label);
    } else if label != names.labels[entry.offset..entry.offset+entry.size] {
        return false;
    }
    names.ids.push(binary::f32_of_bits(bits));
    true
}

// Anonymous instances use a local mesh signature and pose. Never include
// global mesh or vertex indices. Cache shared topology across instances.
fn object_names(names: Names&, manifest: u8[>..]&, s: const Scene&, paths: bool = false) -> const u8[:] {
    var nodes: SceneNode[>..] = [];
    let problem = asset::node_table(s,nodes);
    if problem.len != 0 { return problem; }
    var nearest: i64[>..] = [];
    var owners: i64[>..] = [];
    owners.resize(s.instances.len,-1);
    for &node,i in nodes {
        var index = -1;
        if node.name_len > 0 { index = i; }
        else if node.parent >= 0 { index = nearest[node.parent]; }
        nearest.push(index);
        if node.instance_id >= 0 { owners[node.instance_id] = index; }
    }
    var meshes: u64[>..] = [];
    meshes.resize(s.meshes.len,0);
    manifest.push('{');
    for &item,i in s.instances {
        var ok = false;
        if owners[i] >= 0 {
            let name = node_name(s,owners[i]);
            if !events::valid_text(name) { return "invalid Cryptomatte object name"; }
            if paths {
                var path: u8[>..] = [];
                subject::path_for(path,s,owners[i]);
                ok = register(names,manifest,path);
            } else { ok = register(names,manifest,name); }
        } else {
            let key .= meshes[item.mesh];
            if key == 0 {
                let mesh .= s.meshes[item.mesh];
                let base = mesh.first_vertex;
                key = hash(bytes_of(s.positions[base..base+mesh.vertex_count]));
                for face in s.faces[mesh.first_face..mesh.first_face+mesh.face_count] {
                    key = hash_combine(key,hash(bytes_of([face.x-base,face.y-base,face.z-base])));
                }
            }
            var label: u8[..32] = [];
            label.append("Object_");
            format_uint(label,hash_combine(key,hash(bytes_of([item.transform]))),16,16,'0');
            ok = register(names,manifest,label);
        }
        if !ok { return "Cryptomatte object ID collision. Rename one of the nodes"; }
    }
    manifest.push('}');
    ""
}

fn texture_key(s: const Scene&, index: i64) -> u64 {
    match s.textures[index] {
        Procedural p => { return hash(bytes_of([p.pattern])); },
        Image p => {
            let n = p.width*p.height*(if p.alpha { 2 } else { 1 });
            let size = hash(bytes_of([p.width,p.height]));
            return hash_combine(size,hash(bytes_of(image_pixels(s,index)[p.first..p.first+n])));
        },
    }
}

// Use static material values and map contents for anonymous surfaces.
// Animated, procedural and layered looks should have an explicit name.
fn material_names(names: Names&, manifest: u8[>..]&, s: const Scene&) -> const u8[:] {
    var keys: u64[>..] = [];
    keys.resize(s.textures.len,0);
    manifest.push('{');
    for &m,i in s.materials {
        let name = material_name(s,i);
        var ok = false;
        if name.len != 0 {
            ok = register(names,manifest,name);
        } else {
            var key = hash(bytes_of([m.albedo,m.emission,m.sheen_color]));
            key = hash_combine(key,hash(bytes_of([m.roughness,m.metallic,m.ior,m.clearcoat,m.coat_roughness,
                m.transmission,m.uv_rotation,m.normal_scale,m.alpha,m.alpha_cutoff,m.occlusion_strength,
                m.anisotropy,m.anisotropy_rotation,m.sheen_roughness])));
            key = hash_combine(key,hash(bytes_of([m.uv_scale,m.uv_offset])));
            // Preserve IDs from before the optional specular and volume slots.
            key = hash_combine(key,hash(bytes_of([m.uv_sets])[..11]));
            if custom_specular(m) {
                let c = m.specular_color;
                key = hash_combine(key,hash(bytes_of([m.specular,c.x,c.y,c.z])));
                key = hash_combine(key,hash(bytes_of([m.uv_sets.specular,m.uv_sets.specular_color])));
            }
            if m.thickness >= 0 {
                let c = m.attenuation_color;
                key = hash_combine(key,hash(bytes_of([m.thickness,m.attenuation_distance,c.x,c.y,c.z])));
                key = hash_combine(key,hash(bytes_of([m.uv_sets.thickness])));
            }
            key = hash_combine(key,hash(bytes_of([m.alpha_mask,m.unlit_base])));
            if m.alpha_blend { key = hash_combine(key,hash("BLEND")); }
            if m.double_sided { key = hash_combine(key,hash("doubleSided")); }
            if m.rough_transmission { key = hash_combine(key,hash("gooseShotRoughTransmission")); }
            if m.subsurface != 0 || m.subsurface_radius != float3_0 {
                key = hash_combine(key,hash(bytes_of([m.subsurface,m.subsurface_radius.x,
                    m.subsurface_radius.y,m.subsurface_radius.z])));
            }
            let a .= m.projection;
            if a.space != triplanar::Space.UV {
                key = hash_combine(key,hash(bytes_of([a.space])));
                key = hash_combine(key,hash(bytes_of([a.tiles,a.sharpness,a.offset.x,a.offset.y,a.offset.z])));
                // Axis images are local texture indices. Hash their
                // contents so adding an unrelated image keeps IDs stable.
                for map in [a.x_color,a.y_color,a.z_color] {
                    if map < 0 { key = hash_combine(key,0); continue; }
                    if map >= keys.len { return "invalid Cryptomatte projection image"; }
                    if keys[map] == 0 { keys[map] = texture_key(s,map); }
                    key = hash_combine(key,keys[map]);
                }
            }
            for slot in asset::MAP_SLOTS {
                if (slot == asset::MapSlot.Specular || slot == asset::MapSlot.SpecularColor) && !custom_specular(m) { continue; }
                if slot == asset::MapSlot.Thickness && m.thickness < 0 { continue; }
                let map = asset::map_texture(m,slot);
                if map < 0 { key = hash_combine(key,0); continue; }
                if map >= keys.len { return "invalid Cryptomatte material texture"; }
                if keys[map] == 0 { keys[map] = texture_key(s,map); }
                key = hash_combine(key,keys[map]);
            }
            var label: u8[..32] = [];
            label.append("Material_");
            format_uint(label,key,16,16,'0');
            ok = register(names,manifest,label);
        }
        if !ok { return "Cryptomatte material ID collision. Rename one of the materials"; }
    }
    manifest.push('}');
    ""
}
