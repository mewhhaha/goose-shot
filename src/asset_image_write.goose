namespace asset;
import .asset_common;
import .format_path;
import .image_png;
import .grade;
import dictionary;

// Optional per-export facts, collected where geometry variants are interned
// and where compressed PNG spans are still known without a second encode.
struct ImageCost { id: i32, srgb: bool, width: i64, height: i64, bytes: i64 }
struct MeshCost { placements: i64 = 0, primitives: i64 = 0, bytes: i64 = 0 }
root struct ExportCosts {
    enabled: bool = false,
    node_meshes: i64[>..] = [], // optional output for engine binding files
    meshes: MeshCost[>..] = [],
    images: ImageCost[>..] = [],
}

struct ImageUse { id: i32, srgb: bool }
struct ImageIndices { color: i32 = -1, data: i32 = -1 }

// Keep PNG and sampler identities separate. File-backed images can
// address different pixel arrays at the same offset.
struct ImageKey { storage: i32, first: i64, width: i64, height: i64, alpha: bool, srgb: bool }
fn hash(k: ImageKey) -> u64 {
    hash_combine(hash_combine(::hash(k.storage),::hash(k.first)),
                 hash_combine(::hash(k.width),::hash(k.height)))
}
fn storage_of(s: const Scene&, id: i32) -> i32 {
    match s.file_images {
        None => {},
        Shared b => {
            if id >= b.first && id < b.end { return if id < b.split { 1 } else { 2 }; }
        },
    }
    0
}

struct TextureUse { source: i32, sampler: i32 }

fn write_image(bin: u8[>..]&, s: const Scene&, use: ImageUse,
               table: const GradeStep[:]) -> const u8[:] {
    let pixels = image_pixels(s,use.id);
    match s.textures[use.id] {
        Image img => {
            if !file_format::texture_size(img.width, img.height) ||
               !check_range(img.first, img.width * img.height, pixels.len) {
                return "invalid glTF image range";
            }
            let count = img.width * img.height;
            var bytes: u8[>..] = [];
            let channels = if img.alpha { 4 } else { 3 };
            if img.alpha && !check_range(img.first+count,count,pixels.len) { return "invalid glTF alpha plane"; }
            bytes.resize(count*channels, 0);
            let dst = bytes[..];
            for &c, i in pixels[img.first..img.first + count] {
                if !finite(c) || c.x < 0.0 || c.y < 0.0 || c.z < 0.0 {
                    return "invalid glTF image texel";
                }
                if img.alpha {
                    let a = pixels[img.first+count+i].x;
                    if !finite(a) || a < 0 || a > 1 { return "invalid glTF alpha texel"; }
                    dst[channels*i+3] = floor(a*255+0.5) as u8;
                }
                dst[channels*i] = grade_byte(c.x, table);
                dst[channels*i+1] = grade_byte(c.y, table);
                dst[channels*i+2] = grade_byte(c.z, table);
            }
            png::encode(bin, img.width, img.height, bytes, use.srgb,img.alpha);
            return "";
        },
        Procedural _ => { return "expected an image texture"; },
    }
}

// A scene texture can serve two roles. Emit one PNG per transfer curve,
// even when the image is reused across many materials.
fn write_images(out: u8[>..]&, s: const Scene&, bin: u8[>..]&, views: u8[>..]&,
                indices: ImageIndices[:], first_view: i64, costs: ExportCosts&) -> const u8[:] {
    var ids: ImageUse[>..] = [];
    var textures: TextureUse[>..] = [];
    var samplers: TextureSampler[>..] = [];
    var images = dictionary<ImageKey,i32> {};
    var modes = dictionary<TextureSampler,i32> {};
    for &m in s.materials {
        for slot in MAP_SLOTS {
            let id = map_texture(m, slot);
            if id < -1 || id >= s.textures.len { return "invalid glTF material texture index"; }
            if id < 0 { continue; }
            let srgb = color_map(slot);
            let existing = if srgb { indices[id].color } else { indices[id].data };
            if existing >= 0 { continue; }
            match s.textures[id] {
                Image img => {
                    if !valid_sampler(img.sampler) { return "invalid texture sampler"; }
                    let key = ImageKey { storage_of(s,id),img.first,img.width,img.height,img.alpha,srgb };
                    let found = images.get(key);
                    let source = if found { found } else { ids.len as i32 };
                    if !found {
                        images.insert(key,source);
                        ids.push(ImageUse { id,srgb });
                    }
                    let mode = modes.get(img.sampler);
                    let sampler = if mode { mode } else { samplers.len as i32 };
                    if !mode {
                        modes.insert(img.sampler,sampler);
                        samplers.push(img.sampler);
                    }
                    let mapped = textures.len as i32;
                    if srgb { indices[id].color = mapped; } else { indices[id].data = mapped; }
                    textures.push(TextureUse { source,sampler });
                },
                Procedural _ => {},
            }
        }
    }
    if ids.len == 0 { return ""; }
    var color = [GradeStep { 0.0, 0 }; 2048];
    var data = [GradeStep { 0.0, 0 }; 2048];
    grade_table(Curve.SRGB, color);
    grade_table(Curve.Linear, data);
    out.append(",\"images\":[");
    for use, i in ids {
        let start = bin.len;
        let table = if use.srgb { color[..] } else { data[..] };
        let err = write_image(bin, s, use, table);
        if err.len != 0 { return err; }
        if costs.enabled {
            match s.textures[use.id] {
                Image image => { costs.images.push(ImageCost { use.id,use.srgb,image.width,image.height,bin.len-start }); },
                Procedural _ => {},
            }
        }
        if bin.len > 1500000000 { return "glTF images exceed the buffer limit"; }
        format(views, ",{\"buffer\":0,\"byteOffset\":", start, ",\"byteLength\":", bin.len - start, "}");
        while bin.len % 4 != 0 { bin.push(0); }
        if i != 0 { out.push(','); }
        format(out, "{\"bufferView\":", first_view + i, ",\"mimeType\":\"image/png\"}");
    }
    out.append("],\"samplers\":[");
    for mode,i in samplers {
        if i != 0 { out.push(','); }
        format(out,"{\"magFilter\":",mode.mag,",\"minFilter\":",mode.minify);
        if mode.wrap_s != 10497 { format(out,",\"wrapS\":",mode.wrap_s); }
        if mode.wrap_t != 10497 { format(out,",\"wrapT\":",mode.wrap_t); }
        out.push('}');
    }
    out.append("],\"textures\":[");
    for tex,i in textures {
        if i != 0 { out.push(','); }
        format(out,"{\"source\":",tex.source,",\"sampler\":",tex.sampler,"}");
    }
    out.push(']');
    return "";
}

fn write_map(out: u8[>..]&, m: const Material&, slot: MapSlot,
             indices: const ImageIndices[:], transformed: bool&) -> bool {
    let id = map_texture(m, slot);
    if id < 0 { return true; }
    let index = if color_map(slot) { indices[id].color } else { indices[id].data };
    if index < 0 { return true; } // Procedural maps have no image until baked.
    format(out, ",\"", map_key(slot), "\":{\"index\":", index);
    let coord = map_uv(m,slot);
    if coord != 0 { format(out,",\"texCoord\":",coord as i64); }
    if slot == MapSlot.Occlusion { format(out,",\"strength\":",m.occlusion_strength); }
    if slot == MapSlot.Normal {
        if !finite(m.normal_scale) { return false; }
        format(out, ",\"scale\":", m.normal_scale);
    }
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
