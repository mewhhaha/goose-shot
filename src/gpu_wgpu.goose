// A WebGPU frame is seven read-only storage buffers, no code or pointers.
// The same packet feeds wgpu-native and a browser. Keep the layouts paired
// with engine/webgpu/preview.wgsl and inside WebGPU's base limits.
namespace gpu_preview;
import .gpu_refit;
import .gpu_graph;
import .gpu_projection;
import .gpu_optics;
import .gpu_texels;

fn wgpu_limits(s: const Scene&, cfg: Render, area: Window) -> const u8[:] {
    if area.width > 8192 || area.height > 8192 || area.width*area.height > 8388608 {
        return "WebGPU exceeds 8192 per axis or 8,388,608 pixels";
    }
    if cfg.spp > 64 || cfg.bounces > 12 { return "WebGPU supports up to 64 samples and 12 bounces"; }
    if cfg.filter_gloss { return "filtered gloss uses CPU"; }
    // The preview preset keeps its camera samples and denoiser. On GPU
    // evaluate shading per hit rather than sharing it across a CPU tile.
    if shading_rate(cfg) != 1 && !cfg.balanced_preview { return "shared shading uses CPU"; }
    if s.materials.len > 65536 || s.textures.len > 65536 { return "too many WebGPU materials or textures"; }
    if s.lights.len + s.suns.len > 256 { return "WebGPU supports up to 256 lights"; }
    for &m in s.materials {
        let issue = optics_limits(m);
        if issue.len > 0 { return issue; }
    }
    let projection = wgpu_projection_limits(s);
    if projection.len > 0 { return projection; }
    let graph_issue = wgpu_graph_check(s);
    if graph_issue.len > 0 { return graph_issue; }
    let _,smallest = texel_sizes(s);
    if smallest > MAX_WEB_TEXELS { return "WebGPU texels exceed 128 MiB"; }
    var vertices = 0;
    var triangles = 0;
    for item in s.instances {
        let mesh .= s.meshes[item.mesh];
        vertices += mesh.vertex_count;
        triangles += mesh.face_count;
        if vertices > 2097152 || triangles > 2097152 { return "WebGPU mesh exceeds 2,097,152 vertices or faces"; }
    }
    ""
}

fn channel(pass: Pass) -> u32 {
    match pass {
        Beauty => 0, Albedo => 1, Normal => 2, Depth => 3, Object => 4, UV => 5,
        Roughness => 6, Metallic => 7, Emission => 8, Geometric => 9, Position => 10, VertexAlpha => 11,
    }
}

fn lane(v0: float3, w: f32) -> float4 { float4 { v0.x,v0.y,v0.z,w } }
fn flag(value: bool) -> f32 { if value { 1 } else { 0 } }

// Every material takes nine float4s, every texture four. Optional packed
// shader graphs and wear layers follow textures starting at panorama.z.
fn wgpu_maps(s: const Scene&, maps: float4[>..]&, texels: float3[>..]&) -> bool {
    for &m in s.materials {
        let uv = m.uv_sets;
        maps.push(lane(m.albedo,m.roughness));
        maps.push(lane(m.emission,m.metallic));
        maps.push(float4 { normal_f0(m.ior),m.clearcoat,m.coat_roughness,flag(m.unlit_base) });
        maps.push(float4 { m.uv_scale.x,m.uv_scale.y,m.uv_offset.x,m.uv_offset.y });
        maps.push(float4 { trig::cos(m.uv_rotation),trig::sin(m.uv_rotation),m.alpha,if m.alpha_mask { m.alpha_cutoff } else { -1 } });
        maps.push(float4 { map_slot(m.texture,uv.base_color),map_slot(m.emission_texture,uv.emission),
                           map_slot(m.metallic_roughness_texture,uv.metallic_roughness),map_slot(m.normal_texture,uv.normal) });
        maps.push(float4 { map_slot(m.occlusion_texture,uv.occlusion),map_slot(m.clearcoat_texture,uv.clearcoat),
                           map_slot(m.coat_roughness_texture,uv.coat_roughness),flag(m.camera_visible) });
        maps.push(float4 { m.normal_scale,m.occlusion_strength,m.specular,map_slot(m.specular_texture,uv.specular) });
        maps.push(lane(m.specular_color,map_slot(m.specular_color_texture,uv.specular_color)));
    }
    let raw,_ = texel_sizes(s);
    var left = raw;
    for texture,i in s.textures {
        match texture {
            Image img => {
                let offset = texels.len;
                let n = img.width*img.height;
                let planes = if img.alpha { 2 } else { 1 };
                let input = image_pixels(s,i)[img.first..img.first+n*planes];
                // Stop packing as soon as the remaining raw planes fit.
                let pack = offset+left > MAX_WEB_TEXELS && palette_size(n) < n;
                if offset+min(palette_size(n),n)*planes > MAX_WEB_TEXELS { return false; }
                let indexed = pack && palette_image(input,n,texels);
                if !indexed {
                    if offset+input.len > MAX_WEB_TEXELS { return false; }
                    texels.append(input);
                }
                left -= input.len;
                maps.push(float4 { offset,img.width,img.height,flag(img.alpha)+2*flag(indexed) });
                maps.push(float4 { img.sampler.wrap_s,img.sampler.wrap_t,img.sampler.mag,0 });
                maps.push(float4_0);
                maps.push(float4_0);
            },
            Procedural proc => {
                let t = proc.pattern;
                let kind: f32 = match t.kind { Checker => -1, Noise => -2, Marble => -3, Wood => -4 };
                maps.push(lane(t.a,kind));
                maps.push(lane(t.b,t.warp));
                maps.push(lane(t.scale,if t.use_uv { 1 } else { 0 }));
                maps.push(lane(t.offset,binary::f32_of_bits(t.seed)));
            },
        }
    }
    true
}

// Append four vectors per material only when needed. The first three
// describe the grain direction and cloth sheen. The fourth carries
// three scattering radii in world units and the blend weight.
fn wgpu_finish(s: const Scene&, maps: float4[>..]&) -> u32 {
    var used = false;
    for &m in s.materials {
        if m.anisotropy > 0 || m.sheen_color != float3_0 || diffusion_enabled(m) {
            used = true;
            break;
        }
    }
    if !used { return 0; }
    let base = maps.len as u32;
    for &m in s.materials {
        let uv = m.uv_sets;
        maps.push(float4 { m.anisotropy,trig::cos(m.anisotropy_rotation),trig::sin(m.anisotropy_rotation),
                           map_slot(m.anisotropy_texture,uv.anisotropy) });
        maps.push(lane(m.sheen_color,m.sheen_roughness));
        maps.push(float4 { map_slot(m.sheen_color_texture,uv.sheen_color),
                           map_slot(m.sheen_roughness_texture,uv.sheen_roughness),0,0 });
        maps.push(lane(m.subsurface_radius,m.subsurface));
    }
    base
}

// These four optional sections follow the textures in order. Their
// offsets occupy the unused lanes of panorama and the first camera clip.
fn wgpu_settings(s: const Scene&, cfg: Render, maps: float4[>..]&, settings: float4[>..]&) {
    let finish_base = wgpu_finish(s,maps);
    let optics_base = wgpu_optics(s,maps);
    let projection_base = wgpu_pack_projections(s,maps);
    let graph_base = wgpu_graph_pack(s,maps);
    settings.push(lane(s.environment,s.environment_texture+1));
    settings.push(float4 { s.environment_rotation,s.environment_strength,graph_base,projection_base });
    for i in cfg.spp {
        let pixel = pixel_sample(i,cfg.spp,cfg.seed);
        let lens = lens_sample(i,cfg.spp,cfg.seed,balanced_samples(cfg));
        let cam = view(s.camera,cfg.width,cfg.height,pixel,lens);
        settings.push(lane(cam.eye,cam.focal));
        settings.push(lane(cam.forward,flag(cam.orthographic)));
        settings.push(lane(cam.right,cam.cx));
        settings.push(lane(cam.up,cam.cy));
        settings.push(float4 { cam.near,cam.far,0,0 });
    }
    settings[6].z = finish_base;
    settings[6].w = optics_base;
    for &light in s.lights {
        let l = emitter(light);
        settings.push(lane(l.center,l.area));
        settings.push(lane(l.intensity,l.range));
        settings.push(lane(l.u,l.inner_cos));
        settings.push(lane(l.v,l.outer_cos));
        settings.push(lane(l.normal,flag(l.two_sided)));
        settings.push(lane(l.du,flag(l.spot)));
        settings.push(lane(l.dv,flag(light.cast_shadow)));
    }
    for &sun in s.suns {
        let l = solar_disk(sun);
        settings.push(lane(l.frame.x,l.spread));
        settings.push(lane(l.frame.y,l.pdf));
        settings.push(lane(l.frame.z,0));
        settings.push(lane(l.power,0));
    }
}

struct WebVertex { n: float4, uv: float2, uv1: float2, tint: float4, tangent: float4 }

// Keep a reusable tree and a byte-exact snapshot only across linked draws.
// A range can change even when no vertices move (e.g. swapping an image).
struct WebCache {
    repeat: bool,
    cost: f32 = 0,
    lengths: u32[7] = [0; 7],
    lost: bool = false,
    last: u8[>..] = [],
}

// At most one dirty range per binding. Find the first and last differing
// words with slice comparisons, including all bits of floating point data.
fn dirty_range(old: const u8[:], data: const u8[:]) -> i64, i64 {
    if old == data { return 0,0; }
    var start = 0;
    var end = data.len;
    var chunk = 4;
    while chunk < end { chunk *= 2; }
    while chunk >= 4 {
        if start+chunk < end && old[start..start+chunk] == data[start..start+chunk] { start += chunk; }
        if end-chunk > start && old[end-chunk..end] == data[end-chunk..end] { end -= chunk; }
        chunk /= 2;
    }
    return start,end;
}

fn wgpu_draw(state: WebCache&, tree: Tree&, s: const Scene&, var cfg: Render, frame: i64, area: Window,
             pixels: float3[>..]&, alpha: f32[>..]&) -> bool {
    if state.lost { return false; }
    if cfg.pass == Pass.Depth { cfg.spp = 1; }
    let reason = wgpu_limits(s,cfg,area);
    if reason.len > 0 { return fallback(frame,reason); }
    var w = World {};
    bake(w,s);
    if w.facets.len == 0 { return fallback(frame,"no nondegenerate faces"); }
    if state.repeat { wgpu_tree(tree,w,state.cost); }
    else { build_tree(tree,w); }
    var verts: WebVertex[>..] = [];
    for &vert,i in w.vertices {
        let uv1 = if w.uvs1.len == 0 { vert.uv } else { w.uvs1[i] };
        let tint = if w.colors.len == 0 { float4_1 } else { w.colors[i] };
        let tangent = if i < w.tangents.len { w.tangents[i] } else { float4_0 };
        verts.push(WebVertex { lane(vert.n,0),vert.uv,uv1,tint,tangent });
    }
    var maps: float4[>..] = [];
    var texels: float3[>..] = [];
    if !wgpu_maps(s,maps,texels) { return fallback(frame,"WebGPU texels exceed 128 MiB"); }
    // The high bit of the last settings word selects the texture
    // decoder on both full draws and partial updates.
    let raw,_ = texel_sizes(s);
    var lighting: u32 = if raw > MAX_WEB_TEXELS { 0x80000000 } else { 0 };
    for &light in s.lights {
        if emitter(light).area > 0 {
            lighting |= 1;
            if light.cast_shadow { lighting |= 2; }
        }
    }
    for &sun in s.suns { if solar_disk(sun).pdf > 0 { lighting |= 1; } }
    let params: u32[16] = [area.width as u32,area.height as u32,cfg.spp as u32,cfg.bounces as u32,
        area.x as u32,area.y as u32,cfg.width as u32,cfg.seed,
        channel(cfg.pass),if cfg.transparent { 1 } else { 0 },s.lights.len as u32,s.suns.len as u32,
        (s.materials.len*9) as u32,tree.nodes.len as u32,tree.triangles.len as u32,lighting];
    var settings: float4[>..] = [];
    wgpu_settings(s,cfg,maps,settings);
    let buffers = [bytes_of(verts),bytes_of(w.facets),bytes_of(tree.nodes),
                   bytes_of(tree.triangles),bytes_of(maps),bytes_of(texels)];
    var lengths: u32[7] = [0; 7];
    lengths[0] = (bytes_of(params).len+GGX_BYTES.len+bytes_of(settings).len) as u32;
    var size = 28+(lengths[0] as i64);
    for data,i in buffers {
        if data.len > 134217728 { return fallback(frame,"WebGPU buffer exceeds 128 MiB"); }
        size += data.len;
        lengths[i+1] = data.len as u32;
    }
    if size > 402653184 { return fallback(frame,"WebGPU upload exceeds 384 MiB"); }
    var spans: u32[14] = [0; 14];
    spans[1] = lengths[0];
    let update = state.repeat && lengths == state.lengths && size+28 <= 402653184;
    var at = 0;
    var total = 56+(lengths[0] as i64);
    for data,i in buffers {
        var first = 0;
        var last = data.len;
        if update { first,last = dirty_range(state.last[at..at+data.len],data); }
        spans[2*i+2] = first as u32;
        spans[2*i+3] = (last-first) as u32;
        total += last-first;
        at += data.len;
    }
    if update {
        message(7,frame,total);
        write_stdout(bytes_of(spans));
    } else {
        message(4,frame,size);
        write_stdout(bytes_of(lengths));
    }
    write_stdout(bytes_of(params));
    write_stdout(GGX_BYTES[..]);
    write_stdout(bytes_of(settings));
    for data,i in buffers {
        let start = spans[2*i+2] as i64;
        let count = spans[2*i+3] as i64;
        if count > 0 { write_stdout(data[start..start+count]); }
    }
    flush_stdout();
    if state.repeat && (!update || total > 56+(lengths[0] as i64)) {
        state.lengths = lengths;
        state.last.clear();
        for data in buffers { state.last.append(data); }
    }
    let ok = readback(cfg,frame,area.width*area.height,pixels,alpha,true);
    state.lost = !ok;
    ok
}
