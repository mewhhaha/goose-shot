// The raster and path passes share a camera, world, material model and
// visibility convention. The framebuffer contains scene-linear radiance.
import .raster;
import .shadow;
import .bsdf;
import .sampling;
import .point;
import .textures;
import .lights;
import .gloss_filter;

enum Pass { Beauty, Albedo, Normal, Depth, Object, UV, Roughness, Metallic, Emission, Geometric, Position, VertexAlpha }

struct Render {
    width: i64 = 640,
    height: i64 = 360,
    spp: i64 = 4,
    bounces: i64 = 1,
    seed: u32 = 191,
    jobs: i64 = 1,
    pass: Pass = Pass.Beauty,
    depth_range: f32 = 20.0,
    interpolate: bool = true,
    shade_block: i64 = 1,
    balanced_preview: bool = false,
    transparent: bool = false, // camera misses contribute zero to RGBA
    filter_gloss: bool = false,
}

// Exact rendering and data passes always use the full shading rate.
inline fn shading_rate(cfg: Render) -> i64 {
    if cfg.pass == Pass.Beauty && cfg.interpolate && (cfg.shade_block == 2 || cfg.shade_block == 4) {
        return cfg.shade_block;
    }
    1
}

inline fn balanced_samples(var cfg: Render, layered: bool = false) -> bool {
    // Keep a layered preview's aperture samples fixed even when the
    // caller omits beauty to write just the matching mattes.
    if layered { cfg.pass = Pass.Beauty; }
    cfg.balanced_preview && cfg.spp == 4 && shading_rate(cfg) == 4
}

root struct Shading {
    emission_only: bool = false,
    has_emission: bool = false,
    has_fibers: bool = false,
    has_diffusion: bool = false,
    plan: EdgeSetup[>..] = [],
    offsets: i32[>..] = [],
    order: i32[>..] = [],
    lights: Emitter[>..] = [],
    has_panels: bool = false,
    opaque: ShadowPanel[>..] = [],
    suns: SolarDisk[>..] = [],
    has_disk: bool = false,
    patches: Patch[>..] = [],
    terms: Term[>..] = [],
    finishes: Finish[>..] = [],
    mip_active: bool = false, mip_ready: bool = false, mip_stamp: u64 = 0,
    mip_screen: gloss::Screen = gloss::Screen {},
    mip_report: gloss::Report = gloss::Report {},
    mip_links: gloss::Link[>..] = [], mip_levels: gloss::Level[>..] = [],
    mip_pixels: float3[>..] = [],
}

fn plan_camera(s: const Scene&, cfg: Render, w: const World&, shaders: Shading&) {
    shaders.mip_active = cfg.filter_gloss;
    if cfg.filter_gloss {
        let lens = view(s.camera,cfg.width,cfg.height);
        shaders.mip_screen = gloss::camera(lens);
    }
    shaders.offsets.clear();
    if s.camera.ortho_height > 0.0 || s.camera.aperture == 0.0 || cfg.spp == 1 || cfg.pass == Pass.Depth {
        let cam = view(s.camera, cfg.width, cfg.height);
        plan_tiles(w,cam,shaders.plan,shaders.offsets,shaders.order,s.materials);
    }
}

fn camera_setup(s: const Scene&, cfg: Render, w: const World&, lut: Energy&, shaders: Shading&) {
    plan_camera(s,cfg,w,shaders);
    if cfg.pass == Pass.Depth { return; }
    shaders.patches.clear();
    shaders.terms.clear();
    // The gradients for edges u and v are cross(v, normal) and
    // cross(normal, u), scaled by the reciprocal parallelogram area.
    // Scalar products avoid spilling temporary vectors in the Wasm ABI.
    let vertices = w.vertices[..];
    for &f in w.facets {
        let a .= vertices[f.idx.x];
        let b .= vertices[f.idx.y];
        let c .= vertices[f.idx.z];
        let ux = b.p.x-a.p.x;
        let uy = b.p.y-a.p.y;
        let uz = b.p.z-a.p.z;
        let vx = c.p.x-a.p.x;
        let vy = c.p.y-a.p.y;
        let vz = c.p.z-a.p.z;
        let nx = uy*vz-uz*vy;
        let ny = uz*vx-ux*vz;
        let nz = ux*vy-uy*vx;
        let scale = 1.0/sqrt(nx*nx+ny*ny+nz*nz);
        let x = f.normal.x;
        let y = f.normal.y;
        let z = f.normal.z;
        let flat = a.n == b.n && b.n == c.n;
        let normal = if flat && a.n == float3_0 { f.normal } else { a.n };
        shaders.patches.push(Patch {
            a.p, normal,
            float3 { b.n.x-a.n.x,b.n.y-a.n.y,b.n.z-a.n.z },
            float3 { c.n.x-a.n.x,c.n.y-a.n.y,c.n.z-a.n.z },
            float3 { (vy*z-vz*y)*scale,(vz*x-vx*z)*scale,(vx*y-vy*x)*scale },
            float3 { (y*uz-z*uy)*scale,(z*ux-x*uz)*scale,(x*uy-y*ux)*scale },
            flat, f.material
        });
    }
    if cfg.pass != Pass.Beauty || shaders.emission_only { return; }
    shaders.lights.clear();
    shaders.has_panels = false;
    shaders.opaque.clear();
    for &l,i in s.lights {
        let panel = emitter(l);
        if panel.area > 0.0 { shaders.has_panels = true; }
        if l.cast_shadow && panel.area > 0.0 {
            shaders.opaque.push(ShadowPanel { i,l.center,panel.normal,panel.du,panel.dv });
        }
        shaders.lights.push(panel);
    }
    shaders.suns.clear();
    shaders.has_disk = false;
    for &sun in s.suns {
        let disk = solar_disk(sun);
        if disk.pdf > 0.0 { shaders.has_disk = true; }
        shaders.suns.push(disk);
    }
    shaders.finishes.clear();
    prepare_energy(lut);
    let point = s.suns.len == 0 && s.lights.len == 1 && unbounded_point(s.lights[0]);
    shaders.has_emission = false;
    shaders.has_fibers = false;
    shaders.has_diffusion = false;
    for &m in s.materials {
        if diffusion_enabled(m) { shaders.has_diffusion = true; }
        if m.anisotropy > 0 || m.sheen_color != float3_0 { shaders.has_fibers = true; }
        if m.emission != float3_0 { shaders.has_emission = true; }
        let f = finish(m);
        shaders.finishes.push(f);
        if point && cfg.bounces == 1 && s.decals.len == 0 && s.textures.len == 0 && s.wear_layers.len == 0 && s.shader_bindings.len == 0 && s.colors.len == 0 && shading_rate(cfg) == 1 {
            make_terms(shaders.terms, f, lut);
        }
    }
}

// Budget one angular cell per 16 primary samples. On large meshes
// a denser grid costs more to prepare than it saves in candidate tests.
// Keep between one and six cells per face before rounding to bands.
// Secondary visibility can generate extra queries at any resolution.
fn shadow_resolution(faces: i64, samples: i64, direct: bool) -> i64 {
    let count: f32 = faces;
    let budget: f32 = samples;
    let cells = if direct { clamp(budget*0.0625,count,6.0*count) } else { 6.0*count };
    clamp((ceil(sqrt(cells)/64.0) as i64)*64,128,512)
}

// A scene that can only emit still needs camera visibility, the lens
// and the environment. It needs no shadow index or bounce traversal.
// Check active instances because a model can carry unused PBR materials.
fn only_emission(s: const Scene&, cfg: Render) -> bool {
    if cfg.pass != Pass.Beauty { return false; }
    if cfg.bounces == 1 && s.lights.len == 0 && s.suns.len == 0 { return true; }
    for &inst in s.instances {
        let m .= s.materials[inst.material];
        if s.decals.len > 0 || m.shader_id >= 0 || m.wear_layer >= 0 || m.albedo != float3_0 || m.ior != 1.0 || m.metallic != 0.0 ||
           m.clearcoat != 0.0 || m.transmission != 0.0 || m.sheen_color != float3_0 { return false; }
    }
    true
}

fn prepare(s: const Scene&, cfg: Render, w: World&, tree: Tree&, grid: ShadowGrid&,
           lut: Energy&, shaders: Shading&) {
    bake(w, s);
    if cfg.filter_gloss { gloss::prepare(shaders,s); }
    var done = false;
    // A camera inside glass sees attenuated emission, even at depth one.
    // The single-light shortcut has no camera-to-hit distance.
    var absorption = false;
    for &m in s.materials { if absorbs(m) { absorption = true; break; } }
    shaders.emission_only = !absorption && only_emission(s,cfg);
    let point = cfg.pass == Pass.Beauty && !shaders.emission_only && !(absorption && cfg.bounces == 1) && !masked_scene(s) &&
                s.suns.len == 0 && s.lights.len == 1 && unbounded_point(s.lights[0]);
    grid.size = 0;
    if point {
        // A sparse preview may shade fewer samples than it has
        // triangles. In that case the angular grid alone is cheaper
        // than proving which faces can skip per-sample shadow tests.
        let samples = cfg.width * cfg.height * cfg.spp;
        let preview = cfg.bounces == 1 && samples < w.facets.len*12;
        let size = shadow_resolution(w.facets.len,samples,cfg.bounces == 1);
        prepare_grid(grid, w, s.lights[0].center, size, !preview, cfg.jobs) {
            camera_setup(s,cfg,w,lut,shaders);
            // Allocate the shared output while the child processes work.
            reserve_color(cfg);
            done = true;
        };
    }
    if !done { camera_setup(s,cfg,w,lut,shaders); }
    if cfg.pass != Pass.Beauty || shaders.emission_only { prepare_masks(tree,w,s); return; }
    if shaders.has_diffusion || (grid.size == 0 && (s.lights.len > 0 || s.suns.len > 0)) || cfg.bounces > 1 {
        build_tree(tree, w);
    }
    prepare_masks(tree,w,s);
}

fn surface(w: const World&, id: i32, p: float3, dir: float3, u: f32, t: f32) -> SamplePoint {
    let f .= w.facets[id];
    // The Wasm ABI spills intermediate vectors to linear memory. Keep
    // interpolation scalar and share a single slice of the vertex buffer.
    let verts = w.vertices[..];
    let a .= verts[f.idx.x];
    let b .= verts[f.idx.y];
    let c .= verts[f.idx.z];
    let nx = a.n.x + (b.n.x-a.n.x)*u + (c.n.x-a.n.x)*t;
    let ny = a.n.y + (b.n.y-a.n.y)*u + (c.n.y-a.n.y)*t;
    let nz = a.n.z + (b.n.z-a.n.z)*u + (c.n.z-a.n.z)*t;
    var n = unit_xyz(nx,ny,nz);
    let front = dot(f.normal, dir) <= 0.0;
    let g = if front { f.normal } else { v(-f.normal.x,-f.normal.y,-f.normal.z) };
    // Lighting needs the normal on the visible side of the face. Judge by
    // the face, since a smooth normal can lean past the eye. Remember its
    // orientation so a shader can recover the same authored normal used
    // for static baking.
    let fallback = length_sq(n) < 0.5;
    let flipped = if fallback { !front } else { dot(n,g) < 0.0 };
    if fallback { n = g; }
    else if flipped { n = v(-n.x,-n.y,-n.z); }
    let uv = float2 { a.uv.x + (b.uv.x-a.uv.x)*u + (c.uv.x-a.uv.x)*t,
                      a.uv.y + (b.uv.y-a.uv.y)*u + (c.uv.y-a.uv.y)*t };
    var uv1 = uv;
    if w.uvs1.len != 0 {
        let base = w.uvs1[f.idx.x];
        uv1 = base+(w.uvs1[f.idx.y]-base)*u+(w.uvs1[f.idx.z]-base)*t;
    }
    var tint = float4_1;
    if w.colors.len > 0 {
        let start = w.colors[f.idx.x];
        tint = start+(w.colors[f.idx.y]-start)*u+(w.colors[f.idx.z]-start)*t;
    }
    var tangent = float4_0;
    if f.idx.x < w.tangents.len {
        let base = w.tangents[f.idx.x];
        tangent = base + (w.tangents[f.idx.y]-base)*u + (w.tangents[f.idx.z]-base)*t;
    }
    SamplePoint { p, n, uv, g, front, uv1, tint, flipped, f.object, tangent }
}

struct Emitter {
    center: float3, intensity: float3, u: float3, v: float3,
    normal: float3, area: f32, du: float3, dv: float3,
    two_sided: bool,
    range: f32 = 0, spot: bool = false, inner_cos: f32 = 0, outer_cos: f32 = 0,
}

inline fn unbounded_point(l: const Light&) -> bool {
    l.u == float3_0 && l.beam.direction == float3_0 && l.beam.range == 0
}

// KHR_lights_punctual multiplies inverse-square intensity by a smooth
// range cutoff and the angular penumbra between the two cone cosines.
fn beam_weight(l: const Emitter&, wi: float3, distance: f32) -> f32 {
    var rate: f32 = 1;
    if l.range > 0 {
        if distance >= l.range { return 0; }
        let x = distance/l.range;
        rate = 1-x*x*x*x;
    }
    if l.spot {
        let c = -dot(l.normal,wi);
        if c >= l.inner_cos { return rate; }
        if c <= l.outer_cos { return 0; }
        let x = (c-l.outer_cos)/(l.inner_cos-l.outer_cos);
        rate *= x*x*(3-2*x);
    }
    rate
}

fn emitter(l: const Light&) -> Emitter {
    if l.beam.direction != float3_0 {
        return Emitter { l.center,l.intensity,l.u,l.v,l.beam.direction,0,float3_0,float3_0,
                         false,l.beam.range,true,trig::cos(l.beam.inner),trig::cos(l.beam.outer) };
    }
    let cross_uv = cross(l.u, l.v);
    let extent = length(cross_uv);
    let n = unit(cross_uv);
    let k = if extent > 0.0 { 1.0/extent } else { 0.0 };
    Emitter { l.center, l.intensity, l.u, l.v, n, 4.0*extent,
              cross(l.v, n)*k, cross(n, l.u)*k, l.two_sided,l.beam.range }
}

// Explicit light samples. A panel's stored intensity is its radiance
// multiplied by area, canceling the uniform area PDF.
fn direct(lights: const Emitter[:], tree: const Tree&, grid: const ShadowGrid&, lut: const Energy&,
          f: const Finish&, pt: const SamplePoint&, id: i32, wo: float3, weights: const Lobes&,
          paired: bool, key: u32, sample: i64, spp: i64, panels: const ShadowPanel[:] = []) -> float3 {
    let view = view_terms(f,lut,wo,clamp(dot(pt.n,wo),0.00001,1.0));
    direct_view(lights,tree,grid,f,view,pt,id,weights,paired,key,sample,spp,panels)
}

inline fn light_half(wi: float3, wo: float3) -> float3 {
    let hx = wi.x + wo.x;
    let hy = wi.y + wo.y;
    let hz = wi.z + wo.z;
    let inv = 1.0 / sqrt(max(1.0e-32, hx*hx + hy*hy + hz*hz));
    v(hx*inv,hy*inv,hz*inv)
}

fn direct_view(lights: const Emitter[:], tree: const Tree&, grid: const ShadowGrid&,
               f: const Finish&, view: const ViewTerms&, pt: const SamplePoint&, id: i32, weights: const Lobes&,
               paired: bool, key: u32, sample: i64, spp: i64, panels: const ShadowPanel[:] = [],
               diffuse_only: bool = false, inside: Absorption = Absorption {}) -> float3 {
    var light = float3_0;
    let wo = view.wo;
    // Keep light sampling scalar in the hot loop. Goose's Wasm output
    // otherwise calls vector operators for each intermediate value.
    let origin = v(pt.p.x + pt.g.x*0.00001, pt.p.y + pt.g.y*0.00001, pt.p.z + pt.g.z*0.00001);
    for &l, i in lights {
        var dx = l.center.x - pt.p.x;
        var dy = l.center.y - pt.p.y;
        var dz = l.center.z - pt.p.z;
        if l.area > 0.0 {
            let uv = panel_sample(sample, spp, key + (i as u32)*0x351e2b99);
            dx += l.u.x * uv.x + l.v.x * uv.y;
            dy += l.u.y * uv.x + l.v.y * uv.y;
            dz += l.u.z * uv.x + l.v.z * uv.y;
        }
        let d2 = max(1.0e-8, dx*dx + dy*dy + dz*dz);
        let dist = sqrt(d2);
        let wi = v(dx / dist, dy / dist, dz / dist);
        let nl = dot(pt.n, wi);
        if nl <= 0.0 { continue; }
        var scale = 1.0 / d2;
        if l.area > 0.0 {
            let cosine_in = -dot(l.normal, wi);
            let side = if l.two_sided { abs(cosine_in) } else { cosine_in };
            if side <= 0.0 { continue; }
            scale *= side;
        } else if l.spot || l.range > 0 {
            scale *= beam_weight(l,wi,dist);
            if scale <= 0 { continue; }
        }
        if panels.len > 0 && nearest_panel(panels,pt.p,wi,dist,i).id >= 0 { continue; }
        if grid.size > 0 {
            if !grid.unoccluded[id] && blocked(grid, pt.p, id) { continue; }
        } else {
            let ray = trace(tree,origin,wi,dist-0.00002,id,true,1.0e-6,mix_bits(key+0x795ca193+(i as u32))+(sample as u32));
            if ray.id >= 0 { continue; }
        }
        let h = light_half(wi,wo);
        let nh = cosine(dot(pt.n,h));
        // A map or interpolated normal can tilt across the tangent.
        // The BSDF path rejects reflected rays under the actual face,
        // so the panel estimator carries the full weight there.
        if paired && l.area > 0.0 && dot(pt.g,wi) > 0.0 {
            let pdf = masked_density(weights,f,view.base_gv,view.coat_gv,nl,nh,h);
            scale *= power_heuristic(1.0/(l.area*scale), pdf);
        }
        var term = evaluate_view(f, view, nl, dot(wo,h), nh,h,diffuse_only);
        if inside.interval > 0 { term *= transmittance(inside,dist); }
        light.x += term.x*l.intensity.x*scale;
        light.y += term.y*l.intensity.y*scale;
        light.z += term.z*l.intensity.z*scale;
    }
    light
}

// Secondary rays sample the same panels through the BSDF. Combine both
// estimates with the power heuristic. Include the first opaque panel
// itself, even though its distance is the limit for other emitters.
fn reflect_panels(lights: const Emitter[:], p: float3, path: const Scatter&, hit: PanelHit,
                  inside: Absorption = Absorption {}) -> float3 {
    var sum = float3_0;
    for &l,i in lights {
        if l.area <= 0.0 { continue; }
        // Keep the signed plane denominator for intersection distance.
        // Only the projected area changes sign on the reverse side.
        let cosine_in = -dot(l.normal, path.wi);
        let side = if l.two_sided { abs(cosine_in) } else { cosine_in };
        if side <= 0.0 { continue; }
        let d = v(p.x - l.center.x, p.y - l.center.y, p.z - l.center.z);
        let t = dot(l.normal,d) / cosine_in;
        if t <= 0.0 || (t >= hit.distance && i != hit.id) { continue; }
        let q = v(d.x + path.wi.x*t, d.y + path.wi.y*t, d.z + path.wi.z*t);
        if abs(dot(q,l.du)) > 1.0 || abs(dot(q,l.dv)) > 1.0 { continue; }
        let weight = if path.pdf == 0.0 { 1.0 } else {
            power_heuristic(path.pdf, t*t / (l.area*side))
        };
        let scale = weight / l.area;
        var intensity = l.intensity;
        if inside.interval > 0 { intensity *= transmittance(inside,t); }
        sum.x += intensity.x*scale;
        sum.y += intensity.y*scale;
        sum.z += intensity.z*scale;
    }
    sum
}

// On the last bounce there is no continuation ray to balance a light
// sample. A sharp highlight can be far smaller than the emitter. Add one
// visible-normal sample for those lobes, testing visibility only if the
// reflected ray would actually reach an emitter.
fn terminal_light(tree: const Tree&, shaders: const Shading&, pt: const SamplePoint&,
                  id: i32, path: const Scatter&, opacity_key: u32, inside: Absorption = Absorption {}) -> float3 {
    if path.pdf <= 0.0 || dot(pt.g,path.wi) <= 0.0 { return float3_0; }
    let lights = shaders.lights[..];
    let panel = if shaders.opaque.len > 0 { nearest_panel(shaders.opaque,pt.p,path.wi,1.0e30) }
                else { PanelHit { distance: 1.0e30 } };
    var sum = reflect_panels(lights,pt.p,path,panel,inside);
    if shaders.has_disk && panel.id < 0 { sum += reflected_suns(shaders.suns,path); }
    if sum == float3_0 { return float3_0; }
    let hit = trace(tree,pt.p + pt.g*0.00001,path.wi,panel.distance,id,false,1.0e-6,opacity_key);
    if hit.id < 0 { return sum; }
    reflect_panels(lights,pt.p,path,PanelHit { distance: hit.t },inside)
}

inline fn map_finish(look: Finish&, swatch: const Pigment&) {
    reflectance(look,swatch.albedo,swatch.metallic,swatch.specular,swatch.specular_color);
    look.kd = swatch.albedo * ((1.0-swatch.metallic)*(1.0-swatch.transmission));
    look.rough = clamp(swatch.roughness,0.02,1.0);
    look.a2 = sq(sq(look.rough));
    look.anisotropy = swatch.anisotropy;
    look.sheen = swatch.sheen_color;
    look.sheen_roughness = swatch.sheen_roughness;
    if look.glass_roughness >= 0 { look.glass_roughness = swatch.roughness; }
    look.coat = swatch.clearcoat;
    look.coat_a2 = sq(sq(max(0.02,swatch.coat_roughness)));
}

// A single point light needs neither lobe sampling nor a continuation
// ray. Keep the general renderer's evaluation order for textured scenes.
fn mapped_point(s: const Scene&, w: const World&, grid: const ShadowGrid&, lut: const Energy&,
                shaders: const Shading&, pt: const SamplePoint&, id: i32, wo: float3) -> float3 {
    let mat = w.facets[id].material;
    let m .= s.materials[mat];
    let l .= shaders.lights[0];
    let dx = l.center.x - pt.p.x;
    let dy = l.center.y - pt.p.y;
    let dz = l.center.z - pt.p.z;
    let d2 = max(1.0e-8, dx*dx + dy*dy + dz*dz);
    let dist = sqrt(d2);
    let wi = v(dx / dist, dy / dist, dz / dist);
    var look = shaders.finishes[mat];
    var glow = m.emission;
    var grain = float2 { 1,0 };
    let filtered = s.decals.len > 0 || (shaders.mip_active && shaders.mip_levels.len > 0);
    let n = if filtered {
        let data = gloss::surface(s,m,w,shaders,id,pt,wo,shaders.mip_active);
        map_finish(look,data.pigment);
        glow = data.pigment.emission;
        grain = data.pigment.direction;
        data.normal
    } else if m.normal_texture < 0 { pt.n }
      else { mapped_normal(s,m,w,id,if m.uv_sets.normal == 1 { pt.uv1 } else { pt.uv },pt.p,pt.n,wo,pt.tangent) };
    let nl = dot(n,wi);
    if nl <= 0.0 || (!grid.unoccluded[id] && blocked(grid,pt.p,id)) {
        if filtered { return glow; }
        if m.shader_id < 0 && m.emission_texture < 0 && !m.unlit_base { return m.emission; }
        return sample_material(s,m,pt,wo).emission;
    }
    let h = light_half(wi,wo);
    let mapped = s.colors.len > 0 || has_finish_maps(m);
    if !filtered && (mapped || m.emission_texture >= 0) {
        let swatch = sample_material(s,m,pt,wo);
        if mapped { map_finish(look,swatch); }
        glow = swatch.emission;
        grain = swatch.direction;
    }
    if look.anisotropy > 0 {
        brush_frame(look,m,w,id,n,grain,pt.tangent);
    }
    let view = view_terms(look,lut,wo,clamp(dot(n,wo),0.00001,1.0));
    let term = evaluate_view(look,view,nl,dot(wo,h),cosine(dot(n,h)),h);
    let scale = 1.0 / d2;
    v(glow.x + term.x*l.intensity.x*scale,
      glow.y + term.y*l.intensity.y*scale,
      glow.z + term.z*l.intensity.z*scale)
}

// Diffuse-only direct lighting at an entry point. Retain the exit tint,
// view-dependent substrate and layer attenuation. Reuse light samples for
// entry and exit so a constant planar irradiance gives an exact zero delta.
fn diffusion::incident(tree: const Tree&, grid: const ShadowGrid&, shaders: const Shading&,
                       f: const Finish&, view: const ViewTerms&, pt: const SamplePoint&, id: i32,
                       weights: const Lobes&, paired: bool, key: u32, sample: i64, spp: i64) -> float3 {
    var light = direct_view(shaders.lights,tree,grid,f,view,pt,id,weights,paired,key,sample,spp,shaders.opaque,true);
    if shaders.suns.len > 0 {
        light += direct_suns(shaders.suns,tree,f,view,pt,id,weights,paired,key+0x9b48e621,sample,spp,shaders.opaque,true);
    }
    light
}

// Sample a compact radial kernel proportional to 1-d²/r². Project the
// tangent disk back onto the real geometry and fall back to the original
// sample at open boundaries or changes of object, material or facing.
fn diffusion::gather(s: const Scene&, w: const World&, tree: const Tree&, grid: const ShadowGrid&, shaders: const Shading&,
                     m: const Material&, f: const Finish&, view: const ViewTerms&, pt: const SamplePoint&, id: i32,
                     weights: const Lobes&, paired: bool, key: u32, sample: i64, spp: i64) -> float3 {
    let source = incident(tree,grid,shaders,f,view,pt,id,weights,paired,key,sample,spp);
    let frame = basis(pt.g);
    let taps: i64 = if spp == 1 { 4 } else if spp < 4 { 2 } else { 1 };
    let r = m.subsurface_radius;
    let radii = [r.x,r.y,r.z];
    var delta = float3_0;
    for i in taps {
        let j: f32 = sample*taps+i;
        let u = (j+uniform(key+0xa1229dd3))/(spp*taps);
        let q = disk(1.0-sqrt(max(0.0,1.0-u)),fract(uniform(key+0x7d1548b9)+j*0.381966011));
        let dir = frame.x*q.x+frame.y*q.y;
        for radius,k in radii {
            if radius == 0 || (k >= 1 && radius == r.x) || (k == 2 && radius == r.y) { continue; }
            let axis = v(if r.x == radius { 1 } else { 0 },if r.y == radius { 1 } else { 0 },
                         if r.z == radius { 1 } else { 0 });
            let lift = max(0.00001,radius*0.5);
            let start = pt.p+dir*radius+pt.g*lift;
            if !finite3(start) { continue; }
            let hit = trace(tree,start,-pt.g,lift*2,-1,false,1.0e-6,mix_bits(key+0xc70f6907)+(sample*taps+i) as u32);
            if hit.id < 0 || w.facets[id].object != w.facets[hit.id].object ||
               w.facets[id].material != w.facets[hit.id].material { continue; }
            let p = start-pt.g*hit.t;
            var donor = surface(w,hit.id,p,-pt.g,hit.u,hit.v);
            if donor.front != pt.front || dot(donor.g,pt.g) < 0.5 ||
               length_sq(p-pt.p) > radius*radius { continue; }
            if s.decals.len > 0 {
                donor.n = gloss::surface(s,m,w,shaders,hit.id,donor,view.wo,false).normal;
            } else if m.normal_texture >= 0 {
                let uv = if m.uv_sets.normal == 1 { donor.uv1 } else { donor.uv };
                donor.n = mapped_normal(s,m,w,hit.id,uv,p,donor.n,view.wo,donor.tangent);
            }
            let light = incident(tree,grid,shaders,f,view,donor,hit.id,weights,paired,key,sample,spp);
            delta += (light-source)*axis;
        }
    }
    delta*(m.subsurface/taps)
}

// Raster depth can lose low bits when the sensor is far from a thin
// object. Put a volume hit back on its geometric plane before tracing
// the next segment. Offsetting along the normal changes the optical
// path at oblique angles and can skip the opposite surface entirely.
inline fn boundary_position(w: const World&, id: i32, p: float3, g: float3) -> float3 {
    let a = w.vertices[w.facets[id].idx.x].p;
    p-g*dot(p-a,g)
}

// Adjacent coplanar faces can disagree by a few f32 ulps at a shared
// edge. Allow one relative epsilon for the world-space hit and four
// for local edge arithmetic, projected along the ray.
let BOUNDARY_EPSILON: f32 = 1.1920929e-7;
inline fn boundary_min(w: const World&, id: i32, p: float3, g: float3, wi: float3) -> f32 {
    let f = w.facets[id].idx;
    let a = w.vertices[f.x].p-p;
    let b = w.vertices[f.y].p-p;
    let c = w.vertices[f.z].p-p;
    let x = abs(p.x)+4*max(abs(a.x),max(abs(b.x),abs(c.x)));
    let y = abs(p.y)+4*max(abs(a.y),max(abs(b.y),abs(c.y)));
    let z = abs(p.z)+4*max(abs(a.z),max(abs(b.z),abs(c.z)));
    (abs(g.x)*x+abs(g.y)*y+abs(g.z)*z)*BOUNDARY_EPSILON/max(0.01,abs(dot(g,wi)))
}

fn radiance(s: const Scene&, w: const World&, tree: const Tree&, grid: const ShadowGrid&,
            lut: const Energy&, shaders: const Shading&, cfg: Render, var pt: SamplePoint,
            var id: i32, var wo: float3, key: u32, sample: i64, sensor: float3 = float3_0) -> float3 {
    var state = mix_bits(key) ^ mix_bits((sample as u32) + 0x8efd1463);
    var throughput = float3_1;
    var inside = Absorption {};
    if s.materials[w.facets[id].material].thickness > 0 { pt.p = boundary_position(w,id,pt.p,pt.g); }
    if !pt.front {
        inside = medium(s.materials[w.facets[id].material]);
        if inside.interval > 0 { throughput = transmittance(inside,distance(sensor,pt.p)); }
    }
    var result = float3_0;
    for bounce in cfg.bounces {
        let mat = w.facets[id].material;
        let m .= s.materials[mat];
        var look = shaders.finishes[mat];
        let mapped = s.colors.len > 0 || has_finish_maps(m);
        let mips = bounce == 0 && cfg.filter_gloss && shaders.mip_levels.len > 0;
        let filtered = s.decals.len > 0 || mips;
        let swatch = if filtered {
            let hit = gloss::surface(s,m,w,shaders,id,pt,wo,mips);
            pt.n = hit.normal;
            hit.pigment
        } else if mapped || m.emission_texture >= 0 { sample_material(s,m,pt,wo) }
          else { texture::factors(m) };
        let color = swatch.albedo;
        if mapped || filtered { map_finish(look,swatch); }
        if !filtered && m.normal_texture >= 0 { pt.n = mapped_normal(s,m,w,id,if m.uv_sets.normal == 1 { pt.uv1 } else { pt.uv },pt.p,pt.n,wo,pt.tangent); }
        // A smooth normal can lean away from the eye on a face that is in
        // view, at a coarse silhouette or where skin stretches. Lean it
        // back until it is just visible, or the face turns black.
        let away = dot(pt.n,wo);
        if away < 0.01 {
            let facing = dot(pt.g,wo);
            if facing > 0.0 { pt.n = unit(pt.n+pt.g*((0.01-away)/max(facing,0.01))); }
        }
        if look.anisotropy > 0 { brush_frame(look,m,w,id,pt.n,swatch.direction,pt.tangent); }
        let more = bounce+1 < cfg.bounces;
        let nv = dot(pt.n,wo);
        let view = view_terms(look,lut,wo,clamp(nv,0.00001,1.0));
        var weights = sampled_lobes(look,nv,swatch.metallic,swatch.transmission);
        let sharp = !more && (shaders.has_panels || shaders.has_disk) &&
                    ((weights.base > 0.0 && look.rough < 0.35) ||
                     (weights.coat > 0.0 && swatch.coat_roughness < 0.35));
        if sharp {
            let base = weights.base / (weights.base+weights.coat);
            weights = Lobes { 0.0,base,1.0-base,0.0 };
        }
        let light = direct_view(shaders.lights, tree, grid, look, view, pt, id, weights, more || sharp,
                                 key + (bounce as u32)*0x36ab29d7, sample, cfg.spp, shaders.opaque,false,inside);
        result.x += throughput.x * (swatch.emission.x + light.x);
        result.y += throughput.y * (swatch.emission.y + light.y);
        result.z += throughput.z * (swatch.emission.z + light.z);
        if shaders.suns.len > 0 {
            let sun = direct_suns(shaders.suns,tree,look,view,pt,id,weights,more || sharp,
                                  key + (bounce as u32)*0x36ab29d7 + 0x9b48e621,sample,cfg.spp,shaders.opaque);
            result += throughput*sun;
        }
        if diffusion_enabled(m) && look.kd != float3_0 && (shaders.lights.len > 0 || shaders.suns.len > 0) {
            let delta = diffusion::gather(s,w,tree,grid,shaders,m,look,view,pt,id,weights,more || sharp,
                                          key+(bounce as u32)*0x36ab29d7,sample,cfg.spp);
            result += throughput*delta;
            result = v(max(0.0,result.x),max(0.0,result.y),max(0.0,result.z));
        }
        if !more && !sharp { break; }
        let path = scatter_view(m,look,view,weights,pt.n,pt.front,color,state);
        // Baked occlusion attenuates only indirect paths.
        if m.occlusion_texture >= 0 { throughput *= swatch.occlusion; }
        throughput.x *= path.weight.x;
        throughput.y *= path.weight.y;
        throughput.z *= path.weight.z;
        if peak(throughput) <= 0.0 || !finite3(throughput) { break; }
        if sharp {
            let last = terminal_light(tree,shaders,pt,id,path,state,inside);
            result.x += throughput.x * last.x;
            result.y += throughput.y * last.y;
            result.z += throughput.z * last.z;
            break;
        }
        // Keep long, dim paths unbiased by dividing surviving weights by
        // the probability of continuing.
        if bounce >= 3 {
            let survival = clamp(peak(throughput), 0.05, 0.95);
            if next_random(state) >= survival { break; }
            throughput.x /= survival;
            throughput.y /= survival;
            throughput.z /= survival;
        }
        let side: f32 = if dot(pt.g,path.wi) < 0.0 { -1.0 } else { 1.0 };
        if side * dot(pt.n,path.wi) < 0.0 { break; }
        // Only a transmitted ray crosses the boundary. An internal
        // reflection stays in the same medium for the next segment.
        if side < 0 && m.thickness > 0 {
            inside = if pt.front { medium(m) } else { Absorption {} };
        }
        // trace already excludes the facet we leave. Start a volume
        // ray on its boundary and only skip roundoff at shared edges.
        let boundary = m.thickness > 0 || inside.interval > 0;
        let epsilon = if boundary { 0.0 } else { side*0.00001 };
        let origin = v(pt.p.x + pt.g.x*epsilon,pt.p.y + pt.g.y*epsilon,pt.p.z + pt.g.z*epsilon);
        let after = if boundary { boundary_min(w,id,pt.p,pt.g,path.wi) } else { 1.0e-6 };
        let interior = inside.interval > 0 || (m.thickness > 0 && (side < 0) == pt.front);
        let edge_slack = if interior { 4*BOUNDARY_EPSILON } else { 0.0 };
        let h = trace(tree, origin, path.wi, 1.0e30, id, false, after, state,edge_slack);
        if shaders.has_panels {
            let panel = if shaders.opaque.len > 0 { nearest_panel(shaders.opaque,pt.p,path.wi,h.t) }
                        else { PanelHit { distance: h.t } };
            let glow = reflect_panels(shaders.lights,pt.p,path,panel,inside);
            result.x += throughput.x * glow.x;
            result.y += throughput.y * glow.y;
            result.z += throughput.z * glow.z;
            if panel.id >= 0 { break; }
        }
        if h.id < 0 {
            var env = if s.environment_texture < 0 { s.environment } else { environment_color(s,path.wi) };
            if shaders.has_disk { env += reflected_suns(shaders.suns,path); }
            result.x += throughput.x * env.x;
            result.y += throughput.y * env.y;
            result.z += throughput.z * env.z;
            break;
        }
        id = h.id;
        let p = v(origin.x + path.wi.x*h.t,origin.y + path.wi.y*h.t,origin.z + path.wi.z*h.t);
        if inside.interval > 0 { throughput *= transmittance(inside,h.t*length(path.wi)); }
        pt = surface(w,id,p,path.wi,h.u,h.v);
        if s.materials[w.facets[id].material].thickness > 0 { pt.p = boundary_position(w,id,p,pt.g); }
        wo = v(-path.wi.x,-path.wi.y,-path.wi.z);
    }
    result
}

fn object_color(key: i32) -> float3 {
    let x = key as u32;
    v(uniform(3*x), uniform(3*x+1), uniform(3*x+2))
}

inline fn primary_surface(w: const World&, shaders: const Shading&, origin: float3,
                          dir: float3, hit: Visible) -> SamplePoint {
    let patch .= shaders.patches[hit.id];
    let p = v(origin.x + dir.x/hit.q, origin.y + dir.y/hit.q, origin.z + dir.z/hit.q);
    let dx = p.x - patch.anchor.x;
    let dy = p.y - patch.anchor.y;
    let dz = p.z - patch.anchor.z;
    let u = dx*patch.du.x + dy*patch.du.y + dz*patch.du.z;
    let t = dx*patch.dv.x + dy*patch.dv.y + dz*patch.dv.z;
    surface(w,hit.id,p,dir,u,t)
}

// Variable-rate preview. Keep coverage and the lens at the target
// resolution. Adjacent receivers can share the expensive light path
// when they belong to the same untextured, similarly oriented surface.
fn primary_color(s: const Scene&, w: const World&, tree: const Tree&, grid: const ShadowGrid&,
                 lut: const Energy&, shaders: const Shading&, cfg: Render, cam: const View&,
                 x: i64, y: i64, sample: i64, hit: Visible, slot: i64) -> float3 {
    if hit.q == 0.0 {
        if cfg.transparent { return float3_0; }
        if s.environment_texture < 0 { return s.environment; }
        return environment_color(s, unit(camera_ray(cam,x,y)));
    }
    let dir = camera_ray(cam,x,y);
    let sensor = camera_origin(cam,x,y);
    let pt = primary_surface(w,shaders,sensor,dir,hit);
    let key = (slot as u32) + cfg.seed;
    radiance(s,w,tree,grid,lut,shaders,cfg,pt,hit.id,-unit(dir),key,sample,sensor)
}

inline fn smooth_receiver(m: const Material&) -> bool {
    !absorbs(m) && !diffusion_enabled(m) && m.anisotropy == 0 && m.sheen_color == float3_0 && !has_finish_maps(m) && m.emission_texture < 0 && m.normal_texture < 0 && m.transmission <= 0.0 &&
    m.roughness >= 0.12 && (m.clearcoat == 0.0 || m.coat_roughness >= 0.12)
}

inline fn same_receiver(w: const World&, anchor: Visible, candidate: Visible) -> bool {
    if abs(candidate.q - anchor.q) > 0.02*anchor.q { return false; }
    if anchor.id == candidate.id { return true; }
    let a .= w.facets[anchor.id];
    let b .= w.facets[candidate.id];
    a.object == b.object && a.material == b.material &&
        a.normal.x*b.normal.x + a.normal.y*b.normal.y + a.normal.z*b.normal.z > 0.995
}

fn shade_blocks(s: const Scene&, w: const World&, tree: const Tree&, grid: const ShadowGrid&,
                lut: const Energy&, shaders: const Shading&, cfg: Render, cam: const View&,
                band: Band, sample: i64, hits: const Visible[:], out: float3[:], weight: f32, area: Window) {
    let n = cfg.shade_block;
    let balanced = balanced_samples(cfg);
    let width = cam.width;
    let height = band.end - band.top;
    // Clip to the worker's strip, including partial strips at the bottom.
    let y_shift = (sample*3) % n;
    let x_shift = sample % n;
    // Include whole blocks that touch the window. Their representatives
    // and sample keys must be identical to those in a full-frame render.
    let left = (area.x+x_shift)/n;
    let right = (area.x+area.width+n-1+x_shift)/n;
    let top = (max(0,area.y-band.top)+y_shift)/n;
    let bottom = (min(height,area.y+area.height-band.top)+n-1+y_shift)/n;
    for by in top..bottom {
        let y0 = max(0,by*n-y_shift);
        let y1 = min(height,(by+1)*n-y_shift);
        for bx in left..right {
            let x0 = max(0,bx*n-x_shift);
            let x1 = min(width,(bx+1)*n-x_shift);
            let first = (y0+band.top)*width+x0;
            // Shift the grid and vary the representative across samples.
            // Five is coprime to every possible clipped block area.
            let cells = (x1-x0)*(y1-y0);
            let rotation: i64 = mix_bits((first as u32)+cfg.seed);
            let offset = (rotation + sample*5) % cells;
            let ax = x0+offset%(x1-x0);
            let ay = y0+offset/(x1-x0);
            let source = hits[ay*width+ax];
            let share = source.q > 0.0 && s.colors.len == 0 && s.decals.len == 0 && smooth_receiver(s.materials[w.facets[source.id].material]);
            // A stable block key lets the four representatives visit
            // different strata of each panel, even as the grid shifts.
            // Independent paths keep their original per-pixel keys.
            let slot = if balanced && share { (band.top/n+by)*width+bx } else { (ay+band.top)*width+ax };
            let color = primary_color(s,w,tree,grid,lut,shaders,cfg,cam,ax,ay+band.top,sample,source,slot);
            for row in y0..y1 {
                let y = band.top+row;
                let dst = out[y*width..(y+1)*width];
                for x in x0..x1 {
                    let hit = hits[row*width+x];
                    var c = color;
                    if hit.q == 0.0 {
                        c = if cfg.transparent { float3_0 } else if s.environment_texture < 0 { s.environment } else {
                            environment_color(s, unit(camera_ray(cam,x,y)))
                        };
                    } else if !(share && same_receiver(w,source,hit)) && (x != ax || row != ay) {
                        c = primary_color(s,w,tree,grid,lut,shaders,cfg,cam,x,y,sample,hit,y*width+x);
                    }
                    dst[x].x += c.x*weight;
                    dst[x].y += c.y*weight;
                    dst[x].z += c.z*weight;
                }
            }
        }
    }
}

fn shade_strip(s: const Scene&, w: const World&, tree: const Tree&, grid: const ShadowGrid&,
               lut: const Energy&, shaders: const Shading&, cfg: Render, cam: const View&,
               band: Band, sample: i64, hits: const Visible[:], out: float3[:], area: Window) {
    let spp: f32 = cfg.spp;
    let weight = 1.0 / spp;
    let pass = if shaders.emission_only { Pass.Emission } else { cfg.pass };
    if !shaders.emission_only && shading_rate(cfg) > 1 {
        shade_blocks(s,w,tree,grid,lut,shaders,cfg,cam,band,sample,hits,out,weight,area);
        return;
    }
    if cfg.pass == Pass.Beauty && !shaders.has_fibers && !shaders.has_diffusion && grid.size > 0 && cfg.bounces == 1 && s.decals.len == 0 && s.textures.len == 0 && s.wear_layers.len == 0 && s.shader_bindings.len == 0 && s.colors.len == 0 && !cam.orthographic {
        point_strip(s, grid, w.facets, shaders.patches, shaders.finishes, shaders.terms, cam, band, hits, out,
                    weight, cfg.interpolate,area,shaders.has_emission,cfg.transparent);
        return;
    }
    let point = pass == Pass.Beauty && cfg.bounces == 1 && grid.size > 0;
    let top = max(0,area.y-band.top);
    let bottom = min(band.end,area.y+area.height)-band.top;
    for index in top..bottom {
        let y = band.top + index;
        let row = index * cam.width;
        let output = out[y*cam.width..(y+1)*cam.width];
        let sy = (cam.cy - y) / cam.focal;
        let ux = cam.up.x * sy;
        let uy = cam.up.y * sy;
        let uz = cam.up.z * sy;
        for x in area.x..area.x+area.width {
            let i = row + x;
            if hits[i].q == 0.0 {
                if cfg.pass == Pass.Beauty && !cfg.transparent {
                    let bg = if s.environment_texture < 0 { s.environment }
                             else { environment_color(s, unit(camera_ray(cam, x, y))) };
                    output[x] += bg * weight;
                }
                continue;
            }
            let id = hits[i].id;
            let f .= w.facets[id];
            let m .= s.materials[f.material];
            if pass == Pass.Emission && s.decals.len == 0 && m.shader_id < 0 && m.emission_texture < 0 && (!m.unlit_base || w.colors.len == 0) {
                output[x] += m.emission * weight;
                continue;
            }
            let sx = (x - cam.cx) / cam.focal;
            let dir = if cam.orthographic { cam.forward } else { v(cam.forward.x + cam.right.x*sx + ux,
                        cam.forward.y + cam.right.y*sx + uy,
                        cam.forward.z + cam.right.z*sx + uz) };
            let sensor = camera_origin(cam,x,y);
            let pt = primary_surface(w,shaders,sensor,dir,hits[i]);
            var rgb_out = float3_0;
            match pass {
                Beauty => {
                    let wo = unit_xyz(-dir.x,-dir.y,-dir.z);
                    if point && !diffusion_enabled(m) {
                        rgb_out = mapped_point(s,w,grid,lut,shaders,pt,id,wo);
                    } else {
                        let key = (y*cam.width + x) as u32 + cfg.seed;
                        rgb_out = radiance(s, w, tree, grid, lut, shaders, cfg, pt, id, wo, key, sample,sensor);
                    }
                },
                VertexAlpha => { rgb_out = rgb(pt.tint.w); },
                Albedo => { rgb_out = surface_albedo(s,m,pt,unit(-dir)); },
                Normal => {
                    let uv = if m.uv_sets.normal == 1 { pt.uv1 } else { pt.uv };
                    let n = if cfg.filter_gloss || s.decals.len > 0 { gloss::surface(s,m,w,shaders,id,pt,unit(-dir),cfg.filter_gloss).normal }
                            else { mapped_normal(s,m,w,id,uv,pt.p,pt.n,-dir,pt.tangent) };
                    rgb_out = (n+float3_1)*0.5;
                },
                Geometric => { rgb_out = (pt.g + float3_1)*0.5; },
                Position => { rgb_out = pt.p; },
                Roughness, Metallic => {
                    let data = if cfg.filter_gloss { gloss::surface(s,m,w,shaders,id,pt,unit(-dir)).pigment }
                               else { sample_material(s,m,pt,unit(-dir)) };
                    rgb_out = rgb(if pass == Pass.Metallic { data.metallic } else { data.roughness });
                },
                Emission => { rgb_out = sample_material(s,m,pt,unit(-dir)).emission; },
                UV => { rgb_out = v(fract(pt.uv.x), fract(pt.uv.y), 0.0); },
                Object => { rgb_out = object_color(f.object); },
                Depth => {},
            }
            output[x].x += rgb_out.x * weight;
            output[x].y += rgb_out.y * weight;
            output[x].z += rgb_out.z * weight;
        }
    }
}

// Own the shared memory across exposures, including in the raw CPU harness.
// This stores only the output. Every sample rebuilds pixel visibility.
root struct ColorBuffer {
    storage: float3[>..] = [],
    shared: bool = false,
    // Number of consecutive pixels known to be zero at the start.
    blank: i64 = 0,
}

// Never share a temporary data stack. Otherwise a later fork can share
// private tile scratch when the compiler reuses the same stack.
var color_pages = ColorBuffer {};
let blank_rgb = [float3 { 0.0,0.0,0.0 }; 2048];
let blank_hit = [Visible { 0.0,0 }; 2048];

// Keep exact counts of visible primary samples in a separate plane.
// Scheduling matches the color plate even when one worker owns an entire
// lens sample. No alpha allocation or pixel loop is needed for RGB output.
var coverage_pages = DepthBuffer {};

fn count_covered(hits: const Visible[:], offset: i64) {
    let dst = coverage_pages.storage[offset..offset+hits.len];
    for &hit,i in hits { if hit.q > 0.0 { dst[i] += 1.0; } }
}

fn reserve_color(cfg: Render, copies: i64 = 1) -> i64 {
    let dst .= color_pages;
    let count = cfg.width * cfg.height * copies;
    let tiles = (cfg.height+TILE_H-1) / TILE_H;
    var n = min(tiles, cfg.jobs);
    if dst.storage.len < count + 2*GUARD {
        if dst.storage.len == 0 { dst.blank = count; }
        grow_blank(dst.storage,count + 2*GUARD,blank_rgb);
        dst.shared = false;
    }
    if n > 1 && !dst.shared {
        // wt_memory_share creates zero-filled pages. The guards keep
        // every usable pixel on a complete page of the mapping.
        if share_rgb(dst.storage,12) != 0 {
            dst.shared = true;
            dst.blank = dst.storage.len - 2*GUARD;
        } else { n = 1; }
    }
    if cfg.transparent {
        let alpha .= coverage_pages;
        if alpha.storage.len < count+2*GUARD {
            grow_blank(alpha.storage,count+2*GUARD,blank_depth);
            alpha.shared = false;
        }
        if n > 1 && !alpha.shared {
            alpha.shared = share_depth(alpha.storage,4) != 0;
            if !alpha.shared { n = 1; }
        }
    }
    n
}

fn expose(s: const Scene&, w: const World&, tree: const Tree&, grid: const ShadowGrid&,
          lut: const Energy&, shaders: const Shading&, cfg: Render, crop: Window = Window {}) {
    expose_samples(s,w,tree,grid,lut,shaders,cfg,crop,true,false) { cam,band,hits => };
}

// Keep coverage independent of the tile schedule and which edge path is used.
fn coverage_probe(tree: const Tree&, cfg: Render, sample: i64) -> MaskProbe {
    mask_probe(tree,mix_bits(cfg.seed+(sample as u32)*0x9e3779b9))
}

// A layered exposure consumes each visible strip before the next sample
// overwrites it. Keep all samples for a pixel on one worker in that mode.
fn expose_samples<Observe>(s: const Scene&, w: const World&, tree: const Tree&, grid: const ShadowGrid&,
                           lut: const Energy&, shaders: const Shading&, cfg: Render, crop: Window,
                           shade: bool, observe: bool) {
    let area = frame_window(crop,cfg.width,cfg.height);
    let first = area.y/TILE_H;
    let tiles = (area.y+area.height+TILE_H-1)/TILE_H;
    let fixed = shaders.offsets.len != 0;
    let count = cfg.width * cfg.height;
    // For dense models at small sizes, repeating every lens projection
    // in every worker costs more than summing the separate color plates.
    // Cap the extra storage at 9 MiB. Keep large images divided by row.
    // The direct point shader can add emission and reflection separately.
    // Combining those terms per sample would change the summation order.
    let point = grid.size > 0 && cfg.bounces == 1;
    let by_lens = !observe && !fixed && !point && cfg.spp == cfg.jobs && cfg.spp > 1 && cfg.spp <= 4 &&
                  tiles-first >= cfg.spp && count <= 262144 && count <= 6*w.facets.len;
    let copies = if by_lens { cfg.spp } else { 1 };
    let n = min(tiles-first,reserve_color(cfg,copies));
    let split = by_lens && n > 1;
    let dst .= color_pages;
    let blank = dst.blank;
    let pixels = dst.storage[GUARD..GUARD+count];
    // A black upper margin can stay untouched between exposures.
    if cfg.transparent {
        let begin = first*TILE_H*cfg.width;
        let end = min(cfg.height,tiles*TILE_H)*cfg.width;
        for i in copies {
            let start = GUARD + i*count;
            clear_blank(coverage_pages.storage[start+begin..start+end],blank_depth);
        }
    }
    let black = cfg.transparent || cfg.pass != Pass.Beauty || (s.environment_texture < 0 && s.environment == float3_0);
    dst.blank = if fixed && black && cfg.height == area.height { empty_prefix(shaders.offsets,cfg.width,cfg.height) } else { 0 };
    let dynamic = fixed && n > 1 && reset_worklist();
    workers(n) { lane, total =>
        var storage: Visible[>..] = [];
        grow_blank(storage,cfg.width*min(TILE_H,cfg.height),blank_hit);
        var none: f32[0] = [];
        var edges: EdgeSetup[>..] = [];
        var offsets: i32[>..] = [];
        var order: i32[>..] = [];
        if fixed {
            var tile = first + (if dynamic { take_tile() } else { lane });
            while tile < tiles {
                let top = tile*TILE_H;
                let end = min(top+TILE_H,cfg.height);
                let band = Band { top,end };
                let hits = storage[..cfg.width*(end-top)];
                let span = shaders.order[shaders.offsets[tile]..shaders.offsets[tile+1]];
                let targets = pixels[top*cfg.width..end*cfg.width];
                if span.len == 0 && (cfg.transparent || cfg.pass != Pass.Beauty || s.environment_texture < 0) {
                    // Sum in the usual sample order once, so the sky on
                    // this strip is bit-identical to adjacent background.
                    var solid = float3_0;
                    if !cfg.transparent && cfg.pass == Pass.Beauty && s.environment != float3_0 {
                        let spp: f32 = cfg.spp;
                        let sky = s.environment*(1.0/spp);
                        for sample in cfg.spp { solid += sky; }
                    }
                    if end*cfg.width > blank || solid != float3_0 {
                        for &p in targets { p = solid; }
                    }
                    tile = if dynamic { first+take_tile() } else { tile+total };
                    continue;
                }
                if end*cfg.width > blank { clear_blank(targets,blank_rgb); }
                for sample in cfg.spp {
                    let pixel = pixel_sample(sample,cfg.spp,cfg.seed);
                    let cam = view(s.camera,cfg.width,cfg.height,pixel);
                    let jitter = float2 { cam.cx-0.5*(cfg.width-1), cam.cy-0.5*(cfg.height-1) };
                    rasterize_tile(cam,band,jitter,hits,none,shaders.plan,span,false,coverage_probe(tree,cfg,sample));
                    if cfg.transparent && !observe { count_covered(hits,GUARD+top*cfg.width); }
                    if shade { shade_strip(s,w,tree,grid,lut,shaders,cfg,cam,band,sample,hits,pixels,area); }
                    if observe { Observe(cam,band,hits); }
                }
                tile = if dynamic { first+take_tile() } else { tile+total };
            }
        } else {
            // With a separate plate, a worker owns the entire lens
            // sample. Otherwise it owns the same rows at every sample.
            let step = if split { 1 } else { total };
            var sample = if split { lane } else { 0 };
            while sample < cfg.spp {
                let pixel = pixel_sample(sample,cfg.spp,cfg.seed);
                let lens = lens_sample(sample,cfg.spp,cfg.seed,balanced_samples(cfg,observe));
                let cam = view(s.camera,cfg.width,cfg.height,pixel,lens);
                // Changing the lens moves the origin. Reproject for this sample
                // so the perspective and the physical focus plane agree.
                plan_tiles(w,cam,edges,offsets,order,s.materials);
                let start = GUARD + (if split { sample*count } else { 0 });
                let plate = dst.storage[start..start+count];
                var tile = if split { first } else { first+lane };
                while tile < tiles {
                    let top = tile*TILE_H;
                    let end = min(top+TILE_H,cfg.height);
                    let band = Band { top, end };
                    let hits = storage[..cfg.width*(end-top)];
                    if (split || sample == 0) && start-GUARD+end*cfg.width > blank {
                        clear_blank(plate[top*cfg.width..end*cfg.width],blank_rgb);
                    }
                    rasterize_tile(cam,band,float2_0,hits,none,edges,order[offsets[tile]..offsets[tile+1]],false,coverage_probe(tree,cfg,sample));
                    if cfg.transparent && !observe { count_covered(hits,start+top*cfg.width); }
                    if shade { shade_strip(s,w,tree,grid,lut,shaders,cfg,cam,band,sample,hits,plate,area); }
                    if observe { Observe(cam,band,hits); }
                    tile += step;
                }
                sample += if split { total } else { 1 };
            }
        }
    };
    if split {
        // Preserve the sample order and f32 rounding of the serial loop.
        // Cropped exposures only initialized the strips touching the window.
        let start = first*TILE_H*cfg.width;
        let end = min(cfg.height,tiles*TILE_H)*cfg.width;
        let source = dst.storage[GUARD..GUARD+copies*count];
        if cfg.transparent {
            let alpha = coverage_pages.storage[GUARD..GUARD+copies*count];
            for k in 1..copies {
                for i in start..end { alpha[i] += alpha[k*count+i]; }
            }
        }
        for i in start..end {
            let p .= pixels[i];
            const for <k> in [1,2,3] {
                if k < copies {
                    let v .= source[k*count+i];
                    p.x += v.x;
                    p.y += v.y;
                    p.z += v.z;
                }
            }
        }
    }
}
