// Shared geometry conventions for the file readers and writers.
namespace asset;
import .variants;
import .shader;
import .decals;
import binary;
import os;

fn finite(x: f32) -> bool { (binary::bits_of_f32(x) & 0x7f800000) != 0x7f800000 }
fn finite(p: float3) -> bool { finite(p.x) && finite(p.y) && finite(p.z) }
fn fits_float(x: f64) -> bool {
    (binary::bits_of_f64(x) & 0x7fffffffffffffff) <= 0x47efffffe0000000
}

fn implicit_sampler() -> TextureSampler { TextureSampler { mag:-1,minify:-1 } }

// Labels participate in file identity without changing sampler state,
// texture filtering or the shared pixel span.
struct FileSampler { mode: TextureSampler, label: i32 = -1 }
fn hash(k: FileSampler) -> u64 { hash_combine(::hash(k.mode),::hash(k.label)) }

// glTF texture roles drive both the transfer curve and the JSON key.
enum MapSlot { BaseColor, Normal, MetallicRoughness, Emission, Clearcoat, CoatRoughness, Transmission, Occlusion,
               Anisotropy, SheenColor, SheenRoughness, Specular, SpecularColor, Thickness }
let MAP_SLOTS = [MapSlot.BaseColor, MapSlot.Normal, MapSlot.MetallicRoughness, MapSlot.Emission,
                 MapSlot.Clearcoat, MapSlot.CoatRoughness, MapSlot.Transmission, MapSlot.Occlusion,
                 MapSlot.Anisotropy, MapSlot.SheenColor, MapSlot.SheenRoughness,
                 MapSlot.Specular, MapSlot.SpecularColor, MapSlot.Thickness];

fn color_map(slot: MapSlot) -> bool {
    slot == MapSlot.BaseColor || slot == MapSlot.Emission || slot == MapSlot.SheenColor || slot == MapSlot.SpecularColor
}

fn map_key(slot: MapSlot) -> const u8[:] {
    match slot {
        BaseColor => "baseColorTexture",
        Normal => "normalTexture",
        MetallicRoughness => "metallicRoughnessTexture",
        Emission => "emissiveTexture",
        Clearcoat => "clearcoatTexture",
        CoatRoughness => "clearcoatRoughnessTexture",
        Transmission => "transmissionTexture",
        Occlusion => "occlusionTexture",
        Anisotropy => "anisotropyTexture",
        SheenColor => "sheenColorTexture",
        SheenRoughness => "sheenRoughnessTexture",
        Specular => "specularTexture",
        SpecularColor => "specularColorTexture",
        Thickness => "thicknessTexture",
    }
}

fn map_texture(m: const Material&, slot: MapSlot) -> i32 {
    match slot {
        BaseColor => m.texture,
        Normal => m.normal_texture,
        MetallicRoughness => m.metallic_roughness_texture,
        Emission => m.emission_texture,
        Clearcoat => m.clearcoat_texture,
        CoatRoughness => m.coat_roughness_texture,
        Transmission => m.transmission_texture,
        Occlusion => m.occlusion_texture,
        Anisotropy => m.anisotropy_texture,
        SheenColor => m.sheen_color_texture,
        SheenRoughness => m.sheen_roughness_texture,
        Specular => m.specular_texture,
        SpecularColor => m.specular_color_texture,
        Thickness => m.thickness_texture,
    }
}

fn map_uv(m: const Material&, slot: MapSlot) -> u8 {
    match slot {
        BaseColor => m.uv_sets.base_color, Normal => m.uv_sets.normal,
        MetallicRoughness => m.uv_sets.metallic_roughness, Emission => m.uv_sets.emission,
        Clearcoat => m.uv_sets.clearcoat, CoatRoughness => m.uv_sets.coat_roughness,
        Transmission => m.uv_sets.transmission, Occlusion => m.uv_sets.occlusion,
        Anisotropy => m.uv_sets.anisotropy, SheenColor => m.uv_sets.sheen_color,
        SheenRoughness => m.uv_sets.sheen_roughness,
        Specular => m.uv_sets.specular,
        SpecularColor => m.uv_sets.specular_color,
        Thickness => m.uv_sets.thickness,
    }
}

fn has_maps(m: const Material&) -> bool {
    has_finish_maps(m) || m.normal_texture >= 0 || m.emission_texture >= 0
}

// A second normalization of an already unit f32 vector can move a
// component by one ulp. Keep the same bits at both file boundaries.
// Morph deltas must use exactly the same divisor as their base normal.
fn normal_divisor(n: float3) -> f32 {
    let len2 = length_sq(n);
    if abs(len2-1.0) < 1e-6 && max(abs(n.x),max(abs(n.y),abs(n.z))) <= 1.0 { return 1.0; }
    sqrt(len2)
}

fn file_normal(n: float3) -> float3 {
    let divisor = normal_divisor(n);
    if divisor > 0.0 && finite(divisor) { return n / divisor; }
    float3 { 0.0, 1.0, 0.0 }
}

fn file_rotation(q: floatq) -> floatq {
    // Keep unit f32 roundoff within four epsilons. Other readers can
    // compose the serialized values directly, accumulating scale down
    // a chain. A single dominant component can reach exactly +/-1.
    let peak = max(max(abs(q.x),abs(q.y)),max(abs(q.z),abs(q.w)));
    let len2 = length_sq(q);
    if len2 == 1.0 { return q; }
    let epsilon: f32 = 1.1920928955078125e-7;
    if abs(len2-1.0) < 4*epsilon && peak <= 1.0 {
        // A small component can survive in the file but not in the f32
        // sum of squares. Never infer the count from the rounded sum.
        var lanes = 0;
        for component in [q.x,q.y,q.z,q.w] { if component != 0 { lanes++; } }
        if lanes > 1 { return q; }
    }
    normalize(q)
}

fn largest_lane(q: f32[4]) -> i64 {
    var lane = 0;
    for i in 1..4 { if abs(q[i]) > abs(q[lane]) { lane = i; } }
    lane
}

// Readers can multiply the JSON rotations directly down the hierarchy.
// Encode a unit parent in double precision while keeping three f32 lanes
// exact. Normalizing all four again can walk a tiny lane by one ulp per
// reload. Solve for the largest component to minimize angular error.
fn parent_rotation(q: floatq) -> f64[4] {
    var a = [q.x,q.y,q.z,q.w];
    var lane = largest_lane(a);
    var out: f64[4] = [0;4];
    for pass in 2 {
        var sum: f64 = 0;
        for i in 4 {
            out[i] = a[i];
            if i != lane { sum += out[i]*out[i]; }
        }
        out[lane] = sign(out[lane])*sqrt(1.0-sum);
        // Near a tie, rounding can make another lane the largest.
        // Resolve with that lane so a second export uses the same one.
        a[lane] = out[lane] as f32;
        let next = largest_lane(a);
        if next == lane { break; }
        lane = next;
    }
    out
}

fn unit_normal(n: float3) -> float3 {
    let len2 = length_sq(n);
    if len2 > 0.0 && finite(len2) { return n / sqrt(len2); }
    return float3 { 0.0, 1.0, 0.0 };
}

// Morph deltas and joint transforms can move T out of the normal plane.
// Retain the supplied sign. Only a collapsed direction needs a fallback.
fn orthogonal_tangent(t: float3, n: float3, hand: f32) -> float4 {
    // Two crosses avoid subtracting nearly equal vectors when a
    // collapsing transform sends a tangent almost along its normal.
    var d = cross(cross(n,t),n);
    let len2 = length_sq(d);
    if !finite(len2) || len2 <= 1e-30 {
        let axis = if abs(n.x) < 0.9 { v(1,0,0) } else { v(0,1,0) };
        d = axis-n*dot(axis,n);
    }
    let dir = unit_normal(d);
    float4 { dir.x,dir.y,dir.z,hand }
}

fn valid_transform(t: Transform) -> bool {
    let q2 = length_sq(t.rotation);
    finite(t.translation) && finite(t.scale) && t.scale.x != 0.0 && t.scale.y != 0.0 &&
        t.scale.z != 0.0 && finite(q2) && abs(q2 - 1.0) < 0.0001
}

fn matrix(t: Transform) -> float4x4 {
    // Compose with a unit rotation. Even a small residual length error
    // in the stored local quaternion can accumulate scale down a chain.
    compose(t.translation, normalize(t.rotation), t.scale)
}

// Fill singular skinned normals by area averaging.
// A glTF primitive with no NORMAL attribute instead uses flat shading.
fn generate_normals(s: Scene&, range: MeshRange) {
    var sums: float3[>..] = [];
    sums.resize(range.vertex_count, float3_0);
    for f in s.faces[range.first_face..range.first_face + range.face_count] {
        let n = cross(s.positions[f.y] - s.positions[f.x], s.positions[f.z] - s.positions[f.x]);
        sums[f.x - range.first_vertex] += n;
        sums[f.y - range.first_vertex] += n;
        sums[f.z - range.first_vertex] += n;
    }
    for sum, i in sums {
        let j = range.first_vertex + i;
        if s.normals[j] == float3_0 { s.normals[j] = unit_normal(sum); }
    }
}

fn check_range(start: i64, size: i64, total: i64) -> bool {
    start >= 0 && start <= total && size > 0 && size <= total - start
}

// Mesh and Scene share a vertex layout. Only inspect the requested
// range so extracting one part never scans the rest of a large model.
fn check_mesh<Source>(s: const Source&, r: MeshRange) -> const u8[:] {
    if s.positions.len != s.normals.len || s.positions.len != s.uvs.len {
        return "each vertex needs a normal and a UV";
    }
    if !check_range(r.first_vertex, r.vertex_count, s.positions.len) ||
       !check_range(r.first_face, r.face_count, s.faces.len) {
        return "invalid mesh range";
    }
    if (r.has_uv1 || s.uvs1.len != 0) && s.uvs1.len != s.positions.len {
        return "TEXCOORD_1 needs one UV per vertex";
    }
    if (r.has_color || s.colors.len != 0) && s.colors.len != s.positions.len {
        return "COLOR_0 needs one color per vertex";
    }
    let end = r.first_vertex + r.vertex_count;
    for i in r.first_vertex..end {
        if r.has_color && !valid_color(s.colors[i]) { return "COLOR_0 values must be in [0,1]"; }
        if r.has_uv1 && (!finite(s.uvs1[i].x) || !finite(s.uvs1[i].y)) { return "non-finite TEXCOORD_1"; }
        if !finite(s.positions[i]) || !finite(s.normals[i]) ||
           !finite(s.uvs[i].x) || !finite(s.uvs[i].y) {
            return "non-finite vertex attribute";
        }
    }
    for f in s.faces[r.first_face..r.first_face + r.face_count] {
        if f.x < r.first_vertex || f.x >= end || f.y < r.first_vertex || f.y >= end ||
           f.z < r.first_vertex || f.z >= end { return "face index outside its mesh"; }
    }
    return "";
}

fn wear::check_layer(s: const Scene&, instance_id: i64, layer: const wear::Layer&) -> const u8[:] {
    if layer.owner != instance_id || layer.owner < 0 || layer.owner >= s.instances.len {
        return "wear layer belongs to a different instance";
    }
    let shape = s.instances[instance_id].mesh;
    if shape < 0 || shape >= s.meshes.len { return "invalid wear mesh"; }
    let mask .= layer.mask;
    if !(mask.amount >= 0 && mask.amount <= 1) || !asset::finite(mask.offset) { return "invalid wear amount or offset"; }
    if mask.texture < -1 || mask.texture >= s.textures.len || (mask.texture >= 0 && mask.vertex) {
        return "choose one wear mask source";
    }
    let second = s.meshes[shape].has_uv1;
    if mask.vertex && !s.meshes[shape].has_color { return "wear needs vertex colors for a vertex mask"; }
    if mask.uv_set > 1 || (mask.uv_set == 1 && !second) { return "missing wear mask UV set"; }
    for material in [layer.base,layer.exposed] {
        if material < 0 || material >= s.materials.len { return "unknown wear source material"; }
        let m .= s.materials[material];
        if m.projection.space != triplanar::Space.UV || m.wear_layer >= 0 || m.shader_id >= 0 || m.unlit_base { return "wear needs two ordinary lit materials"; }
        for slot in [asset::MapSlot.BaseColor,asset::MapSlot.MetallicRoughness] {
            if asset::map_texture(m,slot) < 0 { continue; }
            let set = asset::map_uv(m,slot);
            if set > 1 || (set == 1 && !second) { return "missing wear source UV set"; }
        }
    }
    ""
}

fn check_scene(s: const Scene&) -> const u8[:] {
    if s.instances.len == 0 { return "scene has no mesh instances"; }
    let projectors = decal::validate_stack(s);
    if projectors != "" { return projectors; }
    let programs = shader::validate(s);
    if programs.len > 0 { return programs; }
    let names = looks::validate(s);
    if names.len > 0 { return names; }
    // Compute UV requirements once per override, even when many instances
    // share the same glTF primitive.
    var uv1: i32[>..] = [];
    for entry in s.variant_maps {
        var need = if entry.next < 0 { -1 } else { uv1[entry.next] };
        let m .= s.materials[entry.material];
        for slot in MAP_SLOTS {
            if map_texture(m,slot) < 0 { continue; }
            let set = map_uv(m,slot);
            if set > 1 { return "invalid variant material UV set"; }
            if set == 1 { need = entry.material; }
        }
        uv1.push(need);
    }
    for binding in s.tangent_streams {
        if binding.mesh < 0 || binding.mesh >= s.meshes.len { return "invalid tangent mesh"; }
        if binding.generated_uv < -1 || binding.generated_uv > 1 ||
           (binding.generated_uv == 1 && !s.meshes[binding.mesh].has_uv1) { return "invalid tangent UV set"; }
        let count = s.meshes[binding.mesh].vertex_count;
        if !check_range(binding.first,count,s.tangents.len) { return "invalid tangent range"; }
        for t in s.tangents[binding.first..binding.first+count] {
            if !finite(xyz(t)) || abs(length_sq(xyz(t))-1) > 0.0001 || abs(t.w) != 1.0 {
                return "invalid tangent frame";
            }
        }
    }
    for item,primitive in s.instances {
        if item.frame_mesh < -1 || item.frame_mesh >= s.meshes.len { return "invalid frame source mesh"; }
        if item.tangent != -1 && (item.tangent < 0 || item.tangent >= s.tangent_streams.len ||
            s.tangent_streams[item.tangent].mesh != item.mesh) { return "invalid instance tangent binding"; }
        if item.mesh < 0 || item.mesh >= s.meshes.len ||
           item.material < 0 || item.material >= s.materials.len {
            return "invalid mesh or material index";
        }
        if !valid_transform(item.transform) { return "invalid instance transform"; }
        if item.frame_mesh >= 0 && s.meshes[item.mesh].vertex_count > 536870912/16 {
            return "glTF tangent storage exceeds 512 MiB";
        }
        let shader_id = s.materials[item.material].shader_id;
        if shader_id >= 0 && !s.meshes[item.mesh].has_uv1 &&
           (s.shader_programs[s.shader_bindings[shader_id].program].flags & shader::SECOND) != 0 {
            return missing_uv(item.material,primitive,1);
        }
        let layer = s.materials[item.material].wear_layer;
        if layer < -1 || layer >= s.wear_layers.len { return "invalid wear layer index"; }
        if layer >= 0 {
            let err = wear::check_layer(s,primitive,s.wear_layers[layer]);
            if err.len > 0 { return err; }
        }
        if item.mapping >= 0 && uv1[item.mapping] >= 0 && !s.meshes[item.mesh].has_uv1 {
            return missing_uv(uv1[item.mapping],primitive,1);
        }
        let original = looks::original(item);
        let m .= s.materials[original];
        if m.uv_sets != (UVSets {}) {
            for slot in MAP_SLOTS {
                let set = map_uv(m,slot);
                if map_texture(m,slot) >= 0 && (set > 1 || (set == 1 && !s.meshes[item.mesh].has_uv1)) {
                    return missing_uv(original,primitive,set);
                }
            }
        }
    }
    for r in s.meshes {
        let err = check_mesh(s,r);
        if err.len != 0 { return err; }
    }
    return "";
}

// Append transformed geometry. A mirror reverses front faces. The inverse
// transpose keeps normals perpendicular even under non-uniform scaling.
fn bake<Source>(dst: Mesh&, s: const Source&, r: MeshRange, m: float4x4, pending_flat: bool = false) -> const u8[:] {
    let linear = to3x3(m);
    let det = determinant(linear);
    if !finite(det) || det == 0.0 { return "singular mesh transform"; }
    let normal_matrix = transpose(inverse(linear));
    let base = dst.positions.len;
    let second = dst.uvs1.len;
    let painted = dst.colors.len;
    if r.has_color && painted == 0 { dst.colors.resize(base,float4_1); }
    if r.has_uv1 && second == 0 { dst.uvs1.resize(base,float2_0); }
    let offset = base - r.first_vertex;
    if base + r.vertex_count > 2147483647 { return "mesh exceeds the index limit"; }
    for i in r.first_vertex..r.first_vertex + r.vertex_count {
        let p = mul(linear, s.positions[i]) + xyz(m[3]);
        let n = mul(normal_matrix, s.normals[i]);
        if !finite(p) || !finite(n) {
            dst.positions.resize(base);
            dst.normals.resize(base);
            dst.uvs.resize(base);
            dst.uvs1.resize(second);
            dst.colors.resize(painted);
            return "non-finite transformed vertex";
        }
        dst.positions.push(p);
        dst.normals.push(if pending_flat { float3_0 } else { unit_normal(n) });
        dst.uvs.push(s.uvs[i]);
        if r.has_color { dst.colors.push(s.colors[i]); }
        else if painted != 0 { dst.colors.push(float4_1); }
        if r.has_uv1 { dst.uvs1.push(s.uvs1[i]); }
        else if second != 0 { dst.uvs1.push(float2_0); }
    }
    for i in r.first_face..r.first_face + r.face_count {
        let f = s.faces[i];
        let a = (f.x + offset) as i32;
        let b = (f.y + offset) as i32;
        let c = (f.z + offset) as i32;
        dst.faces.push(if det < 0.0 { int3 { a, c, b } } else { int3 { a, b, c } });
    }
    return "";
}

// Like the other file diagnostics this slice is borrowed. The next
// missing-UV diagnostic in the same process replaces its contents.
var uv_message: u8[128] = [0;128];
fn missing_uv(material: i64, primitive: i64, set: u8) -> const u8[:] {
    let line = str("material ",material," primitive ",primitive," missing TEXCOORD_",set as i64);
    uv_message[..line.len].move_from(line[..]);
    return uv_message[..line.len];
}
