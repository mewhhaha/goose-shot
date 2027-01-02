// Repack only G at bind time, keeping the ordinary glTF shading path.
// Both scalar maps and existing MR or ORM images are linear data.
import .textures;

struct finish::Image {
    width: i64 = 0, height: i64 = 0,
    pixels: const float3[:], alpha: const float3[:],
    sampler: TextureSampler = TextureSampler {},
}

fn finish::source(s: const Scene&, index: i32) -> finish::Image {
    if index < 0 || index >= s.textures.len { return finish::Image { pixels:s.texels[..0],alpha:s.texels[..0] }; }
    match s.textures[index] {
        Procedural _ => { return finish::Image { pixels:s.texels[..0],alpha:s.texels[..0] }; },
        Image img => {
            if !file_format::texture_size(img.width,img.height) { return finish::Image { pixels:s.texels[..0],alpha:s.texels[..0] }; }
            let n = img.width*img.height;
            let data = image_pixels(s,index);
            if img.first < 0 || img.first > data.len-n*(if img.alpha { 2 } else { 1 }) { return finish::Image { pixels:s.texels[..0],alpha:s.texels[..0] }; }
            let end = img.first+n;
            let alpha = if img.alpha { data[end..end+n] } else { data[end..end] };
            return finish::Image { img.width,img.height,data[img.first..end],alpha,img.sampler };
        },
    }
}

fn finish::pack(out: float3[>..]&, scalar: finish::Image, existing: finish::Image,
                has_packed: bool, channel: ScalarChannel, smoothness: bool) -> const u8[:] {
    if scalar.width == 0 { return "roughness requires a linear image"; }
    if has_packed && existing.width == 0 { return "roughness requires a baked metallic-roughness image"; }
    let w = max(scalar.width,existing.width);
    let h = max(scalar.height,existing.height);
    if !file_format::texture_size(w,h) || (has_packed &&
       ((scalar.width != existing.width && min(scalar.width,existing.width) != 1) ||
        (scalar.height != existing.height && min(scalar.height,existing.height) != 1))) {
        return "roughness and metallic-roughness map dimensions must match or broadcast";
    }
    out.clear();
    out.resize(w*h,float3_1);
    for y in h {
        let row = if scalar.height == 1 { 0 } else { y*scalar.width };
        let other = if existing.height == 1 { 0 } else { y*existing.width };
        for x in w {
            let at = row+(if scalar.width == 1 { 0 } else { x });
            let c = scalar.pixels[at];
            let value = match channel {
                Red => c.x, Green => c.y, Blue => c.z,
                Alpha => if scalar.alpha.len > 0 { scalar.alpha[at].x } else { 1.0 },
            };
            if !(value >= 0 && value <= 1) { return "roughness input must be in [0,1]"; }
            var packed = if has_packed {
                existing.pixels[other+(if existing.width == 1 { 0 } else { x })]
            } else { float3_1 };
            packed.y = if smoothness { 1-value } else { value };
            if !texture::valid_rgb(packed) { return "invalid metallic-roughness texel"; }
            out[y*w+x] = packed;
        }
    }
    ""
}

// Bind an image channel without changing the source or any other material
// using it. Color factors and the existing metallic-roughness UV set stay put.
fn roughness_map(s: Scene&, material: i64, image: i32,
                 channel: ScalarChannel = ScalarChannel.Red, smoothness: bool = false) -> const u8[:] {
    if material < 0 || material >= s.materials.len { return "unknown roughness material"; }
    let old = s.materials[material].metallic_roughness_texture;
    let scalar = finish::source(s,image);
    let existing = finish::source(s,old);
    var packed: float3[>..] = [];
    let problem = finish::pack(packed,scalar,existing,old != -1,channel,smoothness);
    if problem.len > 0 { return problem; }
    let w = max(scalar.width,existing.width);
    let h = max(scalar.height,existing.height);
    // All channels share a sampler. An existing packed image controls
    // metalness outside the unit square as well as inside.
    let mode = if old != -1 { existing.sampler } else { scalar.sampler };
    let id = texture::image(s,w,h,mode);
    s.texels.append(packed);
    s.materials[material].metallic_roughness_texture = id;
    ""
}
