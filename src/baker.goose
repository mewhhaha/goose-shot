// One chart walk for color, emissive and packed scalar maps. Keep
// factors and vertex paint outside the maps for ordinary glTF consumers.
namespace baker;
import .bake_texture;
import .interchange;

struct Channels {
    color: bool = true, emission: bool = true,
    roughness: bool = true, metallic: bool = true, occlusion: bool = false, normal: bool = false,
}
struct Settings {
    width: i64 = 512, height: i64 = 512, padding: i64 = 4,
    uv_set: u8 = 0, channels: Channels = Channels {},
}
struct Point {
    instance_id: i64, face: i64, local: float3, surface: SamplePoint,
}
struct Maps {
    color: float3 = float3_1, emission: float3 = float3_1,
    roughness: f32 = 1, metallic: f32 = 1, occlusion: f32 = 1, alpha: f32 = 1,
    normal: float3 = float3_0, // world-space shading normal, before tangent encoding
}

root struct Target {
    mask: u8[>..] = [], covered: i64 = 0,
    color: float3[>..] = [], alpha: float3[>..] = [],
    emission: float3[>..] = [], orm: float3[>..] = [], normal: float3[>..] = [],
}

fn dimensions(cfg: Settings) -> const u8[:] {
    let c = cfg.channels;
    if cfg.uv_set > 1 { return "bake needs UV set 0 or 1"; }
    if !file_format::texture_size(cfg.width,cfg.height) || cfg.padding < 0 { return "invalid bake size or padding"; }
    let streams = (if c.normal { 1 } else { 0 })+(if c.color { 2 } else { 0 })+(if c.emission { 1 } else { 0 })+
                  (if c.roughness || c.metallic || c.occlusion { 1 } else { 0 });
    if streams == 0 { return "choose at least one bake channel"; }
    if cfg.width*cfg.height*(12*streams+6) > 1073741824 { return "texture bake exceeds 1 GiB working budget"; }
    ""
}

fn channel_error(m: const Material&, count: i64) -> const u8[:] {
    if m.texture < -1 || m.texture >= count { return "invalid base color texture"; }
    if m.emission_texture < -1 || m.emission_texture >= count { return "invalid emission texture"; }
    if m.metallic_roughness_texture < -1 || m.metallic_roughness_texture >= count {
        return "invalid roughness and metallic texture";
    }
    if m.occlusion_texture < -1 || m.occlusion_texture >= count { return "invalid occlusion texture"; }
    ""
}

// Sample texture multipliers independently. Dividing shaded colors by
// their factors would lose every channel whose multiplier happens to be 0.
fn inputs(s: const Scene&, m: const Material&, pt: const SamplePoint&) -> Maps {
    var factors = m;
    factors.albedo = float3_1;
    factors.emission = float3_1;
    factors.roughness = 1;
    factors.metallic = 1;
    factors.occlusion_strength = 1;
    factors.alpha = 1;
    let q = if factors.projection.space == triplanar::Space.UV {
        texture::from_maps(s,factors,pt.uv,pt.p,pt.uv1)
    } else { triplanar::pigment(s,factors,pt) };
    let color = if m.unlit_base { q.emission } else { q.albedo };
    Maps { color,q.emission,q.roughness,q.metallic,q.occlusion,q.alpha }
}

fn bounded(c: float3) -> bool {
    asset::fraction(c.x) && asset::fraction(c.y) && asset::fraction(c.z)
}

fn store(dst: Target&, cfg: Settings, i: i64, original: Maps, value: Maps) -> const u8[:] {
    let c = cfg.channels;
    if c.color {
        if !bounded(value.color) { return "base color sample outside [0,1]"; }
        if !asset::fraction(value.alpha) { return "base color alpha outside [0,1]"; }
        dst.color[i] = value.color;
        if value.alpha != 1 {
            if dst.alpha.len == 0 { dst.alpha.resize(dst.mask.len,float3_1); }
            dst.alpha[i] = rgb(value.alpha);
        }
    }
    if c.emission {
        if !bounded(value.emission) { return "emission map outside [0,1], put intensity in the emission factor"; }
        dst.emission[i] = value.emission;
    }
    if c.normal { dst.normal[i] = value.normal; }
    if dst.orm.len > 0 {
        let r = if c.occlusion { value.occlusion } else { 1.0 };
        let g = if c.roughness { value.roughness } else if c.metallic { original.roughness } else { 1.0 };
        let b = if c.metallic { value.metallic } else if c.roughness { original.metallic } else { 1.0 };
        if !asset::fraction(r) { return "occlusion sample outside [0,1]"; }
        if !asset::fraction(g) { return "roughness sample outside [0,1]"; }
        if !asset::fraction(b) { return "metallic sample outside [0,1]"; }
        dst.orm[i] = v(r,g,b);
    }
    dst.mask[i] = 1;
    dst.covered++;
    ""
}

struct Corner {
    x: f64, y: f64, local: float3, point: float3, normal: float3, uv: float2, uv1: float2, tint: float4,
    linear: float3, // transformed before translation, for stable edge directions
    tangent: float4 = float4_0, replacement: float4 = float4_0,
}

fn placed(frame: const float4[:], i: i64, rot: floatq, scale: float3) -> float4 {
    if frame.len == 0 { return float4_0; }
    let t = frame[i];
    let d = unit(rotate(rot,xyz(t)*scale));
    let flip = scale.x*scale.y*scale.z < 0;
    float4 { d.x,d.y,d.z,if flip { -t.w } else { t.w } }
}

fn corner(s: const Scene&, mesh: MeshRange, transform: Transform, id: i32, cfg: Settings,
          current: const float4[:] = [], next: const float4[:] = []) -> Corner {
    let pos = s.positions[id];
    let uv = s.uvs[id];
    let uv1 = if mesh.has_uv1 { s.uvs1[id] } else { uv };
    let tint = if mesh.has_color { s.colors[id] } else { float4_1 };
    let dest = if cfg.uv_set == 1 { uv1 } else { uv };
    let rot = normalize(transform.rotation);
    let linear = rotate(rot,pos*transform.scale);
    let p = linear+transform.translation;
    let n = unit(rotate(rot,s.normals[id]/transform.scale));
    let tangent = placed(current,id-mesh.first_vertex,rot,transform.scale);
    let replacement = placed(next,id-mesh.first_vertex,rot,transform.scale);
    Corner { (dest.x as f64)*cfg.width-0.5,(dest.y as f64)*cfg.height-0.5,pos,p,n,uv,uv1,tint,linear,tangent,replacement }
}

// A flat texture in one chart can have a different direction in the
// destination chart. Build each frame in world space before converting.
struct Axes { du: float3 = float3_0, sign: f32 = 0 }

fn axes(a: Corner, b: Corner, c: Corner, second: bool, mirror: bool) -> Axes {
    let u = if second { b.uv1-a.uv1 } else { b.uv-a.uv };
    let v0 = if second { c.uv1-a.uv1 } else { c.uv-a.uv };
    let det = u.x*v0.y-u.y*v0.x;
    if abs(det) < 1e-20 || !is_finite(det) { return Axes {}; }
    let side: f32 = if det < 0 { -1 } else { 1 };
    let du = ((b.linear-a.linear)*v0.y-(c.linear-a.linear)*u.y)*side;
    Axes { du,if mirror { -side } else { side } }
}

fn tangent_frame(var ax: Axes, pt: const SamplePoint&) -> Basis {
    if pt.tangent.w != 0 { ax = Axes { xyz(pt.tangent),if pt.tangent.w < 0 { -1 } else { 1 } }; }
    let n = pt.n;
    let t = unit(ax.du-n*dot(n,ax.du));
    let sign = if dot(n,pt.g) < 0 { -ax.sign } else { ax.sign };
    Basis { t,cross(n,t)*sign,n }
}

fn read_normal(s: const Scene&, m: const Material&, pt: const SamplePoint&, ax: Axes) -> float3 {
    if m.normal_texture < 0 || m.normal_scale == 0 { return pt.n; }
    if m.projection.space != triplanar::Space.UV { return triplanar::normal(s,m,pt.object,pt.p,pt.n); }
    let uv = if m.uv_sets.normal == 1 { pt.uv1 } else { pt.uv };
    let q = texture::transform_uv(m,uv)+m.uv_offset;
    if !texture::finite2(q) || (ax.sign == 0 && pt.tangent.w == 0) { return pt.n; }
    let p = texture::sample(s,m.normal_texture,q,pt.p)*2-float3_1;
    let frame = tangent_frame(ax,pt);
    let n = unit(world_axes(frame,v(p.x*m.normal_scale,p.y*m.normal_scale,p.z)));
    if !finite3(n) || dot(n,pt.n) <= 0 { return pt.n; }
    n
}

// Shared edges use an identical top-to-bottom evaluation on both faces.
// Half-open spans assign the top and left edges, never bottom or right.
fn triangle<Paint>(dst: Target&, s: const Scene&, source: const Material&, cfg: Settings,
                   object: i64, face: i64, var a: Corner, var b: Corner, var c: Corner,
                   mirror: bool) -> const u8[:] {
    for h in [a,b,c] {
        if !(h.x >= -0.5 && h.x <= cfg.width-0.5 && h.y >= -0.5 && h.y <= cfg.height-0.5) {
            return "bake UV outside [0,1]";
        }
        if !finite3(h.point) { return "invalid bake position"; }
        let projection .= source.projection;
        if projection.space != triplanar::Space.UV {
            let p = if projection.space == triplanar::Space.Object { h.local } else { h.point };
            if !finite3(p*projection.tiles+projection.offset) { return "non-finite triplanar bake position"; }
        }
    }
    let g = unit(cross(b.linear-a.linear,c.linear-a.linear))*(if mirror { -1.0 } else { 1.0 });
    var target = Axes {};
    var input = Axes {};
    if cfg.channels.normal {
        if a.tangent.w != b.tangent.w || a.tangent.w != c.tangent.w ||
           a.replacement.w != b.replacement.w || a.replacement.w != c.replacement.w {
            return "split the target at mirrored UV seams";
        }
        target = axes(a,b,c,cfg.uv_set == 1,mirror);
        input = axes(a,b,c,source.uv_sets.normal == 1,mirror);
        if target.sign == 0 { return "degenerate normal bake UV triangle"; }
    }
    if a.y > b.y { swap(a,b); }
    if b.y > c.y { swap(b,c); }
    if a.y > b.y { swap(a,b); }
    let bx = b.x-a.x;
    let by = b.y-a.y;
    let cx = c.x-a.x;
    let cy = c.y-a.y;
    let area = bx*cy-by*cx;
    if area == 0 { return "degenerate bake UV triangle"; }
    let long_edge = cx/cy;
    let upper = if by == 0 { 0.0 } else { bx/by };
    let lower = if b.y == c.y { 0.0 } else { (c.x-b.x)/(c.y-b.y) };
    for y in (ceil(a.y) as i64)..(ceil(c.y) as i64) {
        let dy = y-a.y;
        let x1 = a.x+dy*long_edge;
        let x2 = if y < b.y { a.x+dy*upper } else { b.x+(y-b.y)*lower };
        let left = ceil(min(x1,x2)) as i64;
        let right = ceil(max(x1,x2)) as i64;
        for x in left..right {
            if x < 0 || x >= cfg.width || y < 0 || y >= cfg.height { return "unstable bake UV span"; }
            let i = y*cfg.width+x;
            if dst.mask[i] != 0 { return "overlapping bake UVs at a texel center"; }
            let dx = x-a.x;
            let u = ((dx*cy-dy*cx)/area) as f32;
            let v0 = ((dy*bx-dx*by)/area) as f32;
            let w: f32 = 1-u-v0;
            let normal = unit(a.normal*w+b.normal*u+c.normal*v0);
            var surface = SamplePoint {
                a.point*w+b.point*u+c.point*v0,if normal == float3_0 { g } else { normal },
                a.uv*w+b.uv*u+c.uv*v0,g,true,a.uv1*w+b.uv1*u+c.uv1*v0,a.tint*w+b.tint*u+c.tint*v0,false,object as i32,
                a.tangent*w+b.tangent*u+c.tangent*v0,
            };
            let point = Point { object,face,a.local*w+b.local*u+c.local*v0,surface };
            var raw = inputs(s,source,surface);
            if cfg.channels.normal { raw.normal = read_normal(s,source,surface,input); }
            var result = Paint(s,point,raw);
            if cfg.channels.normal {
                // A zero replacement selects the destination's triangle
                // gradients, even when the source had a vertex stream.
                surface.tangent = a.replacement*w+b.replacement*u+c.replacement*v0;
                let frame = tangent_frame(target,surface);
                let local = local_axes(frame,unit(result.normal));
                if !finite3(local) || length_sq(frame.x) < 0.5 || local.z <= 0 {
                    return "invalid bake normal or tangent frame";
                }
                result.normal = shader::limit(local*0.5+rgb(0.5));
            }
            let err = store(dst,cfg,i,raw,result);
            if err.len > 0 { return err; }
        }
    }
    ""
}

fn gutter(pixels: float3[:], coverage: const u8[:], cfg: Settings) {
    if pixels.len == 0 { return; }
    var mask: u8[>..] = [];
    mask.append(coverage);
    atlas::dilate(pixels,mask[..],cfg.width,cfg.padding);
}

fn publish(s: Scene&, cfg: Settings, pixels: const float3[:], alpha: const float3[:]) -> i32 {
    let id = s.textures.len as i32;
    s.textures.push(Texture.Image { s.texels.len,cfg.width,cfg.height,alpha.len > 0 });
    s.texels.append(pixels);
    s.texels.append(alpha);
    id
}

fn bake_with<Paint>(s: Scene&, instance_id: i64, var cfg: Settings, var output: Material) -> const u8[:] {
    if output.projection.space != triplanar::Space.UV { return "use triplanar::bake for a projected surface"; }
    if output.shader_id >= 0 { return "use shader::bake for a live graph"; }
    if output.wear_layer >= 0 { return "use wear::bake for a mixed surface"; }
    // KHR_materials_unlit stores one RGBA base map. Its RGB drives
    // emission in the renderer while the same image supplies coverage.
    if output.unlit_base {
        if !cfg.channels.color { return "unlit material baking needs base color"; }
        if !bounded(output.emission) { return "invalid unlit base color factor"; }
        cfg.channels = Channels { emission:false,roughness:false,metallic:false };
    }
    let size = dimensions(cfg);
    if size.len > 0 { return size; }
    if instance_id < 0 || instance_id >= s.instances.len { return "unknown bake instance"; }
    let obj = s.instances[instance_id];
    if obj.original >= 0 { return "reset material variant before baking"; }
    if obj.material < 0 || obj.material >= s.materials.len { return "unknown bake material"; }
    let source = s.materials[obj.material];
    let invalid = channel_error(source,s.textures.len);
    if invalid.len > 0 { return invalid; }
    let problem = asset::check_scene(s);
    if problem.len > 0 { return problem; }
    let texture_error = validate_textures(s);
    if texture_error.len > 0 { return texture_error; }
    let mesh = s.meshes[obj.mesh];
    if cfg.uv_set == 1 && !mesh.has_uv1 { return "missing bake TEXCOORD_1"; }
    let c = cfg.channels;
    let packed = c.roughness || c.metallic;
    let retained = (!c.color && output.texture >= 0) ||
        (!c.emission && !output.unlit_base && output.emission_texture >= 0) ||
        (!c.occlusion && output.occlusion_texture >= 0) || (!packed && output.metallic_roughness_texture >= 0) ||
        (!c.normal && output.normal_texture >= 0) || has_layer_maps(output);
    if retained && (output.uv_scale != float2_1 || output.uv_offset != float2_0 || output.uv_rotation != 0) {
        return "unbaked maps need an identity UV transform";
    }
    if !asset::valid_material(output) || !is_finite(output.normal_scale) { return "invalid bake material factors"; }
    for slot in asset::MAP_SLOTS {
        let map = asset::map_texture(output,slot);
        if map < -1 || map >= s.textures.len { return "invalid output texture index"; }
        let set = asset::map_uv(output,slot);
        if map >= 0 && (set > 1 || (set == 1 && !mesh.has_uv1)) { return "invalid output texture UV set"; }
    }
    var dst = Target {};
    let count = cfg.width*cfg.height;
    dst.mask.resize(count,0);
    if c.color { dst.color.resize(count,float3_0); }
    if c.normal { dst.normal.resize(count,v(0.5,0.5,1)); }
    if c.emission { dst.emission.resize(count,float3_0); }
    if packed || c.occlusion { dst.orm.resize(count,float3_1); }
    let xf = obj.transform;
    let flipped = xf.scale.x*xf.scale.y*xf.scale.z < 0;
    var sets: i32[>..] = [];
    asset::tangent_sets(s,sets);
    var cache = asset::FrameCache {};
    let current,frame_error = asset::current_frame(s,instance_id,sets,cache);
    if frame_error != "" { return frame_error; }
    var replacement = asset::FrameCache {};
    let mixed = asset::mixed_destination(s,obj,sets,cfg.uv_set);
    if c.normal {
        let issue = asset::destination_frame(s,instance_id,cfg.uv_set,mixed,replacement);
        if issue != "" { return issue; }
    }
    let next = if c.normal { asset::destination_view(s,obj,mixed,replacement.values) } else { current };
    for f,j in s.faces[mesh.first_face..mesh.first_face+mesh.face_count] {
        let a = corner(s,mesh,xf,f.x,cfg,current,next);
        let b = corner(s,mesh,xf,f.y,cfg,current,next);
        let d = corner(s,mesh,xf,f.z,cfg,current,next);
        let err = triangle(dst,s,source,cfg,instance_id,j,a,b,d,flipped,Paint);
        if err.len > 0 { return err; }
    }
    if dst.covered == 0 { return "no texel centers covered by bake UVs"; }
    if cfg.padding > 0 && dst.covered < count {
        gutter(dst.color,dst.mask,cfg);
        gutter(dst.alpha,dst.mask,cfg);
        gutter(dst.emission,dst.mask,cfg);
        gutter(dst.normal,dst.mask,cfg);
        gutter(dst.orm,dst.mask,cfg);
    }
    // No publication until the complete chart and all channels pass.
    output.uv_scale = float2_1;
    output.uv_offset = float2_0;
    output.uv_rotation = 0;
    if c.color {
        output.texture = publish(s,cfg,dst.color,dst.alpha);
        output.uv_sets.base_color = cfg.uv_set;
        if output.unlit_base {
            output.emission_texture = output.texture;
            output.uv_sets.emission = cfg.uv_set;
        }
    }
    if c.normal {
        output.normal_texture = publish(s,cfg,dst.normal,[]);
        output.normal_scale = 1;
        output.uv_sets.normal = cfg.uv_set;
    }
    if c.emission {
        output.emission_texture = publish(s,cfg,dst.emission,[]);
        output.uv_sets.emission = cfg.uv_set;
    }
    if dst.orm.len > 0 {
        let id = publish(s,cfg,dst.orm,[]);
        if packed { output.metallic_roughness_texture = id; output.uv_sets.metallic_roughness = cfg.uv_set; }
        if c.occlusion { output.occlusion_texture = id; output.uv_sets.occlusion = cfg.uv_set; }
    }
    let material = atlas::copy_material(s,obj.material,output);
    s.instances[instance_id].material = material;
    if c.normal { asset::bind_frame(s,instance_id,cfg.uv_set,replacement.values); }
    ""
}

fn bake(s: Scene&, instance_id: i64, cfg: Settings = Settings {}) -> const u8[:] {
    if instance_id < 0 || instance_id >= s.instances.len { return "unknown bake instance"; }
    let id = s.instances[instance_id].material;
    if id < 0 || id >= s.materials.len { return "unknown bake material"; }
    let m = s.materials[id];
    if m.wear_layer >= 0 { return "use wear::bake for a mixed surface"; }
    return bake_with(s,instance_id,cfg,m) { scene,pt,raw => raw };
}

fn save(s: Scene&, instance_id: i64, path: const u8[:], cfg: Settings = Settings {}) -> const u8[:] {
    if !file_format::has_suffix(path,".gltf") && !file_format::has_suffix(path,".glb") {
        return "material bake needs a .glb or .gltf destination";
    }
    if instance_id < 0 || instance_id >= s.instances.len { return "unknown bake instance"; }
    let original = s.instances[instance_id];
    let streams = s.tangent_streams.len;
    let tangents = s.tangents.len;
    let names = s.material_names.len;
    let textures = s.textures.len;
    let texels = s.texels.len;
    let issue = bake(s,instance_id,cfg);
    if issue.len > 0 { return issue; }
    let saved = save_scene(s,path);
    if saved.len > 0 {
        s.texels.resize(texels);
        s.textures.resize(textures);
        s.materials.pop();
        s.material_names.resize(names);
        s.instances[instance_id] = original;
        s.tangents.resize(tangents);
        s.tangent_streams.resize(streams);
    }
    saved
}
