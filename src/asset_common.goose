// Shared geometry conventions for the file readers and writers.
namespace asset;
import .types;
import binary;
import os;

fn finite(x: f32) -> bool { (binary::bits_of_f32(x) & 0x7f800000) != 0x7f800000 }
fn finite(p: float3) -> bool { finite(p.x) && finite(p.y) && finite(p.z) }
fn fits_float(x: f64) -> bool {
    (binary::bits_of_f64(x) & 0x7fffffffffffffff) <= 0x47efffffe0000000
}

// glTF texture roles drive both the transfer curve and the JSON key.
enum MapSlot { BaseColor, Normal, MetallicRoughness, Emission, Clearcoat, CoatRoughness, Transmission }
let MAP_SLOTS = [MapSlot.BaseColor, MapSlot.Normal, MapSlot.MetallicRoughness, MapSlot.Emission,
                 MapSlot.Clearcoat, MapSlot.CoatRoughness, MapSlot.Transmission];

fn color_map(slot: MapSlot) -> bool { slot == MapSlot.BaseColor || slot == MapSlot.Emission }

fn map_key(slot: MapSlot) -> const u8[:] {
    match slot {
        BaseColor => "baseColorTexture",
        Normal => "normalTexture",
        MetallicRoughness => "metallicRoughnessTexture",
        Emission => "emissiveTexture",
        Clearcoat => "clearcoatTexture",
        CoatRoughness => "clearcoatRoughnessTexture",
        Transmission => "transmissionTexture",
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
    }
}

fn has_maps(m: const Material&) -> bool {
    has_finish_maps(m) || m.normal_texture >= 0 || m.emission_texture >= 0
}

fn unit_normal(n: float3) -> float3 {
    let len2 = length_sq(n);
    if len2 > 0.0 && finite(len2) { return n / sqrt(len2); }
    return float3 { 0.0, 1.0, 0.0 };
}

fn valid_transform(t: Transform) -> bool {
    let q2 = length_sq(t.rotation);
    finite(t.translation) && finite(t.scale) && t.scale.x != 0.0 && t.scale.y != 0.0 &&
        t.scale.z != 0.0 && finite(q2) && abs(q2 - 1.0) < 0.0001
}

fn matrix(t: Transform) -> float4x4 {
    compose(t.translation, t.rotation, t.scale)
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
    let end = r.first_vertex + r.vertex_count;
    for i in r.first_vertex..end {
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

fn check_scene(s: const Scene&) -> const u8[:] {
    if s.instances.len == 0 { return "scene has no mesh instances"; }
    for item in s.instances {
        if item.mesh < 0 || item.mesh >= s.meshes.len ||
           item.material < 0 || item.material >= s.materials.len {
            return "invalid mesh or material index";
        }
        if !valid_transform(item.transform) { return "invalid instance transform"; }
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
    let offset = base - r.first_vertex;
    if base + r.vertex_count > 2147483647 { return "mesh exceeds the index limit"; }
    for i in r.first_vertex..r.first_vertex + r.vertex_count {
        let p = mul(linear, s.positions[i]) + xyz(m[3]);
        let n = mul(normal_matrix, s.normals[i]);
        if !finite(p) || !finite(n) {
            dst.positions.resize(base);
            dst.normals.resize(base);
            dst.uvs.resize(base);
            return "non-finite transformed vertex";
        }
        dst.positions.push(p);
        dst.normals.push(if pending_flat { float3_0 } else { unit_normal(n) });
        dst.uvs.push(s.uvs[i]);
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
