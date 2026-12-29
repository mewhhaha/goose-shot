// glTF's base-color map is sRGB. Store linear pixels in the scene and share
// one decoded copy when several materials or textures use the same image.
namespace asset;
import .asset_buffers;
import .textures;

struct ImageSource {
    node: json::Node?,
    texture: i32 = -2, // -2 unread, -1 unsupported format
}

fn read_png(s: Scene&, bytes: const u8[:]) -> i32, const u8[:] {
    var rgb: u8[>..] = [];
    let width, height, err = png::decode(bytes, rgb);
    if err.len != 0 { return -1, err; }
    return texture_rgb(s, width, height, rgb);
}

fn read_image(s: Scene&, node: json::Node?, path: const u8[:],
              views: const View[:]) -> i32, const u8[:] {
    let source = json::member(node, "uri");
    let view = integer(json::member(node, "bufferView"));
    let kind = json::member(node, "mimeType");
    let mime, valid = json::as_string(kind);
    if !object(node) || (kind && !valid) || (source && view != -1) {
        return -1, "invalid glTF image source";
    }
    // Preserve the material factor for image formats we cannot decode.
    if valid && mime != "image/png" { return -1, ""; }
    if !source {
        if view < 0 || view >= views.len || views[view].stride != 0 {
            return -1, "invalid glTF image buffer view";
        }
        if !valid { return -1, "missing glTF image MIME type"; }
        return read_png(s, views[view].bytes);
    }
    let uri, ok = json::as_string(source);
    if !ok || uri.len == 0 { return -1, "invalid glTF image URI"; }
    var bytes: u8[>..] = [];
    if starts_with(uri, "data:") {
        let header, payload, comma = split_once(uri, ',');
        if header != "data:image/png;base64" {
            if valid || starts_with(header, "data:image/png") { return -1, "invalid glTF PNG data URI"; }
            return -1, "";
        }
        if !comma || !base64::decode(bytes, payload) { return -1, "invalid glTF PNG data URI"; }
    } else {
        var filename: u8[>..] = [];
        if !local_uri(path, uri, filename) { return -1, "invalid glTF image path"; }
        if !valid && !file_format::has_suffix(filename, ".png") { return -1, ""; }
        if !read_file(filename, bytes) { return -1, "unable to read glTF PNG"; }
    }
    return read_png(s, bytes);
}

// A mesh carries one UV set. Honor the base color selection even when
// the caller only wants geometry and skips decoding the image.
fn selected_uv(info: json::Node?) -> i64 {
    let base = integer(json::member(info, "texCoord"), 0);
    let transform = json::member(json::member(info, "extensions"), "KHR_texture_transform");
    return integer(json::member(transform, "texCoord"), base);
}

fn base_color_map(m: Material&, s: Scene&, info: json::Node?, path: const u8[:],
                  views: const View[:], sources: const i64[:],
                  images: ImageSource[:]) -> const u8[:] {
    if !info { return ""; }
    let id = integer(json::member(info, "index"));
    if id < 0 || id >= sources.len { return "invalid glTF base color texture index"; }
    let source = sources[id];
    if source == -1 { return ""; } // Only an optional extension supplies an image.
    if source < 0 || source >= images.len { return "invalid glTF texture source"; }
    if images[source].texture == -2 {
        let texture, err = read_image(s, images[source].node, path, views);
        if err.len != 0 { return err; }
        images[source].texture = texture;
    }
    m.texture = images[source].texture;
    if m.texture < 0 { return ""; }

    let transform = json::member(json::member(info, "extensions"), "KHR_texture_transform");
    if transform {
        var scale: f32[2] = [1.0; 2];
        var offset: f32[2] = [0.0; 2];
        if !object(transform) || !numbers(json::member(transform, "scale"), scale) ||
           !numbers(json::member(transform, "offset"), offset) {
            return "invalid glTF texture transform";
        }
        m.uv_scale = float2 { scale[0], scale[1] };
        m.uv_offset = float2 { offset[0], offset[1] };
        let rotation = json::member(transform, "rotation");
        if rotation {
            let angle, ok = json::as_f64(rotation);
            if !ok || !fits_float(angle) || abs(angle) > 1e12 {
                return "invalid glTF texture rotation";
            }
            m.uv_rotation = angle as f32;
        }
    }
    return "";
}

// Loading a new model replaces its material maps. Keep the active panorama
// at the start of the scene so repeated loads do not accumulate old pixels.
fn replace_model_maps(scene: Scene&, model: Scene&) -> const u8[:] {
    let sky = scene.environment_texture;
    if sky < -1 || sky >= scene.textures.len { return "invalid environment texture index"; }
    if sky == -1 {
        scene.texels.clear();
        scene.textures.clear();
    } else {
        let active = scene.textures[sky];
        match active {
            Image img => {
                if !file_format::texture_size(img.width, img.height) ||
                   !check_range(img.first, img.width * img.height, scene.texels.len) {
                    return "invalid environment image range";
                }
                let count = img.width * img.height;
                if img.first != 0 { scene.texels[..count].move_from(scene.texels[img.first..img.first+count]); }
                scene.texels.resize(count, float3_0);
                scene.textures.clear();
                scene.textures.push(Texture.Image { 0, img.width, img.height });
                scene.environment_texture = 0;
            },
            Procedural _ => { return "environment needs an image texture"; },
        }
    }
    let base = scene.textures.len as i32;
    for &m in model.materials {
        if m.texture >= 0 { m.texture += base; }
    }
    for tex in model.textures {
        match tex {
            Image img => {
                scene.textures.push(Texture.Image { img.first + scene.texels.len, img.width, img.height });
            },
            Procedural _ => { scene.textures.push(tex); },
        }
    }
    scene.texels.append(model.texels);
    return "";
}
