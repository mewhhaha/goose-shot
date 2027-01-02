namespace layers;
import .layers_names;
import .frame_render;
import .inspect;
import .subjects;

// The forked row workers only write into guarded, permanently owned
// storage. Copy completed planes to the caller after joining them.
var pages = DepthBuffer {};

struct Layout {
    area: Window, weight: f32, stride: i64 = 1, // sample count
    depth: i64 = 0, normal: i64 = 0, emission: i64 = 0,
    object: i64 = 0, material: i64 = 0,
    objects: i64 = 0, materials: i64 = 0,
}

fn layout(result: const Frame&, cfg: Render, blended: bool) -> Layout {
    let p = result.passes;
    let spp: f32 = cfg.spp;
    var l = Layout { result.area,1.0/spp };
    if p.depth && cfg.spp == 1 && !blended { l.depth = l.stride; l.stride++; }
    if p.normal { l.normal = l.stride; l.stride += 3; }
    if p.emission { l.emission = l.stride; l.stride += 3; }
    if p.object { l.object = l.stride; l.objects = result.object_ranks; l.stride += 2*l.objects; }
    if p.material { l.material = l.stride; l.materials = result.material_ranks; l.stride += 2*l.materials; }
    l
}

fn prepare_pages(cfg: Render&, n: i64) {
    if pages.storage.len < n+2*GUARD {
        grow_blank(pages.storage,n+2*GUARD,blank_depth);
        pages.shared = false;
    }
    if cfg.jobs > 1 && !pages.shared {
        pages.shared = share_depth(pages.storage,4) != 0;
        if !pages.shared { cfg.jobs = 1; }
    }
    clear_blank(pages.storage[GUARD..GUARD+n],blank_depth);
}

// Never silently drop a contributor. A negative count reports overflow
// from this worker without sharing a separate, contended error flag.
fn count(ranks: f32[:], value: f32) {
    if ranks[1] < 0 { return; }
    for i in ranks.len/2 {
        let j = 2*i;
        if ranks[j] == value { ranks[j+1] += 1.0; return; }
        if ranks[j+1] == 0 { ranks[j] = value; ranks[j+1] = 1; return; }
    }
    ranks[1] = -1;
}

inline fn add(dst: f32[:], i: i64, v0: float3) {
    dst[i] += v0.x;
    dst[i+1] += v0.y;
    dst[i+2] += v0.z;
}

fn capture(s: const Scene&, w: const World&, shaders: const Shading&, cam: const View&, band: Band,
           hits: const Visible[:], l: Layout, objects: const f32[:], materials: const f32[:]) {
    let a = l.area;
    for y in max(band.top,a.y)..min(band.end,a.y+a.height) {
        let row = (y-band.top)*cam.width;
        for x in a.x..a.x+a.width {
            let hit = hits[row+x];
            if hit.q == 0 { continue; }
            let start = GUARD + ((y-a.y)*a.width+x-a.x)*l.stride;
            let pixel = pages.storage[start..start+l.stride];
            pixel[0] += 1.0;
            if l.depth != 0 { pixel[l.depth] = 1.0/hit.q; }
            let face .= w.facets[hit.id];
            if l.objects > 0 { count(pixel[l.object..l.object+2*l.objects],objects[face.object]); }
            if l.materials > 0 { count(pixel[l.material..l.material+2*l.materials],materials[face.material]); }
            if l.normal == 0 && l.emission == 0 { continue; }
            let m .= s.materials[face.material];
            let dir = camera_ray(cam,x,y);
            let pt = primary_surface(w,shaders,camera_origin(cam,x,y),dir,hit);
            if l.normal != 0 {
                let uv = if m.uv_sets.normal == 1 { pt.uv1 } else { pt.uv };
                let n = if shaders.mip_active || s.decals.len > 0 { gloss::surface(s,m,w,shaders,hit.id,pt,unit(-dir),shaders.mip_active).normal }
                        else { mapped_normal(s,m,w,hit.id,uv,pt.p,pt.n,-dir,pt.tangent) };
                add(pixel,l.normal,n*l.weight);
            }
            if l.emission != 0 {
                var value = m.emission;
                if s.decals.len > 0 || m.shader_id >= 0 || m.emission_texture >= 0 || (m.unlit_base && w.colors.len > 0) {
                    value = sample_material(s,m,pt,unit(-dir)).emission;
                }
                add(pixel,l.emission,value*l.weight);
            }
        }
    }
}

// Sort by visible sample count, then by unsigned ID bits for stable ties.
fn resolve(dst: float2[:], src: const f32[:], samples: f32) {
    for i in dst.len {
        let value = float2 { src[i*2],src[i*2+1]/samples };
        var j = i;
        while j > 0 {
            let prev = dst[j-1];
            if prev.y > value.y || (prev.y == value.y &&
                    binary::bits_of_f32(prev.x) <= binary::bits_of_f32(value.x)) { break; }
            dst[j] = prev;
            j--;
        }
        dst[j] = value;
    }
}

fn finish(result: Frame&, header: const Frame&, l: Layout, cfg: Render) -> const u8[:] {
    let p = header.passes;
    let a = l.area;
    let n = a.width*a.height;
    let samples: f32 = cfg.spp;
    for i in n {
        let start = GUARD+i*l.stride;
        if p.object && pages.storage[start+l.object+1] < 0 {
            return "too many visible object IDs at one pixel. Increase matte pairs";
        }
        if p.material && pages.storage[start+l.material+1] < 0 {
            return "too many visible material IDs at one pixel. Increase matte pairs";
        }
    }
    result.passes = p;
    result.width = header.width;
    result.height = header.height;
    result.area = a;
    result.transparent = header.transparent;
    result.object_ranks = l.objects;
    result.material_ranks = l.materials;
    result.object_manifest.clear();
    result.material_manifest.clear();
    result.object_manifest.append(header.object_manifest);
    result.material_manifest.append(header.material_manifest);
    result.beauty.clear();
    result.normal.clear();
    result.emission.clear();
    result.depth.clear();
    if p.beauty { result.beauty.resize(n,float3_0); }
    if p.normal { result.normal.resize(n,float3_0); }
    if p.emission { result.emission.resize(n,float3_0); }
    if p.depth { result.depth.resize(n,0); }
    result.coverage.resize(n,0);
    result.objects.resize(n*l.objects,float2_0);
    result.materials.resize(n*l.materials,float2_0);
    for y in a.height {
        let base = GUARD + (y+a.y)*result.width+a.x;
        for x in a.width {
            let i = y*a.width+x;
            let start = GUARD+i*l.stride;
            let v0 = pages.storage[start..start+l.stride];
            result.coverage[i] = v0[0]/samples;
            if p.beauty { result.beauty[i] = color_pages.storage[base+x]; }
            if p.depth { result.depth[i] = if l.depth != 0 { v0[l.depth] } else { depth_pages.storage[base+x] }; }
            if p.normal { result.normal[i] = v(v0[l.normal],v0[l.normal+1],v0[l.normal+2]); }
            if p.emission { result.emission[i] = v(v0[l.emission],v0[l.emission+1],v0[l.emission+2]); }
            if p.object { resolve(result.objects[i*l.objects..(i+1)*l.objects],v0[l.object..],samples); }
            if p.material { resolve(result.materials[i*l.materials..(i+1)*l.materials],v0[l.material..],samples); }
        }
    }
    ""
}

// Keep the camera, sample pattern, transforms, UVs and cutout tests identical.
// Compact only the posed triangles, preserving their instance and material IDs.
fn isolate(w: World&, s: const Scene&, objects: bool, selector: const u8[:]) -> const u8[:] {
    var selected = -1;
    var active: bool[>..] = [];
    if objects {
        var table = subject::Index {};
        let issue = subject::index_scene(table,s);
        if issue.len != 0 { return issue; }
        selected = subject::resolve(table,s,selector);
        if selected == -2 { return "ambiguous object for --matte-solo, use a unique path from --scout --json"; }
    } else {
        for &m,i in s.materials { active.push(material_name(s,i) == selector); }
    }
    bake(w,s);
    var n = 0;
    for face in w.facets {
        let keep = if objects { face.object == selected } else { active[face.material] };
        if keep {
            w.facets[n] = face;
            n++;
        }
    }
    while w.facets.len > n { w.facets.pop(); }
    ""
}

fn render(result: Frame&, s: const Scene&, var cfg: Render, passes: Passes = Passes {},
          crop: Window = Window {}, paths: bool = false, solo: const u8[:] = "") -> const u8[:] {
    let area = if crop == (Window {}) { Window { 0,0,cfg.width,cfg.height } } else { crop };
    if paths && !passes.object { return "matte paths require an object layer"; }
    if solo.len > 0 && !single_matte(passes) { return "isolating a subject requires a single matte layer"; }
    let invalid = check(cfg.width,cfg.height,area,passes);
    if invalid.len > 0 { return invalid; }
    if cfg.jobs < 1 || cfg.jobs > 64 || cfg.spp < 1 || cfg.spp > 65536 ||
       cfg.bounces < 1 || cfg.bounces > 64 { return "invalid samples, bounces or workers"; }
    let issue = ::validate(s);
    if issue.len > 0 { return issue; }
    var out = Frame { width: cfg.width,height: cfg.height,area: area,passes: passes,transparent: cfg.transparent };
    var objects = Names {};
    var materials = Names {};
    let slots = min(passes.pairs*2,cfg.spp);
    if passes.object {
        let err = object_names(objects,out.object_manifest,s,paths);
        if err.len > 0 { return err; }
        out.object_ranks = min(slots,objects.ids.len);
    }
    if passes.material {
        let err = material_names(materials,out.material_manifest,s);
        if err.len > 0 { return err; }
        out.material_ranks = min(slots,materials.ids.len);
    }
    let l = layout(out,cfg,blended_scene(s));
    prepare_pages(cfg,area.width*area.height*l.stride);
    var world = World {};
    var tree = Tree {};
    var grid = ShadowGrid {};
    var shaders = Shading {};
    cfg.pass = if passes.beauty { Pass.Beauty } else { Pass.Normal };
    if solo.len > 0 {
        let err = isolate(world,s,passes.object,solo);
        if err.len > 0 { return err; }
        plan_camera(s,cfg,world,shaders);
        prepare_masks(tree,world,s);
    } else { prepare(s,cfg,world,tree,grid,film_energy,shaders); }
    expose_samples(s,world,tree,grid,film_energy,shaders,cfg,area,passes.beauty,true) { cam,band,hits =>
        capture(s,world,shaders,cam,band,hits,l,objects.ids,materials.ids);
    };
    // Depth is defined at the center ray. With jitter or blended surfaces
    // run the same depth-only raster step as the standalone depth pass.
    if passes.depth && l.depth == 0 {
        cfg.pass = Pass.Depth;
        if shaders.offsets.len == 0 { plan_camera(s,cfg,world,shaders); }
        let cam = view(s.camera,cfg.width,cfg.height);
        render_depth(shaders.plan,shaders.offsets,shaders.order,cam,cfg.jobs,area,tree);
    }
    finish(result,out,l,cfg)
}
