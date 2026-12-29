namespace asset;
import .asset_images;

fn default_gltf_material() -> Material {
    Material { albedo: float3_1, roughness: 1.0, metallic: 1.0, coat_roughness: 0.0 }
}

fn read_materials(s: Scene&, root: json::Node&, path: const u8[:], views: const View[:],
                  with_maps: bool, uv_sets: i64[>..]&) -> const u8[:] {
    var images: ImageSource[>..] = [];
    var sources: i64[>..] = [];
    if with_maps {
        var image = array_first(json::member(root, "images"));
        while image {
            images.push(ImageSource { node: image });
            image .= image.next;
        }
        var texture = array_first(json::member(root, "textures"));
        while texture {
            let fallback = if object(json::member(texture, "extensions")) { -1 } else { -2 };
            sources.push(integer(json::member(texture, "source"), fallback));
            texture .= texture.next;
        }
    }
    var item = array_first(json::member(root, "materials"));
    while item {
        let pbr = json::member(item, "pbrMetallicRoughness");
        let extensions = json::member(item, "extensions");
        let coat = json::member(extensions, "KHR_materials_clearcoat");
        let transmission = json::member(extensions, "KHR_materials_transmission");
        let ior = json::member(extensions, "KHR_materials_ior");
        let emission = json::member(extensions, "KHR_materials_emissive_strength");
        var rgba: f32[4] = [1.0; 4];
        var rgb: f32[3] = [0.0; 3];
        let energy = scalar(json::member(emission, "emissiveStrength"), 1.0);
        if !object(item) || (pbr && !object(pbr)) || energy < 0.0 ||
           !numbers(json::member(pbr, "baseColorFactor"), rgba) ||
           !numbers(json::member(item, "emissiveFactor"), rgb) {
            return "invalid glTF material colors";
        }
        var m = Material {
            albedo: v(rgba[0], rgba[1], rgba[2]),
            roughness: scalar(json::member(pbr, "roughnessFactor"), 1.0),
            metallic: scalar(json::member(pbr, "metallicFactor"), 1.0),
            emission: v(rgb[0], rgb[1], rgb[2]) * energy,
            ior: scalar(json::member(ior, "ior"), 1.5),
            clearcoat: scalar(json::member(coat, "clearcoatFactor"), 0.0),
            coat_roughness: scalar(json::member(coat, "clearcoatRoughnessFactor"), 0.0),
            transmission: scalar(json::member(transmission, "transmissionFactor"), 0.0),
        };
        if !valid_material(m) { return "invalid glTF material factors"; }
        let info = json::member(pbr, "baseColorTexture");
        let coord = selected_uv(info);
        if coord < 0 { return "invalid glTF texture coordinate set"; }
        uv_sets.push(coord);
        if with_maps {
            let err = base_color_map(m, s, info, path, views, sources, images);
            if err.len != 0 { return err; }
        }
        s.materials.push(m);
        item .= item.next;
    }
    return "";
}

struct PrimitiveKey { p: i64, n: i64, uv: i64, indices: i64, mode: i64 }
fn hash(k: PrimitiveKey) -> u64 {
    let a = hash_combine(::hash(k.p), ::hash(k.n));
    let b = hash_combine(::hash(k.uv), ::hash(k.indices));
    hash_combine(hash_combine(a, b), ::hash(k.mode))
}

fn read_geometry(s: Scene&, key: PrimitiveKey, views: const View[:],
                 accessors: json::Node?[:]) -> const u8[:] {
    var sp: u8[>..] = [];
    var sn: u8[>..] = [];
    var st: u8[>..] = [];
    var si: u8[>..] = [];
    let p = stream(views, accessors, key.p, 3, sp);
    let n = stream(views, accessors, key.n, 3, sn);
    let uv = stream(views, accessors, key.uv, 2, st);
    let indices = stream(views, accessors, key.indices, 1, si);
    if p.count == 0 || (key.n != -1 && n.count != p.count) ||
       (key.uv != -1 && uv.count != p.count) || (key.indices != -1 && indices.count == 0) {
        return "invalid or unsupported glTF vertex or index accessor";
    }
    let count = if indices.count == 0 { p.count } else { indices.count };
    if count < 3 || (key.mode == 4 && count % 3 != 0) { return "invalid glTF triangle count"; }
    let v0 = s.positions.len;
    let f0 = s.faces.len;
    if p.count + v0 > 2147483647 { return "mesh exceeds the index limit"; }
    for i in p.count {
        let point = read3(p, i);
        let normal = if n.count == 0 { float3_0 } else { read3(n, i) };
        let tex = if uv.count == 0 { float2_0 } else { read_uv(uv, i) };
        if !finite(point) || !finite(normal) || !finite(tex.x) || !finite(tex.y) {
            return "non-finite glTF vertex attribute";
        }
        s.positions.push(point);
        s.normals.push(if n.count == 0 { float3_0 } else { unit_normal(normal) });
        s.uvs.push(tex);
    }
    var a: i32 = 0;
    var b: i32 = 0;
    for i in count {
        let idx = read_index(indices, i);
        if idx >= p.count { return "glTF triangle index out of bounds"; }
        let c = (v0 + idx) as i32;
        if key.mode == 4 {
            if i % 3 == 2 { s.faces.push(int3 { a, b, c }); }
        } else if i >= 2 {
            // Alternating strip triangles have reversed index order.
            let flip = key.mode == 5 && i % 2 == 1;
            s.faces.push(if flip { int3 { b, a, c } } else { int3 { a, b, c } });
        }
        if i == 0 || key.mode != 6 { a = if i == 0 { c } else { b }; }
        b = c;
    }
    let range = MeshRange { v0, p.count, f0, s.faces.len - f0 };
    if n.count == 0 { generate_normals(s, range); }
    s.meshes.push(range);
    return "";
}

struct Span { start: i64, end: i64 }
struct Primitive { mesh: i32, material: i32 }

fn uv_accessor(attributes: json::Node?, coord: i64) -> i64 {
    if coord == 0 { return integer(json::member(attributes, "TEXCOORD_0")); }
    var name: u8[>..] = [];
    format(name, "TEXCOORD_", coord);
    return integer(json::member(attributes, name));
}

fn read_primitives(s: Scene&, root: json::Node&, views: const View[:], uv_sets: const i64[:],
                   parts: Primitive[>..]&, meshes: Span[>..]&) -> const u8[:] {
    var accessors: json::Node?[>..] = [];
    var a = array_first(json::member(root, "accessors"));
    while a { accessors.push(a); a .= a.next; }
    var seen = dictionary<PrimitiveKey, i32> {};
    let default_id = s.materials.len;
    var mesh = array_first(json::member(root, "meshes"));
    while mesh {
        let first = parts.len;
        var item = array_first(json::member(mesh, "primitives"));
        while item {
            let attrs = json::member(item, "attributes");
            let mode = integer(json::member(item, "mode"), 4);
            if mode != 4 && mode != 5 && mode != 6 { return "glTF primitive must contain triangles"; }
            var material = integer(json::member(item, "material"));
            if material == -1 {
                if s.materials.len == default_id { s.materials.push(default_gltf_material()); }
                material = default_id;
            } else if material < 0 || material >= default_id {
                return "glTF material index out of bounds";
            }
            let coord = if material < uv_sets.len { uv_sets[material] } else { 0 };
            let uv = uv_accessor(attrs, coord);
            if uv < 0 && s.materials[material].texture >= 0 {
                return "missing glTF base color texture coordinates";
            }
            let key = PrimitiveKey {
                integer(json::member(attrs, "POSITION")),
                integer(json::member(attrs, "NORMAL")),
                uv,
                integer(json::member(item, "indices")),
                mode,
            };
            let mesh_id = seen.get_or_insert(key, s.meshes.len as i32);
            if mesh_id == s.meshes.len {
                let err = read_geometry(s, key, views, accessors);
                if err.len != 0 { return err; }
            }
            parts.push(Primitive { mesh_id, material as i32 });
            item .= item.next;
        }
        if parts.len == first { return "glTF mesh has no primitives"; }
        meshes.push(Span { first, parts.len });
        mesh .= mesh.next;
    }
    if meshes.len == 0 { return "glTF contains no meshes"; }
    return "";
}
