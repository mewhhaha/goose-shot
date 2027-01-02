// Optional preview host. The film evaluates and validates each pose, bakes
// world vertices, builds a point-light index, then sends one bounded frame.
// Output development, CPU fallback and publication remain in Goose.
namespace gpu_preview;
import .render;
import os;
import binary;

enum Link { Off, CPU, Device, Wgpu }

// Preflight a validated scene before launching a one-sample preview.
fn compatible(s: const Scene&, cfg: Render) -> const u8[:] {
    if cfg.width < 1 || cfg.height < 1 || cfg.width > 8192 || cfg.height > 8192 ||
       cfg.width*cfg.height > 8388608 { return "preview exceeds 8192 per axis or 8,388,608 pixels"; }
    if cfg.pass != Pass.Beauty && cfg.pass != Pass.Depth { return "preview supports beauty and depth"; }
    if cfg.spp != 1 || cfg.bounces != 1 || cfg.transparent {
        return "preview needs one sample, one bounce and opaque output";
    }
    if shading_rate(cfg) != 1 { return "shared shading uses CPU"; }
    if cfg.filter_gloss { return "filtered gloss uses CPU"; }
    if s.decals.len != 0 { return "projected decals use CPU"; }
    if s.lights.len != 1 || !unbounded_point(s.lights[0]) || s.suns.len != 0 {
        return "preview needs exactly one point light without a cone or range limit";
    }
    if s.environment_texture >= 0 { return "environment textures use CPU"; }
    if s.screen_passes.len != 0 { return "custom screen passes use CPU"; }
    if s.materials.len > 65536 { return "too many preview materials"; }
    for &m in s.materials {
        if m.projection.space != triplanar::Space.UV { return "triplanar textures use CPU"; }
        if m.shader_id >= 0 || m.wear_layer >= 0 { return "shader graphs and wear use CPU"; }
        if !m.camera_visible || m.alpha_mask || m.alpha_blend || m.transmission != 0 { return "visibility masks and transmission use CPU"; }
        if m.normal_texture >= 0 || m.occlusion_texture >= 0 || has_layer_maps(m) {
            return "normal, occlusion and layer maps use CPU";
        }
        if custom_specular(m) { return "dielectric reflection controls use CPU"; }
        if m.thickness >= 0 { return "material volumes use CPU"; }
        if diffusion_enabled(m) || m.anisotropy > 0 || m.sheen_color != float3_0 {
            return "subsurface, anisotropy and sheen use CPU";
        }
    }
    var texels = 0;
    for texture in s.textures {
        match texture {
            Image img => {
                if img.sampler.wrap_s != 10497 || img.sampler.wrap_t != 10497 ||
                   (img.sampler.mag != 9729 && img.sampler.mag != -1) {
                    return "custom texture samplers use CPU";
                }
                texels += img.width*img.height;
            },
            Procedural _ => { return "procedural textures use CPU"; },
        }
        if texels > 8388608 { return "preview exceeds 8,388,608 texture pixels"; }
    }
    var vertices = 0;
    var triangles = 0;
    for item in s.instances {
        if item.mesh < 0 || item.mesh >= s.meshes.len { return "invalid preview mesh"; }
        let mesh .= s.meshes[item.mesh];
        vertices += mesh.vertex_count;
        triangles += mesh.face_count;
        if vertices > 2000000 || triangles > 2000000 { return "preview exceeds two million vertices or triangles"; }
    }
    ""
}

// Versioned messages on stdout. All scalar fields and array elements are
// little endian. 1 requests OpenGL, 2 reports fallback, 3 marks save,
// 4 requests WebGPU, 5 carries a PPM image, 6 reports a verified reuse.
fn message(kind: u32, frame: i64, size: i64) {
    write_stdout("GSP1");
    write_stdout(bytes_of([kind]));
    write_stdout(bytes_of([frame,size]));
}

fn fallback(frame: i64, reason: const u8[:]) -> bool {
    message(2,frame,reason.len);
    write_stdout(reason);
    flush_stdout();
    false
}

fn complete(frame: i64, start: i64, rendered: i64, used: bool, path: const u8[:] = "") {
    let end = clock_ns();
    message(3,frame,24+path.len);
    write_stdout(bytes_of([rendered-start,end-rendered,if used { 1 } else { 0 }]));
    if path.len > 0 { write_stdout(path); }
    flush_stdout();
}

struct Input { p: float3, n: float3, uv: float2, uv1: float2, tint: float4 }

fn map(images: const float4[:], index: i32, uv_set: u8) -> float4 {
    if index < 0 { return float4_0; }
    var entry = images[index];
    entry.w = uv_set;
    entry
}

fn pack_maps(s: const Scene&, materials: float4[>..]&, texels: float3[>..]&) {
    var images: float4[>..] = [];
    for texture,i in s.textures {
        match texture {
            Image img => {
                images.push(float4 { texels.len,img.width,img.height,0 });
                texels.append(image_pixels(s,i)[img.first..img.first+img.width*img.height]);
            },
            Procedural _ => {},
        }
    }
    for &m in s.materials {
        let a = m.albedo;
        let e = m.emission;
        materials.push(float4 { a.x,a.y,a.z,m.roughness });
        materials.push(float4 { e.x,e.y,e.z,m.metallic });
        materials.push(float4 { normal_f0(m.ior),m.clearcoat,m.coat_roughness,if m.unlit_base { 1 } else { 0 } });
        materials.push(float4 { m.uv_scale.x,m.uv_scale.y,m.uv_offset.x,m.uv_offset.y });
        materials.push(float4 { trig::cos(m.uv_rotation),trig::sin(m.uv_rotation),0,0 });
        materials.push(map(images,m.texture,m.uv_sets.base_color));
        materials.push(map(images,m.emission_texture,m.uv_sets.emission));
        materials.push(map(images,m.metallic_roughness_texture,m.uv_sets.metallic_roughness));
    }
}

// Complete the request before waiting for a response. These arrays are
// ordinary private film memory. No pointer crosses the process boundary.
fn send(s: const Scene&, cfg: Render, frame: i64) -> bool {
    var w = World {};
    bake(w,s);
    if w.facets.len == 0 { return fallback(frame,"no nondegenerate faces"); }
    let light = s.lights[0];
    let size = shadow_resolution(w.facets.len,cfg.width*cfg.height,true);
    var grid = ShadowGrid {};
    // The global lists give the same visibility test without exporting
    // CPU-only per-face shortcuts for particular angular bins.
    shadow_grid(grid,w,light.center,size,false);
    if grid.size == 0 { return fallback(frame,"point shadow index requires CPU BVH"); }
    var vertices: Input[>..] = [];
    for &v0,i in w.vertices {
        let uv1 = if w.uvs1.len == 0 { v0.uv } else { w.uvs1[i] };
        let tint = if w.colors.len == 0 { float4_1 } else { w.colors[i] };
        vertices.push(Input { v0.p,v0.n,v0.uv,uv1,tint });
    }
    var indices: int3[>..] = [];
    var faces: float4[>..] = [];
    for &face in w.facets {
        let n = face.normal;
        indices.push(face.idx);
        faces.push(float4 { n.x,n.y,n.z,face.material });
    }
    var materials: float4[>..] = [];
    var texels: float3[>..] = [];
    pack_maps(s,materials,texels);

    let cam = view(s.camera,cfg.width,cfg.height);
    let params: u32[8] = [cfg.width as u32,cfg.height as u32,if cam.orthographic { 1 } else { 0 },
        grid.size as u32,if grid.planar { 1 } else { 0 },grid.blockers.len as u32,
        grid.list.len as u32,grid.wide.len as u32];
    let values: f32[28] = [cam.focal,cam.near,cam.far,
        cam.eye.x,cam.eye.y,cam.eye.z,cam.right.x,cam.right.y,cam.right.z,
        cam.up.x,cam.up.y,cam.up.z,cam.forward.x,cam.forward.y,cam.forward.z,
        light.center.x,light.center.y,light.center.z,light.intensity.x,light.intensity.y,light.intensity.z,
        s.environment.x,s.environment.y,s.environment.z,grid.sx,grid.sz,grid.tx,grid.tz];
    grid.list.append(grid.wide);
    let sections = [bytes_of(vertices),bytes_of(indices),bytes_of(faces),bytes_of(materials),bytes_of(texels),
                    bytes_of(grid.bins),bytes_of(grid.list),bytes_of(grid.blockers),GGX_BYTES[..]];
    var lengths: u32[9] = [0; 9];
    var bytes = (params.len+values.len+lengths.len)*4;
    for part,i in sections {
        if part.len > 134217728 { return fallback(frame,"preview buffer exceeds 128 MiB"); }
        bytes += part.len;
        lengths[i] = part.len as u32;
    }
    if bytes > 402653184 { return fallback(frame,"preview upload exceeds 384 MiB"); }
    message(1,frame,bytes);
    write_stdout(bytes_of(params));
    write_stdout(bytes_of(values));
    write_stdout(bytes_of(lengths));
    for part in sections { write_stdout(part); }
    flush_stdout();
    true
}

fn receive(bytes: u8[>..]&, n: i64) -> bool {
    bytes.clear();
    while bytes.len < n {
        if !read_stdin(bytes,n-bytes.len) { return false; }
    }
    true
}

inline fn component(data: const u8[:], at: i64) -> f32 {
    binary::f32_of_bits(binary::u32le(data,at))
}

fn exchange(s: const Scene&, cfg: Render, frame: i64, temporal: i64, area: Window, pixels: float3[>..]&) -> bool {
    if temporal != 1 || area.width != cfg.width || area.height != cfg.height {
        return fallback(frame,"cropped or shutter-sampled frames use CPU");
    }
    let reason = compatible(s,cfg);
    if reason.len > 0 { return fallback(frame,reason); }
    if !send(s,cfg,frame) { return false; }
    var unused: f32[>..] = [];
    readback(cfg,frame,cfg.width*cfg.height,pixels,unused,false)
}

// OpenGL returns RGB and axial depth. WebGPU resolves all passes to RGB
// in the shader. Its fourth channel carries the number of camera hits.
fn readback(cfg: Render, frame: i64, n: i64, pixels: float3[>..]&, alpha: f32[>..]&, web: bool) -> bool {
    var response: u8[>..] = [];
    if !receive(response,1) || response[0] != 1 { return false; }
    if !receive(response,n*16) { return false; }
    // The host never grades, chooses file names or publishes final images.
    pixels.resize(n,float3_0);
    for &p,i in pixels {
        let start = i*16;
        let d = component(response,start+12);
        p = if !web && cfg.pass == Pass.Depth { rgb(d) }
            else { v(component(response,start),component(response,start+4),component(response,start+8)) };
        if !finite3(p) || !(d >= 0 && is_finite(d)) || (web && (d > cfg.spp || floor(d) != d)) {
            pixels.clear();
            return fallback(frame,"device returned invalid samples");
        }
    }
    // Validate the entire reply before mutating shutter accumulation.
    if cfg.transparent {
        if alpha.len == 0 { alpha.resize(n,0); }
        for &a,i in alpha { a += component(response,i*16+12); }
    }
    true
}
