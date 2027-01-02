// One image can supply both color and data. Cache by source and transfer
// curve so sharing a source never applies sRGB decoding to a normal map.
namespace asset;
import .asset_buffers;
import .textures;
import dictionary;

struct ImageSource {
    node: json::Node?,
    label: i32 = -1,
    color: i32 = -2, // -2 unread, -1 unsupported format
    data: i32 = -2,
}

// A glTF texture selects both an image and a sampler. Different
// samplers can share the same decoded pixels and alpha plane.
struct TextureSource { source: i64, sampler: FileSampler, label: i32 }
struct MapKey { image: i32, sampler: FileSampler, label: i32 }
fn hash(k: MapKey) -> u64 {
    hash_combine(hash_combine(::hash(k.image),::hash(k.label)),hash(k.sampler))
}
root struct MapSources {
    images: ImageSource[>..] = [],
    textures: TextureSource[>..] = [],
    maps: dictionary<MapKey,i32> = dictionary<MapKey,i32> {},
}

// Read each source's metadata once. Keep references on aliases rather
// than multiplying a large image label by the number of its samplers.
fn read_map_label(s: Scene&, node: json::Node&) -> i32 {
    let field = json::member(node,"name");
    let opaque = json::member(node,"extras");
    if !field && !opaque { return -1; }
    let name,ok = json::as_string(field);
    let extras,raw = json::as_string(opaque);
    if (field && !ok) || (opaque && !raw) || !events::valid_text(name) || !events::valid_text(extras) { return -2; }
    let label = s.map_labels.len as i32;
    s.map_labels.push(MapLabel { s.look_text.len,if field { name.len } else { -1 },extras.len });
    s.look_text.append(name);
    s.look_text.append(extras);
    label
}

fn read_sources(refs: MapSources&, root: json::Node&, s: Scene&) -> const u8[:] {
    var image = array_first(json::member(root,"images"));
    while image {
        let label = read_map_label(s,image);
        if label < -1 { return "invalid glTF map metadata"; }
        refs.images.push(ImageSource { node: image,label:label });
        image .= image.next;
    }
    let list = json::member(root,"samplers");
    if list && array_len(list) < 0 { return "invalid glTF sampler array"; }
    var item = array_first(list);
    var samplers: FileSampler[>..] = [];
    while item {
        let mag = integer(json::member(item,"magFilter"),AUTO_FILTER);
        let minify = integer(json::member(item,"minFilter"),AUTO_FILTER);
        // Check before narrowing. UINT32_MAX must not alias an absent field.
        if mag > 9729 || minify > 9987 { return "invalid glTF sampler"; }
        let sampler = TextureSampler {
            integer(json::member(item,"wrapS"),10497) as! i32,
            integer(json::member(item,"wrapT"),10497) as! i32,
            mag as i32,minify as i32,
        };
        if !object(item) || !valid_sampler(sampler) { return "invalid glTF sampler"; }
        let label = read_map_label(s,item);
        if label < -1 { return "invalid glTF map metadata"; }
        samplers.push(FileSampler { sampler,label });
        item .= item.next;
    }
    var texture = array_first(json::member(root,"textures"));
    while texture {
        let fallback = if object(json::member(texture,"extensions")) { -1 } else { -2 };
        let index = integer(json::member(texture,"sampler"));
        if index < -1 || index >= samplers.len { return "invalid glTF texture sampler index"; }
        let sampler = if index == -1 { FileSampler { IMPLICIT_SAMPLER } } else { samplers[index] };
        let label = read_map_label(s,texture);
        if label < -1 { return "invalid glTF map metadata"; }
        refs.textures.push(TextureSource { integer(json::member(texture,"source"),fallback),sampler,label });
        texture .= texture.next;
    }
    ""
}

fn unpack_image(bytes: const u8[:], jpg: bool, rgb: u8[>..]&) -> i64, i64, const u8[:] {
    if jpg { return jpeg::decode(bytes, rgb); }
    return png::decode(bytes, rgb,true);
}

fn read_pixels(s: Scene&, bytes: const u8[:], srgb: bool, jpg: bool) -> i32, const u8[:] {
    var rgb: u8[>..] = [];
    let width, height, err = unpack_image(bytes, jpg, rgb);
    if err.len != 0 { return -1, err; }
    if !jpg { return texture_rgba(s,width,height,rgb,srgb); }
    return texture_rgb(s, width, height, rgb, srgb);
}

fn read_image(s: Scene&, node: json::Node?, path: const u8[:],
              views: const View[:], srgb: bool) -> i32, const u8[:] {
    let source = json::member(node, "uri");
    let view = integer(json::member(node, "bufferView"));
    let kind = json::member(node, "mimeType");
    let mime, valid = json::as_string(kind);
    if !object(node) || (kind && !valid) || (source && view != -1) {
        return -1, "invalid glTF image source";
    }
    // Preserve the material factor for image formats we cannot decode.
    var jpg = mime == "image/jpeg" || mime == "image/jpg";
    if valid && mime != "image/png" && !jpg { return -1, ""; }
    if !source {
        if view < 0 || view >= views.len || views[view].stride != 0 {
            return -1, "invalid glTF image buffer view";
        }
        if !valid { return -1, "missing glTF image MIME type"; }
        return read_pixels(s, views[view].bytes, srgb, jpg);
    }
    let uri, ok = json::as_string(source);
    if !ok || uri.len == 0 { return -1, "invalid glTF image URI"; }
    var bytes: u8[>..] = [];
    if starts_with(uri, "data:") {
        let header, payload, comma = split_once(uri, ',');
        let media, encoding, semicolon = split_once(header, ';');
        let jpeg_uri = media == "data:image/jpeg" || media == "data:image/jpg";
        if media != "data:image/png" && !jpeg_uri {
            if valid { return -1, "invalid glTF image data URI"; }
            return -1, "";
        }
        if valid && jpeg_uri != jpg { return -1, "glTF image MIME type disagrees with data URI"; }
        jpg = jpeg_uri;
        if !comma || !semicolon || encoding != "base64" || !base64::decode(bytes, payload) {
            return -1, "invalid glTF image data URI";
        }
    } else {
        var filename: u8[>..] = [];
        if !local_uri(path, uri, filename) { return -1, "invalid glTF image path"; }
        if !valid {
            jpg = texture_file::is_jpeg(filename);
            if !jpg && !file_format::has_suffix(filename, ".png") { return -1, ""; }
        }
        if !read_file(filename, bytes) { return -1, "unable to read glTF image"; }
    }
    return read_pixels(s, bytes, srgb, jpg);
}

fn read_map(s: Scene&, info: json::Node?, path: const u8[:], views: const View[:],
            refs: MapSources&, srgb: bool) -> i32, const u8[:] {
    let id = integer(json::member(info,"index"));
    if id < 0 || id >= refs.textures.len { return -1,"invalid glTF material texture index"; }
    let ref = refs.textures[id];
    let source = ref.source;
    if source == -1 { return -1,""; } // Only an optional extension supplies an image.
    if source < 0 || source >= refs.images.len { return -1,"invalid glTF texture source"; }
    let cached = if srgb { refs.images[source].color } else { refs.images[source].data };
    if cached == -1 { return -1,""; }
    var decoded = cached;
    if cached == -2 {
        let image, err = read_image(s,refs.images[source].node,path,views,srgb);
        if err.len != 0 { return -1,err; }
        if srgb { refs.images[source].color = image; } else { refs.images[source].data = image; }
        if image < 0 { return -1,""; }
        decoded = image;
    }
    let key = MapKey { decoded,ref.sampler,ref.label };
    let used = refs.maps.get(key);
    if used { return used,""; }
    let index = if cached == -2 { decoded } else { s.textures.len as i32 };
    match s.textures[decoded] {
        Image img => {
            let map = Texture.Image { img.first,img.width,img.height,img.alpha,ref.sampler.mode };
            if cached == -2 { s.textures[index] = map; } else { s.textures.push(map); }
        },
        Procedural _ => { return -1,"expected decoded glTF image"; },
    }
    let labels = TextureLabels { refs.images[source].label,ref.label,ref.sampler.label };
    if labels != (TextureLabels {}) {
        s.texture_labels.resize(index+1,TextureLabels {});
        s.texture_labels[index] = labels;
    }
    refs.maps.insert(key,index);
    return index,"";
}

// Normal scale and UV rotation can be signed. A negative sentinel would
// confuse a legal value with an invalid JSON number.
fn signed_factor(n: json::Node?, fallback: f32) -> f32, bool {
    if !n { return fallback, true; }
    let x, valid = json::as_f64(n);
    if !valid || !fits_float(x) { return 0.0, false; }
    return x as f32, true;
}

fn read_maps(m: Material&, s: Scene&, item: json::Node?, pbr: json::Node?,
             path: const u8[:], views: const View[:], refs: MapSources&,
             with_maps: bool, unlit: bool) -> const u8[:] {
    var mapped = false;
    let extensions = json::member(item, "extensions");
    for slot in MAP_SLOTS {
        // Unlit uses only base color. Other maps can have unrelated UVs.
        if unlit && slot != MapSlot.BaseColor { continue; }
        let container = match slot {
            BaseColor, MetallicRoughness => pbr,
            Normal, Emission, Occlusion => item,
            Clearcoat, CoatRoughness => json::member(extensions, "KHR_materials_clearcoat"),
            Transmission => json::member(extensions, "KHR_materials_transmission"),
            Anisotropy => json::member(extensions,"KHR_materials_anisotropy"),
            SheenColor, SheenRoughness => json::member(extensions,"KHR_materials_sheen"),
            Specular, SpecularColor => json::member(extensions,"KHR_materials_specular"),
            Thickness => json::member(extensions,"KHR_materials_volume"),
        };
        let info = json::member(container, map_key(slot));
        if !info { continue; }
        let transform = json::member(json::member(info, "extensions"), "KHR_texture_transform");
        let base = integer(json::member(info, "texCoord"), 0);
        let selected = integer(json::member(transform, "texCoord"), base);
        if base < 0 || selected < 0 || selected > 1 { return "invalid glTF texture coordinate set"; }
        if !with_maps { continue; }
        let texture, err = read_map(s, info, path, views, refs, color_map(slot));
        if err.len != 0 { return err; }
        if texture < 0 { continue; }

        var scale: f32[2] = [1.0; 2];
        var offset: f32[2] = [0.0; 2];
        let angle, ok = signed_factor(json::member(transform, "rotation"), 0.0);
        if (transform && !object(transform)) || !ok || abs(angle) > 1e12 ||
           !numbers(json::member(transform, "scale"), scale) ||
           !numbers(json::member(transform, "offset"), offset) {
            return "invalid glTF texture transform";
        }
        let uv_scale = float2 { scale[0], scale[1] };
        let uv_offset = float2 { offset[0], offset[1] };
        if mapped {
            if m.uv_scale != uv_scale || m.uv_offset != uv_offset || m.uv_rotation != angle {
                return "glTF material maps must share one KHR_texture_transform";
            }
        }
        mapped = true;
        m.uv_scale = uv_scale;
        m.uv_offset = uv_offset;
        m.uv_rotation = angle;
        let set = selected as u8;
        match slot {
            BaseColor => {
                if unlit {
                    m.uv_sets.emission = set;
                    m.emission_texture = texture;
                    // The RGB channels emit light. Keep the base map for
                    // alpha inspection and export even in OPAQUE mode.
                    match s.textures[texture] {
                        Image img => { if img.alpha || m.alpha_mask || m.alpha_blend { m.texture = texture; } },
                        Procedural _ => {},
                    }
                } else { m.texture = texture; }
                if m.texture >= 0 { m.uv_sets.base_color = set; }
            },
            Normal => {
                let strength, valid = signed_factor(json::member(info, "scale"), 1.0);
                if !valid { return "invalid glTF normal texture scale"; }
                m.uv_sets.normal = set;
                m.normal_texture = texture;
                m.normal_scale = strength;
            },
            MetallicRoughness => { m.uv_sets.metallic_roughness = set; m.metallic_roughness_texture = texture; },
            Emission => { m.uv_sets.emission = set; m.emission_texture = texture; },
            Clearcoat => { m.uv_sets.clearcoat = set; m.clearcoat_texture = texture; },
            CoatRoughness => { m.uv_sets.coat_roughness = set; m.coat_roughness_texture = texture; },
            Transmission => { m.uv_sets.transmission = set; m.transmission_texture = texture; },
            Anisotropy => { m.uv_sets.anisotropy = set; m.anisotropy_texture = texture; },
            SheenColor => { m.uv_sets.sheen_color = set; m.sheen_color_texture = texture; },
            SheenRoughness => { m.uv_sets.sheen_roughness = set; m.sheen_roughness_texture = texture; },
            Specular => { m.uv_sets.specular = set; m.specular_texture = texture; },
            SpecularColor => { m.uv_sets.specular_color = set; m.specular_color_texture = texture; },
            Thickness => { m.uv_sets.thickness = set; m.thickness_texture = texture; },
            Occlusion => {
                m.uv_sets.occlusion = set;
                m.occlusion_texture = texture;
                m.occlusion_strength = scalar(json::member(info,"strength"),1.0);
                if !fraction(m.occlusion_strength) { return "invalid glTF occlusion strength"; }
            },
        }
    }
    return "";
}

// Loading a new model replaces its material maps. Keep the active panorama
// at the start of the scene so repeated loads do not accumulate old pixels.
fn replace_model_maps(scene: Scene&, model: const Scene&, shared: bool = false) -> const u8[:] {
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
    let base = append_images(scene,model,shared);
    scene.texture_labels.clear();
    if model.texture_labels.len > 0 {
        scene.texture_labels.resize(base,TextureLabels {});
        scene.texture_labels.append(model.texture_labels);
    }
    shader::copy(scene,model,base);
    scene.decals.clear();
    scene.decals.append(model.decals);
    for &p in scene.decals {
        if p.mask >= 0 { p.mask += base; }
        if p.paint.color_map >= 0 { p.paint.color_map += base; }
        if p.paint.normal_map >= 0 { p.paint.normal_map += base; }
    }
    scene.wear_layers.clear();
    scene.wear_layers.append(model.wear_layers);
    for &layer in scene.wear_layers {
        if layer.mask.texture >= 0 { layer.mask.texture += base; }
    }
    scene.materials.clear();
    scene.materials.append(model.materials);
    for &m in scene.materials {
        if m.texture >= 0 { m.texture += base; }
        if m.normal_texture >= 0 { m.normal_texture += base; }
        if m.metallic_roughness_texture >= 0 { m.metallic_roughness_texture += base; }
        if m.emission_texture >= 0 { m.emission_texture += base; }
        if m.clearcoat_texture >= 0 { m.clearcoat_texture += base; }
        if m.coat_roughness_texture >= 0 { m.coat_roughness_texture += base; }
        if m.transmission_texture >= 0 { m.transmission_texture += base; }
        if m.occlusion_texture >= 0 { m.occlusion_texture += base; }
        if m.anisotropy_texture >= 0 { m.anisotropy_texture += base; }
        if m.sheen_color_texture >= 0 { m.sheen_color_texture += base; }
        if m.sheen_roughness_texture >= 0 { m.sheen_roughness_texture += base; }
        if m.specular_texture >= 0 { m.specular_texture += base; }
        if m.specular_color_texture >= 0 { m.specular_color_texture += base; }
        if m.thickness_texture >= 0 { m.thickness_texture += base; }
    }
    return "";
}

// Shared maps keep offsets within their source array. Library imports
// rebase offsets and take an independent copy of the pixels.
fn append_images(scene: Scene&, model: const Scene&, shared: bool) -> i32 {
    let base = scene.textures.len as i32;
    if shared {
        scene.textures.append(model.textures);
        return base;
    }
    for tex in model.textures {
        match tex {
            Image img => {
                scene.textures.push(Texture.Image { img.first + scene.texels.len, img.width, img.height, img.alpha, img.sampler });
            },
            Procedural _ => { scene.textures.push(tex); },
        }
    }
    scene.texels.append(model.texels);
    return base;
}
