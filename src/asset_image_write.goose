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
struct ImageKey { span: ImageSpan, alpha: bool, srgb: bool, label: i32 }
fn hash(k: ImageKey) -> u64 {
    let flags = (k.alpha as i32)*2+(k.srgb as i32);
    hash_combine(::hash(k.span),hash_combine(::hash(flags),::hash(k.label)))
}

struct TextureUse { source: i32, sampler: i32, label: i32 }

fn map_labels(s: const Scene&, id: i32) -> TextureLabels {
    if id < s.texture_labels.len { return s.texture_labels[id]; }
    TextureLabels {}
}

// A sampler may consist of any subset of the fields, including just
// a name or extras. Call after the opening brace or a complete value.
fn map_member(out: u8[>..]&, key: const u8[:]) {
    if out[out.len-1] != '{' { out.push(','); }
    format(out,"\"",key,"\":");
}

fn write_map_label(out: u8[>..]&, s: const Scene&, label: i32) -> bool {
    if label == -1 { return true; }
    if label < 0 || label >= s.map_labels.len { return false; }
    let text = s.map_labels[label];
    let len = max(0,text.name_len);
    if text.start < 0 || text.start > s.look_text.len || text.name_len < -1 ||
       len > s.look_text.len-text.start || text.extras_len < 0 ||
       text.extras_len > s.look_text.len-text.start-len { return false; }
    if text.name_len >= 0 {
        let name = s.look_text[text.start..text.start+len];
        if !events::valid_text(name) { return false; }
        map_member(out,"name");
        json::format_string(out,name);
    }
    if text.extras_len > 0 {
        let at = text.start+len;
        let value = s.look_text[at..at+text.extras_len];
        if !events::valid_text(value) { return false; }
        var r = json::reader(value);
        json::skip(r);
        if !json::finish(r) { return false; }
        map_member(out,"extras");
        out.append(value);
    }
    true
}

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
    var samplers: FileSampler[>..] = [];
    var images = dictionary<ImageKey,i32> {};
    var modes = dictionary<FileSampler,i32> {};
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
                    let labels = map_labels(s,id);
                    let key = ImageKey { image_span(s,id,img.first,img.width,img.height),img.alpha,srgb,labels.image };
                    let found = images.get(key);
                    let source = if found { found } else { ids.len as i32 };
                    if !found {
                        images.insert(key,source);
                        ids.push(ImageUse { id,srgb });
                    }
                    let state = FileSampler { img.sampler,labels.sampler };
                    var sampler: i32 = -1;
                    if state.label != -1 || state.mode != IMPLICIT_SAMPLER {
                        let mode = modes.get(state);
                        sampler = if mode { mode } else { samplers.len as i32 };
                        if !mode {
                            modes.insert(state,sampler);
                            samplers.push(state);
                        }
                    }
                    let mapped = textures.len as i32;
                    if srgb { indices[id].color = mapped; } else { indices[id].data = mapped; }
                    textures.push(TextureUse { source,sampler,labels.texture });
                },
                Procedural _ => {
                    if slot == MapSlot.Specular { return "specular strength requires an image alpha channel"; }
                    if slot == MapSlot.Thickness { return "volume thickness requires an image"; }
                },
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
        format(out, "{\"bufferView\":", first_view + i, ",\"mimeType\":\"image/png\"");
        if !write_map_label(out,s,map_labels(s,use.id).image) { return "invalid glTF image metadata"; }
        out.push('}');
    }
    out.push(']');
    if samplers.len != 0 { out.append(",\"samplers\":["); }
    for state,i in samplers {
        let mode = state.mode;
        if i != 0 { out.push(','); }
        out.push('{');
        if mode.mag != AUTO_FILTER { map_member(out,"magFilter"); format(out,mode.mag); }
        if mode.minify != AUTO_FILTER { map_member(out,"minFilter"); format(out,mode.minify); }
        if mode.wrap_s != 10497 { map_member(out,"wrapS"); format(out,mode.wrap_s); }
        if mode.wrap_t != 10497 { map_member(out,"wrapT"); format(out,mode.wrap_t); }
        if !write_map_label(out,s,state.label) { return "invalid glTF sampler metadata"; }
        out.push('}');
    }
    if samplers.len != 0 { out.push(']'); }
    out.append(",\"textures\":[");
    for tex,i in textures {
        if i != 0 { out.push(','); }
        format(out,"{\"source\":",tex.source);
        if tex.sampler >= 0 { format(out,",\"sampler\":",tex.sampler); }
        if !write_map_label(out,s,tex.label) { return "invalid glTF texture metadata"; }
        out.push('}');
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
