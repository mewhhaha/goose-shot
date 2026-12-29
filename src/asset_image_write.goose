namespace asset;
import .asset_common;
import .format_path;
import .image_png;
import .grade;

fn write_image(bin: u8[>..]&, s: const Scene&, id: i32,
               table: const GradeStep[:]) -> const u8[:] {
    match s.textures[id] {
        Image img => {
            if !file_format::texture_size(img.width, img.height) ||
               !check_range(img.first, img.width * img.height, s.texels.len) {
                return "invalid glTF image range";
            }
            let count = img.width * img.height;
            var bytes: u8[>..] = [];
            bytes.resize(count * 3, 0);
            let dst = bytes[..];
            for &c, i in s.texels[img.first..img.first + count] {
                if !finite(c) || c.x < 0.0 || c.y < 0.0 || c.z < 0.0 {
                    return "invalid glTF image texel";
                }
                dst[3*i] = grade_byte(c.x, table);
                dst[3*i+1] = grade_byte(c.y, table);
                dst[3*i+2] = grade_byte(c.z, table);
            }
            png::encode(bin, img.width, img.height, bytes);
            return "";
        },
        Procedural _ => { return "expected an image texture"; },
    }
}

// Build a dense mapping from the scene's texture IDs to the referenced
// image maps. Environments and procedural pigments have no glTF image.
fn write_images(out: u8[>..]&, s: const Scene&, bin: u8[>..]&, views: u8[>..]&,
                indices: i32[:]) -> const u8[:] {
    var ids: i32[>..] = [];
    for &m in s.materials {
        let id = m.texture;
        if id < -1 || id >= s.textures.len { return "invalid glTF material texture index"; }
        if id < 0 || indices[id] >= 0 { continue; }
        match s.textures[id] {
            Image _ => {
                indices[id] = ids.len as i32;
                ids.push(id);
            },
            Procedural _ => {},
        }
    }
    if ids.len == 0 { return ""; }
    var table = [GradeStep { 0.0, 0 }; 2048];
    grade_table(Curve.SRGB, table);
    out.append(",\"images\":[");
    for id, i in ids {
        let start = bin.len;
        let err = write_image(bin, s, id, table);
        if err.len != 0 { return err; }
        if bin.len > 1500000000 { return "glTF images exceed the buffer limit"; }
        format(views, ",{\"buffer\":0,\"byteOffset\":", start, ",\"byteLength\":", bin.len - start, "}");
        while bin.len % 4 != 0 { bin.push(0); }
        if i != 0 { out.push(','); }
        format(out, "{\"bufferView\":", s.meshes.len * 2 + i, ",\"mimeType\":\"image/png\"}");
    }
    out.append("],\"samplers\":[{\"magFilter\":9729,\"minFilter\":9729}],\"textures\":[");
    for i in ids.len {
        if i != 0 { out.push(','); }
        format(out, "{\"source\":", i, ",\"sampler\":0}");
    }
    out.push(']');
    return "";
}

fn write_map(out: u8[>..]&, m: Material, index: i32, transformed: bool&) -> bool {
    format(out, ",\"baseColorTexture\":{\"index\":", index);
    let scale = m.uv_scale;
    let offset = m.uv_offset;
    let angle = m.uv_rotation;
    if scale != float2_1 || offset != float2_0 || angle != 0.0 {
        if !finite(scale.x) || !finite(scale.y) || !finite(offset.x) || !finite(offset.y) ||
           !finite(angle) || abs(angle) > 1e12 { return false; }
        transformed = true;
        format(out, ",\"extensions\":{\"KHR_texture_transform\":{\"scale\":[", scale.x, ",", scale.y,
               "],\"offset\":[", offset.x, ",", offset.y, "],\"rotation\":", angle, "}}");
    }
    out.push('}');
    return true;
}
