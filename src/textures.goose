// Scene-owned image maps and procedural pigments. Convert sRGB to linear
// light once at load time, before filtering.
import .types;
import .trig;
import .texture_io;
import .sampling;
import .shader_eval;
import .triplanar_sample;
import .decals;

fn texture::valid_rgb(c: float3) -> bool {
    finite3(c) && c.x >= 0.0 && c.y >= 0.0 && c.z >= 0.0
}

fn texture::finite2(a: float2) -> bool { is_finite(a.x) && is_finite(a.y) }

fn texture::check_pixels(pixels: const float3[:]) -> const u8[:] {
    for c in pixels { if !valid_rgb(c) { return "invalid linear texture value"; } }
    return "";
}

fn texture::check_files(s: const Scene&) -> const u8[:] {
    match s.file_images {
        None => { return ""; },
        Shared b => {
            if b.first < 0 || b.first > b.split || b.split > b.end || b.end > s.textures.len {
                return "invalid file image range";
            }
            let issue = check_pixels(b.model);
            if issue.len > 0 { return issue; }
            return check_pixels(b.maps);
        },
    }
}

fn validate_textures(s: const Scene&) -> const u8[:] {
    let issue = texture::check_files(s);
    if issue.len > 0 { return issue; }
    return validate_pose_textures(s);
}

fn validate_pose_textures(s: const Scene&) -> const u8[:] {
    if !is_finite(s.environment_rotation) || !is_finite(s.environment_strength)
        || s.environment_strength < 0.0 { return "invalid environment rotation or strength"; }
    let sky = s.environment_texture;
    if sky < -1 || sky >= s.textures.len { return "invalid environment texture index"; }
    if sky >= 0 {
        match s.textures[sky] {
            Image _ => {},
            Procedural _ => { return "environment needs an image texture"; },
        }
    }
    for &m in s.materials {
        for id in [m.texture, m.normal_texture, m.metallic_roughness_texture, m.emission_texture,
                   m.clearcoat_texture, m.coat_roughness_texture, m.transmission_texture, m.occlusion_texture,
                   m.anisotropy_texture, m.sheen_color_texture, m.sheen_roughness_texture,
                   m.specular_texture, m.specular_color_texture, m.thickness_texture] {
            if id < -1 || id >= s.textures.len { return "invalid material texture index"; }
        }
        let projection = triplanar::check(m,s.textures.len);
        if projection.len > 0 { return projection; }
        if !valid_fibers(m) { return "invalid material anisotropy or sheen"; }
        if !valid_specular(m) { return "invalid dielectric reflection factors"; }
        if !valid_volume(m) { return "invalid material volume"; }
        if m.thickness_texture >= 0 {
            match s.textures[m.thickness_texture] {
                Image _ => {},
                Procedural _ => { return "volume thickness requires an image"; },
            }
        }
        if m.specular_texture >= 0 {
            match s.textures[m.specular_texture] {
                Image _ => {},
                Procedural _ => { return "specular strength requires an image alpha channel"; },
            }
        }
        if !is_finite(m.occlusion_strength) || m.occlusion_strength < 0 || m.occlusion_strength > 1 { return "invalid occlusion strength"; }
        if m.alpha_mask && m.alpha_blend { return "choose either alpha mask or blend"; }
        if !is_finite(m.alpha) || m.alpha < 0 || m.alpha > 1 || !is_finite(m.alpha_cutoff) ||
           m.alpha_cutoff < 0 { return "invalid material alpha or cutoff"; }
        if !is_finite(m.normal_scale) { return "invalid normal map scale"; }
        if !texture::finite2(m.uv_scale) || !texture::finite2(m.uv_offset)
            || !is_finite(m.uv_rotation) || abs(m.uv_rotation) > 1e12 { return "invalid UV transform"; }
    }
    for tex,i in s.textures {
        match tex {
            Image img => {
                if !valid_sampler(img.sampler) { return "invalid texture sampler"; }
                if !file_format::texture_size(img.width, img.height) || img.first < 0
                    || img.first > image_pixels(s,i).len - img.width * img.height * (if img.alpha { 2 } else { 1 }) {
                    return "image texture points outside its pixel buffer";
                }
            },
            Procedural proc => {
                let p = proc.pattern;
                if !texture::valid_rgb(p.a) || !texture::valid_rgb(p.b) || !finite3(p.scale)
                    || !finite3(p.offset) || !is_finite(p.warp) { return "invalid procedural texture"; }
            },
        }
    }
    return texture::check_pixels(s.texels);
}

fn pattern_texture(s: Scene&, pigment: Pattern) -> i32 {
    let id = s.textures.len as i32;
    s.textures.push(Texture.Procedural { pigment });
    return id;
}

fn texture::image(s: Scene&, width: i64, height: i64, mode: TextureSampler = TextureSampler {}) -> i32 {
    let id = s.textures.len as i32;
    s.textures.push(Texture.Image { s.texels.len, width, height, false,mode });
    return id;
}

fn texture_linear(s: Scene&, width: i64, height: i64, pixels: const float3[:]) -> i32, const u8[:] {
    if !file_format::texture_size(width, height) || pixels.len != width * height {
        return -1, "expected one linear RGB triple per pixel";
    }
    for c in pixels {
        if !texture::valid_rgb(c) { return -1, "expected finite, nonnegative linear RGB"; }
    }
    let id = texture::image(s, width, height);
    s.texels.append(pixels);
    return id, "";
}

fn texture_rgb(s: Scene&, width: i64, height: i64, pixels: const u8[:],
               srgb: bool = true) -> i32, const u8[:] {
    if !file_format::texture_size(width, height) || pixels.len != width * height * 3 {
        return -1, "expected three RGB bytes per pixel";
    }
    return texture::from_bytes(s,width,height,pixels,srgb,3);
}

fn texture_rgba(s: Scene&, width: i64, height: i64, pixels: const u8[:],
                srgb: bool = true) -> i32, const u8[:] {
    if !file_format::texture_size(width,height) || pixels.len != width*height*4 {
        return -1,"expected four RGBA bytes per pixel";
    }
    return texture::from_bytes(s,width,height,pixels,srgb,4);
}

fn texture::from_bytes(s: Scene&, width: i64, height: i64, pixels: const u8[:],
                       srgb: bool, channels: i64) -> i32, const u8[:] {
    var curve: f32[256] = [0.0; 256];
    for &c, i in curve {
        let x: f32 = i / 255.0;
        c = if !srgb { x } else if x <= 0.04045 { x / 12.92 }
            else { trig::pow((x + 0.055) / 1.055, 2.4) };
    }
    let id = texture::image(s, width, height);
    let first = s.texels.len;
    var masked = false;
    for i in width * height {
        let j = channels * i;
        if channels == 4 && pixels[j+3] != 255 { masked = true; }
        s.texels.push(v(curve[pixels[j]], curve[pixels[j + 1]], curve[pixels[j + 2]]));
    }
    // Only non-opaque images need an extra plane. Keeping alpha beside
    // the RGB data lets file-backed maps share the usual borrowed range.
    if masked {
        s.textures[id] = Texture.Image { first,width,height,true };
        for i in width*height {
            let a: f32 = pixels[4*i+3]/255.0;
            s.texels.push(v(a,a,a));
        }
    }
    return id, "";
}

// Failed reads leave the texture list and pixel data untouched.
fn load_texture(s: Scene&, path: const u8[:], srgb: bool = true) -> i32, const u8[:] {
    if file_format::has_suffix(path, ".pfm") || file_format::has_suffix(path, ".hdr")
        || file_format::has_suffix(path, ".rgbe") {
        var pixels: float3[>..] = [];
        let w, h, err = load_hdr(path, pixels);
        if err.len != 0 { return -1, err; }
        return texture_linear(s, w, h, pixels);
    }
    var bytes: u8[>..] = [];
    if file_format::has_suffix(path,".png") {
        var data: u8[>..] = [];
        if !read_file(path,data) { return -1,"unable to read RGB texture"; }
        let w,h,issue = png::decode(data,bytes,true);
        if issue.len != 0 { return -1,issue; }
        return texture_rgba(s,w,h,bytes,srgb);
    }
    let w, h, err = load_rgb(path, bytes);
    if err.len != 0 { return -1, err; }
    return texture_rgb(s, w, h, bytes, srgb);
}

fn load_environment(s: Scene&, path: const u8[:], rotation: f32 = 0.0,
                    strength: f32 = 1.0) -> const u8[:] {
    if !is_finite(rotation) || !is_finite(strength) || strength < 0.0 {
        return "invalid environment rotation or strength";
    }
    let id, err = load_texture(s, path);
    if err.len != 0 { return err; }
    s.environment_texture = id;
    s.environment_rotation = rotation;
    s.environment_strength = strength;
    return "";
}

// Fold before scaling. At a mirror seam the reflected neighbour is the
// edge texel itself, just as at a clamped edge. Only repeat crosses it.
fn texture::coordinate(t: f32, wrap: i32) -> f32 {
    if wrap == 10497 { return fract(t); }
    if wrap == 33071 { return clamp(t,0.0,1.0); }
    // Avoid subtracting from one twice. That can round the last
    // representable value below a nearest-texel boundary up to it.
    let x = abs(t);
    let p = x-2.0*floor(0.5*x);
    if p <= 1.0 { p } else { 2.0-p }
}

fn texture::filtered(pixels: const float3[:], first: i64, width: i64, height: i64,
                     uv: float2, sampler: TextureSampler, minifying: bool = false) -> float3 {
    let u = coordinate(uv.x,sampler.wrap_s)*width;
    let v0 = coordinate(uv.y,sampler.wrap_t)*height;
    let mode = if minifying { sampler.minify } else { sampler.mag };
    if mode == 9728 || mode == 9984 || mode == 9986 {
        let i = min(floor(u) as i64,width-1);
        let j = min(floor(v0) as i64,height-1);
        return pixels[first+j*width+i];
    }
    let x = if sampler.wrap_s == 10497 { u-0.5 } else { clamp(u-0.5,0.0,width-1.0) };
    let y = if sampler.wrap_t == 10497 { v0-0.5 } else { clamp(v0-0.5,0.0,height-1.0) };
    let ix = floor(x) as i64;
    let iy = floor(y) as i64;
    let left = if ix < 0 { width-1 } else { ix };
    let top = if iy < 0 { height-1 } else { iy };
    let right = if left+1 < width { left+1 } else if sampler.wrap_s == 10497 { 0 } else { left };
    let bottom = if top+1 < height { top+1 } else if sampler.wrap_t == 10497 { 0 } else { top };
    let row0 = first + top * width;
    let row1 = first + bottom * width;
    let a = lerp(pixels[row0+left],pixels[row0+right],x-ix);
    let b = lerp(pixels[row1+left],pixels[row1+right],x-ix);
    lerp(a,b,y-iy)
}

// Panorama longitude wraps and latitude stops at the poles.
fn texture::bilinear(pixels: const float3[:], first: i64, width: i64, height: i64,
                     uv: float2, panorama: bool) -> float3 {
    filtered(pixels,first,width,height,uv,TextureSampler { wrap_t: if panorama { 33071 } else { 10497 } })
}

fn environment_color(s: const Scene&, dir: float3) -> float3 {
    if s.environment_texture < 0 || !finite3(dir) || dir == float3_0 { return s.environment; }
    match s.textures[s.environment_texture] {
        Image img => {
            let longitude = trig::atan2(dir.x, -dir.z);
            let latitude = trig::atan2(dir.y, sqrt(dir.x * dir.x + dir.z * dir.z));
            let uv = float2 { 0.5 + (longitude + s.environment_rotation) * 0.15915494309,
                              0.5 - latitude * 0.31830988618 };
            return texture::bilinear(image_pixels(s,s.environment_texture), img.first, img.width, img.height, uv, true)
                   * s.environment_strength;
        },
        Procedural _ => { return s.environment; },
    }
}

// Cubic interpolation of deterministic lattice values. The hash is a
// function of cell coordinates and seed, independent of sampling order.
fn texture::noise(p: float3, seed: u32) -> f32 {
    let x = floor(p.x);
    let y = floor(p.y);
    let z = floor(p.z);
    let u = p.x - x;
    let v0 = p.y - y;
    let w = p.z - z;
    let sx = u*u*(3.0 - 2.0*u);
    let sy = v0*v0*(3.0 - 2.0*v0);
    let sz = w*w*(3.0 - 2.0*w);
    let dx: u32 = 0x9e3779b9;
    let dy: u32 = 0x85ebca77;
    let dz: u32 = 0xc2b2ae3d;
    let key = seed + ((x as! i64) as! u32) * dx
                   + ((y as! i64) as! u32) * dy
                   + ((z as! i64) as! u32) * dz;
    let a = lerp(uniform(key), uniform(key + dx), sx);
    let b = lerp(uniform(key + dy), uniform(key + dy + dx), sx);
    let c = lerp(uniform(key + dz), uniform(key + dz + dx), sx);
    let d = lerp(uniform(key + dz + dy), uniform(key + dz + dy + dx), sx);
    return lerp(lerp(a, b, sy), lerp(c, d, sy), sz);
}

fn texture::cloud(p: float3, seed: u32) -> f32 {
    let a = noise(p, seed);
    let b = noise(p * 2.03, seed + 1);
    let c = noise(p * 4.07, seed + 2);
    let d = noise(p * 8.19, seed + 3);
    return 0.54*a + 0.26*b + 0.14*c + 0.06*d;
}

fn texture::marble(p: float3, seed: u32, warp: f32) -> f32 {
    let fold = cloud(p * 1.65, seed) - 0.5;
    let axis = 0.82*p.x + 0.39*p.y + 0.61*p.z;
    let striation = abs(trig::sin(3.14159265 * (axis + warp * 1.75 * fold)));
    let feather = noise(p * 19.0, seed + 12);
    let width = 0.06 + 0.15 * feather;
    let vein = max(0.0, 1.0 - striation / width);
    return clamp(0.04 + 0.1 * fold + 0.12 * (1.0 - striation) + 0.75 * vein * vein, 0.0, 1.0);
}

// Growth rings run along Y. A low-frequency warp bends them. The higher
// frequency noise is stretched in the same direction to suggest fibers.
fn texture::wood(p: float3, seed: u32, warp: f32) -> f32 {
    let bend = cloud(p * v(1.7, 0.48, 1.7), seed) - 0.5;
    let r = sqrt(p.x * p.x + p.z * p.z);
    let rings = 9.0 * r + 2.2 * warp * bend;
    let phase = 0.5 + 0.5 * trig::cos(6.28318531 * rings);
    let fibers = noise(p * v(75, 4, 75), seed + 5);
    let late = phase * phase;
    return clamp(0.52 + 0.46 * fibers + 0.22 * bend - 0.53 * late * late, 0.0, 1.0);
}

fn texture::pattern(t: Pattern, uv: float2, position: float3) -> float3 {
    let uv_space = t.use_uv || t.kind == PatternKind.Checker;
    let coord = if uv_space { v(uv.x, uv.y, 0) } else { position };
    let p = coord * t.scale + t.offset;
    // At 2^24 an f32 can no longer resolve adjacent lattice coordinates.
    // Keep out-of-range values away from the floor-to-integer conversions.
    if !(abs(p.x) < 16777216.0 && abs(p.y) < 16777216.0 && abs(p.z) < 16777216.0) {
        return t.a;
    }
    let factor = match t.kind {
        Checker => if (fract(p.x) < 0.5) == (fract(p.y) < 0.5) { 0.0 } else { 1.0 },
        Noise => cloud(p, t.seed),
        Marble => marble(p, t.seed, t.warp),
        Wood => wood(p, t.seed, t.warp),
    };
    if !is_finite(factor) { return t.a; }
    return lerp(t.a, t.b, factor);
}

fn texture::transform_uv(m: const Material&, uv: float2) -> float2 {
    var q = uv * m.uv_scale;
    if m.uv_rotation != 0.0 {
        let c = trig::cos(m.uv_rotation);
        let sn = trig::sin(m.uv_rotation);
        q = float2 { c*q.x - sn*q.y, sn*q.x + c*q.y };
    }
    q
}

fn texture::sample(s: const Scene&, index: i32, uv: float2, p: float3) -> float3 {
    match s.textures[index] {
        Image img => filtered(image_pixels(s,index),img.first,img.width,img.height,uv,img.sampler),
        Procedural proc => pattern(proc.pattern, uv, p),
    }
}

fn material_color(s: const Scene&, m: const Material&, uv: float2, p: float3) -> float3 {
    if m.texture < 0 { return m.albedo; }
    let q = texture::transform_uv(m,uv) + m.uv_offset;
    if !texture::finite2(q) { return m.albedo; }
    m.albedo * texture::sample(s,m.texture,q,p)
}

// Mesh-space estimate for interchange and picking. The ray tracer
// measures the path through the mesh, even at a zero-valued texel.
fn material_thickness(s: const Scene&, m: const Material&, pt: const SamplePoint&) -> f32 {
    if m.thickness_texture < 0 { return m.thickness; }
    let uv = if m.uv_sets.thickness == 1 { pt.uv1 } else { pt.uv };
    let q = texture::transform_uv(m,uv)+m.uv_offset;
    if !texture::finite2(q) { return m.thickness; }
    m.thickness*clamp(texture::sample(s,m.thickness_texture,q,pt.p).y,0,1)
}

struct Pigment {
    albedo: float3, emission: float3, roughness: f32, metallic: f32,
    clearcoat: f32, coat_roughness: f32, transmission: f32, alpha: f32 = 1.0, occlusion: f32 = 1.0,
    anisotropy: f32 = 0, direction: float2 = float2 { 1,0 },
    sheen_color: float3 = float3_0, sheen_roughness: f32 = 0,
    specular: f32 = 1, specular_color: float3 = float3_1,
}

inline fn texture::factors(m: const Material&) -> Pigment {
    Pigment { m.albedo, m.emission, m.roughness, m.metallic, m.clearcoat, m.coat_roughness, m.transmission, m.alpha,
              1.0,m.anisotropy,float2 { 1,0 },m.sheen_color,m.sheen_roughness,m.specular,m.specular_color }
}

fn sample_material(s: const Scene&, m: const Material&, pt: const SamplePoint&,
                   wo: float3 = float3_0) -> Pigment {
    var color = texture::unmarked(s,m,pt,wo);
    if s.decals.len > 0 {
        var ignore = float3_0;
        decal::apply(s,pt,wo,color,ignore);
    }
    color
}

fn texture::unmarked(s: const Scene&, m: const Material&, pt: const SamplePoint&, wo: float3) -> Pigment {
    var sample = if m.projection.space == triplanar::Space.UV { wear::shade(s,m,pt) }
                 else { triplanar::pigment(s,m,pt) };
    if m.shader_id >= 0 { sample = shader::shade(s,m.shader_id,pt,wo,sample); }
    sample.albedo *= xyz(pt.tint);
    if m.unlit_base { sample.emission *= xyz(pt.tint); }
    sample.alpha *= pt.tint.w;
    sample
}

fn sample_material(s: const Scene&, m: const Material&, uv: float2, p: float3) -> Pigment {
    return sample_material(s,m,uv,p,uv);
}

fn sample_material(s: const Scene&, m: const Material&, uv: float2, p: float3, uv1: float2) -> Pigment {
    if m.wear_layer >= 0 || m.shader_id >= 0 {
        let pt = SamplePoint { p,float3_0,uv,float3_0,true,uv1 };
        return sample_material(s,m,pt);
    }
    return texture::from_maps(s,m,uv,p,uv1);
}

fn texture::alpha_factor(s: const Scene&, id: i32, uv: float2) -> f32 {
    match s.textures[id] {
        Image img => {
            if img.alpha {
                let start = img.first+img.width*img.height;
                let a = texture::filtered(image_pixels(s,id),start,img.width,img.height,uv,img.sampler).x;
                return clamp(a,0.0,1.0);
            }
        },
        Procedural _ => {},
    }
    return 1;
}

fn texture::from_maps(s: const Scene&, m: const Material&, uv: float2, p: float3, uv1: float2) -> Pigment {
    var sample = texture::factors(m);
    if m.emission_texture < 0 && !has_fixed_maps(m) { return sample; }
    let first = texture::transform_uv(m,uv) + m.uv_offset;
    let second = if m.uv_sets == (UVSets {}) { first } else { texture::transform_uv(m,uv1)+m.uv_offset };
    if !texture::finite2(first) || !texture::finite2(second) { return sample; }
    let q = if m.uv_sets.base_color == 0 { first } else { second };
    if m.texture >= 0 {
        sample.albedo *= texture::sample(s,m.texture,q,p);
        match s.textures[m.texture] {
            Image img => {
                if img.alpha {
                    sample.alpha *= texture::filtered(image_pixels(s,m.texture),img.first+img.width*img.height,
                                                      img.width,img.height,q,img.sampler).x;
                }
            },
            Procedural _ => {},
        }
    }
    if m.emission_texture >= 0 { sample.emission *= texture::sample(s,m.emission_texture,if m.uv_sets.emission == 0 { first } else { second },p); }
    if m.metallic_roughness_texture >= 0 {
        // glTF packs roughness into green and metalness into blue.
        let packed = texture::sample(s,m.metallic_roughness_texture,if m.uv_sets.metallic_roughness == 0 { first } else { second },p);
        sample.roughness *= clamp(packed.y,0.0,1.0);
        sample.metallic *= clamp(packed.z,0.0,1.0);
    }
    if m.occlusion_texture >= 0 {
        let coords = if m.uv_sets.occlusion == 0 { first } else { second };
        let red = clamp(texture::sample(s,m.occlusion_texture,coords,p).x,0.0,1.0);
        sample.occlusion = 1.0 + m.occlusion_strength*(red-1.0);
    }
    let shared = m.coat_roughness_texture == m.clearcoat_texture && m.uv_sets.coat_roughness == m.uv_sets.clearcoat;
    if m.clearcoat_texture >= 0 {
        let coat = texture::sample(s,m.clearcoat_texture,if m.uv_sets.clearcoat == 0 { first } else { second },p);
        sample.clearcoat *= clamp(coat.x,0.0,1.0);
        if shared {
            sample.coat_roughness *= clamp(coat.y,0.0,1.0);
        }
    }
    if m.coat_roughness_texture >= 0 && !shared {
        sample.coat_roughness *= clamp(texture::sample(s,m.coat_roughness_texture,if m.uv_sets.coat_roughness == 0 { first } else { second },p).y,0.0,1.0);
    }
    if m.transmission_texture >= 0 {
        sample.transmission *= clamp(texture::sample(s,m.transmission_texture,if m.uv_sets.transmission == 0 { first } else { second },p).x,0.0,1.0);
    }
    if m.anisotropy_texture >= 0 {
        let coords = if m.uv_sets.anisotropy == 0 { first } else { second };
        // Reflectance and direction maps can be authored with linear HDR
        // data. Bound their channels before decoding or normalizing.
        let brush = shader::limit(texture::sample(s,m.anisotropy_texture,coords,p));
        let direction = float2 { 2*brush.x-1,2*brush.y-1 };
        if length_sq(direction) > 1e-12 { sample.direction = normalize(direction); }
        sample.anisotropy *= brush.z;
    }
    if m.sheen_color_texture >= 0 {
        let coords = if m.uv_sets.sheen_color == 0 { first } else { second };
        sample.sheen_color *= shader::limit(texture::sample(s,m.sheen_color_texture,coords,p));
    }
    if m.sheen_roughness_texture >= 0 {
        let coords = if m.uv_sets.sheen_roughness == 0 { first } else { second };
        sample.sheen_roughness *= texture::alpha_factor(s,m.sheen_roughness_texture,coords);
    }
    if m.specular_texture >= 0 {
        let coords = if m.uv_sets.specular == 0 { first } else { second };
        sample.specular *= texture::alpha_factor(s,m.specular_texture,coords);
    }
    if m.specular_color_texture >= 0 {
        let coords = if m.uv_sets.specular_color == 0 { first } else { second };
        sample.specular_color *= shader::limit(texture::sample(s,m.specular_color_texture,coords,p));
    }
    sample
}

// Construct a tangent frame from the mesh's UV gradients. The
// determinant's sign preserves handedness on mirrored UV islands. At a
// pole or collapsed chart fall back to the original shading normal.
fn mapped_normal(s: const Scene&, m: const Material&, w: const World&, id: i32, uv: float2,
                 p: float3, n: float3, wo: float3) -> float3 {
    if m.normal_texture < 0 || m.normal_scale == 0.0 { return n; }
    if m.projection.space != triplanar::Space.UV {
        let face .= w.facets[id];
        let back = dot(n,face.normal) < 0;
        let mapped = triplanar::normal(s,m,face.object,p,if back { -n } else { n });
        // The UV normal path preserves the chart's tangent and bitangent
        // on the reverse side. Reflect only the normal component so the
        // live projection agrees with a bake viewed from either side.
        let oriented = if back { mapped-n*(2*dot(mapped,n)) } else { mapped };
        return if dot(oriented,wo) > 0 { oriented } else { n };
    }
    let q = texture::transform_uv(m,uv) + m.uv_offset;
    if !texture::finite2(q) { return n; }
    let local = texture::sample(s,m.normal_texture,q,p)*2.0 - float3_1;
    let result,valid = texture::apply_normal(m,w,id,n,wo,local);
    result
}

// Report whether the tangent frame exists. A perfectly valid UV
// gradient can still be parallel to an authored vertex normal.
fn texture::apply_normal(m: const Material&, w: const World&, id: i32, n: float3,
                         wo: float3, local: float3) -> float3,bool {
    let f = w.facets[id].idx;
    let a .= w.vertices[f.x];
    let b .= w.vertices[f.y];
    let c .= w.vertices[f.z];
    let second = m.uv_sets.normal == 1;
    let u = if second { w.uvs1[f.y]-w.uvs1[f.x] } else { b.uv-a.uv };
    let v0 = if second { w.uvs1[f.z]-w.uvs1[f.x] } else { c.uv-a.uv };
    let det = u.x*v0.y - u.y*v0.x;
    if abs(det) < 1.0e-20 || !is_finite(det) { return n,false; }
    let side: f32 = if det < 0.0 { -1.0 } else { 1.0 };
    let t = (b.p-a.p)*v0.y - (c.p-a.p)*u.y;
    let tangent = unit(t - n*dot(t,n))*side;
    if !finite3(tangent) || length_sq(tangent) < 0.5 { return n,false; }
    let bitangent = cross(n,tangent) * (if dot(n,w.facets[id].normal) < 0.0 { -side } else { side });
    let mapped = unit((tangent*local.x + bitangent*local.y)*m.normal_scale + n*local.z);
    if !finite3(mapped) || dot(mapped,n) <= 0.0 || dot(mapped,wo) <= 0.0 { return n,true; }
    return mapped,true;
}

// Evaluate a wear texture in local coordinates. Procedural patterns can
// then cover several UV islands without a seam or slide during motion.
fn wear::weight(s: const Scene&, layer: const wear::Layer&, pt: const SamplePoint&) -> f32 {
    let mask .= layer.mask;
    var c = float4_1;
    if mask.vertex {
        c = pt.tint;
    } else if mask.texture >= 0 {
        let q = (if mask.uv_set == 1 { pt.uv1 } else { pt.uv }) + float2 { mask.offset.x,mask.offset.y };
        let id = mask.texture;
        match s.textures[id] {
            Image img => {
                let pixels = image_pixels(s,id);
                if mask.channel == ScalarChannel.Alpha {
                    if img.alpha {
                        c.w = texture::filtered(pixels,img.first+img.width*img.height,img.width,img.height,q,img.sampler).x;
                    }
                } else {
                    let rgb0 = texture::filtered(pixels,img.first,img.width,img.height,q,img.sampler);
                    c = float4 { rgb0.x,rgb0.y,rgb0.z,1 };
                }
            },
            Procedural proc => {
                let t = s.instances[layer.owner].transform;
                let local = rotate(conjugate(normalize(t.rotation)),pt.p-t.translation)/t.scale;
                let p = texture::pattern(proc.pattern,q,local+mask.offset);
                c = float4 { p.x,p.y,p.z,1 };
            },
        }
    }
    let raw = match mask.channel { Red => c.x, Green => c.y, Blue => c.z, Alpha => c.w };
    let value = clamp(raw,0.0,1.0);
    mask.amount * (if mask.invert { 1.0-value } else { value })
}

// Mix the material responses, then apply COLOR_0 once in sample_material.
// Only the paint's color and two scalar finish channels participate.
fn wear::shade(s: const Scene&, m: const Material&, pt: const SamplePoint&) -> Pigment {
    var mixed = texture::from_maps(s,m,pt.uv,pt.p,pt.uv1);
    if m.wear_layer < 0 { return mixed; }
    let layer .= s.wear_layers[m.wear_layer];
    let w = weight(s,layer,pt);
    if w == 0 { return mixed; }
    let b = texture::from_maps(s,s.materials[layer.exposed],pt.uv,pt.p,pt.uv1);
    if w == 1 {
        mixed.albedo = b.albedo;
        mixed.roughness = b.roughness;
        mixed.metallic = b.metallic;
    } else {
        mixed.albedo = lerp(mixed.albedo,b.albedo,w);
        mixed.roughness += w*(b.roughness-mixed.roughness);
        mixed.metallic += w*(b.metallic-mixed.metallic);
    }
    mixed
}

fn surface_albedo(s: const Scene&, m: const Material&, pt: const SamplePoint&, wo: float3 = float3_0) -> float3 {
    if s.decals.len > 0 || m.projection.space != triplanar::Space.UV || m.wear_layer >= 0 || m.shader_id >= 0 { return sample_material(s,m,pt,wo).albedo; }
    xyz(pt.tint)*material_color(s,m,if m.uv_sets.base_color == 1 { pt.uv1 } else { pt.uv },pt.p)
}
