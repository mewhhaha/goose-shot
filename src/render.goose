// The raster and path passes share a camera, world, material model and
// visibility convention. The framebuffer contains scene-linear radiance.
import .raster;
import .shadow;
import .bsdf;
import .sampling;
import .point;
import .textures;
import .transport;

enum Pass { Beauty, Albedo, Normal, Depth, Object, UV }

struct Render {
    width: i64 = 640,
    height: i64 = 360,
    spp: i64 = 4,
    bounces: i64 = 1,
    seed: u32 = 191,
    jobs: i64 = 1,
    pass: Pass = Pass.Beauty,
    depth_range: f32 = 20.0,
}

root struct Shading {
    lights: Emitter[>..] = [],
    patches: Patch[>..] = [],
    terms: Term[>..] = [],
    finishes: Finish[>..] = [],
}

fn prepare(s: const Scene&, cfg: Render, w: World&, tree: Tree&, grid: ShadowGrid&,
           lut: Energy&, shaders: Shading&) {
    bake(w, s);
    if cfg.pass == Pass.Depth { return; }
    shaders.patches.clear();
    shaders.terms.clear();
    for &f in w.facets {
        let a .= w.vertices[f.idx.x];
        let b .= w.vertices[f.idx.y];
        let c .= w.vertices[f.idx.z];
        let u = b.p - a.p;
        let h = c.p - a.p;
        let scale = 1.0 / length(cross(u,h));
        let flat = a.n == b.n && b.n == c.n;
        shaders.patches.push(Patch { a.p, if a.n == float3_0 { f.normal } else { a.n }, b.n-a.n, c.n-a.n,
                                     cross(h,f.normal)*scale, cross(f.normal,u)*scale, flat, f.material });
    }
    if cfg.pass != Pass.Beauty { return; }
    shaders.lights.clear();
    for &l in s.lights { shaders.lights.push(emitter(l)); }
    shaders.finishes.clear();
    for &m in s.materials {
        let f = finish(m);
        shaders.finishes.push(f);
        prepare_energy(lut, f.rough);
        make_terms(shaders.terms, f, lut);
    }
    grid.size = 0;
    if s.lights.len == 1 && s.lights[0].u == float3_0 {
        shadow_grid(grid, w, s.lights[0].center, 384);
    }
    if (grid.size == 0 && s.lights.len > 0) || cfg.bounces > 1 {
        build_tree(tree, w);
    }
}

struct SamplePoint {
    p: float3, n: float3, uv: float2, g: float3, front: bool,
}

fn surface(w: const World&, id: i32, p: float3, dir: float3, u: f32, t: f32) -> SamplePoint {
    let f .= w.facets[id];
    let a .= w.vertices[f.idx.x];
    let b .= w.vertices[f.idx.y];
    let c .= w.vertices[f.idx.z];
    var n = unit(a.n + (b.n-a.n)*u + (c.n-a.n)*t);
    let front = dot(f.normal, dir) <= 0.0;
    let g = if front { f.normal } else { -f.normal };
    if length_sq(n) < 0.5 { n = g; }
    else if dot(n, dir) > 0.0 { n = -n; }
    let uv = a.uv + (b.uv-a.uv)*u + (c.uv-a.uv)*t;
    SamplePoint { p, n, uv, g, front }
}

struct Emitter {
    center: float3, intensity: float3, u: float3, v: float3,
    normal: float3, area: f32, du: float3, dv: float3,
}

fn emitter(l: const Light&) -> Emitter {
    let cross_uv = cross(l.u, l.v);
    let extent = length(cross_uv);
    let n = unit(cross_uv);
    let k = if extent > 0.0 { 1.0/extent } else { 0.0 };
    Emitter { l.center, l.intensity, l.u, l.v, n, 4.0*extent,
              cross(l.v, n)*k, cross(n, l.u)*k }
}

// Explicit light samples. A panel's stored intensity is its radiance
// multiplied by area, canceling the uniform area PDF.
fn direct(lights: const Emitter[:], tree: const Tree&, grid: const ShadowGrid&, lut: const Energy&,
          f: const Finish&, pt: const SamplePoint&, id: i32, wo: float3, weights: const Lobes&,
          more: bool, key: u32, sample: i64, spp: i64) -> float3 {
    var light = float3_0;
    let nv = clamp(dot(pt.n, wo), 0.00001, 1.0);
    for &l, i in lights {
        var delta = l.center - pt.p;
        if l.area > 0.0 {
            let uv = panel_sample(sample, spp, key + (i as u32)*0x351e2b99);
            delta += l.u * uv.x + l.v * uv.y;
        }
        let d2 = max(1.0e-8, length_sq(delta));
        let dist = sqrt(d2);
        let wi = delta / dist;
        let nl = dot(pt.n, wi);
        if nl <= 0.0 { continue; }
        var scale = 1.0 / d2;
        if l.area > 0.0 {
            let side = -dot(l.normal, wi);
            if side <= 0.0 { continue; }
            scale *= side;
        }
        if grid.size > 0 {
            if blocked(grid, pt.p, id) { continue; }
        } else {
            let ray = trace(tree, pt.p + pt.g * 0.00001, wi, dist - 0.00002, id, true);
            if ray.id >= 0 { continue; }
        }
        let h = unit(wi + wo);
        let nh = cosine(dot(pt.n,h));
        if more && l.area > 0.0 {
            scale *= power_heuristic(1.0/(l.area*scale), density(weights,f,nv,nl,nh));
        }
        light += evaluate(f, lut, nv, nl, dot(wo,h), nh) * l.intensity * scale;
    }
    light
}

// Secondary rays sample the same panels through the BSDF. Combine both
// estimates with the power heuristic. Panels are invisible to the camera
// and do not obscure other lights or the environment.
fn reflect_panels(lights: const Emitter[:], p: float3, path: const Scatter&, limit: f32) -> float3 {
    var sum = float3_0;
    for &l in lights {
        if l.area <= 0.0 { continue; }
        let side = -dot(l.normal, path.wi);
        if side <= 0.0 { continue; }
        let d = p - l.center;
        let t = dot(l.normal,d) / side;
        if t <= 0.0 || t >= limit { continue; }
        let q = d + path.wi*t;
        if abs(dot(q,l.du)) > 1.0 || abs(dot(q,l.dv)) > 1.0 { continue; }
        let weight = if path.pdf == 0.0 { 1.0 } else {
            power_heuristic(path.pdf, t*t / (l.area*side))
        };
        sum += l.intensity * (weight / l.area);
    }
    sum
}

fn radiance(s: const Scene&, w: const World&, tree: const Tree&, grid: const ShadowGrid&,
            lut: const Energy&, shaders: const Shading&, cfg: Render, var pt: SamplePoint,
            var id: i32, var wo: float3, key: u32, sample: i64) -> float3 {
    var state = mix_bits(key) ^ mix_bits((sample as u32) + 0x8efd1463);
    var throughput = float3_1;
    var result = float3_0;
    for bounce in cfg.bounces {
        let mat = w.facets[id].material;
        let m .= s.materials[mat];
        var look = shaders.finishes[mat];
        let color = material_color(s, m, pt.uv, pt.p);
        if m.texture >= 0 {
            look.f0 = lerp(rgb(look.dielectric),color,m.metallic);
            look.kd = color * ((1.0-m.metallic)*(1.0-m.transmission));
        }
        let more = bounce+1 < cfg.bounces;
        let weights = lobes(m,look,dot(pt.n,wo));
        let light = direct(shaders.lights, tree, grid, lut, look, pt, id, wo, weights, more,
                           key + (bounce as u32)*0x36ab29d7, sample, cfg.spp);
        result += throughput * (m.emission + light);
        if !more { break; }
        let path = scatter(m,look,lut,weights,pt.n,wo,pt.front,color,state);
        throughput *= path.weight;
        if peak(throughput) <= 0.0 || !finite3(throughput) { break; }
        // Keep long, dim paths unbiased by dividing surviving weights by
        // the probability of continuing.
        if bounce >= 3 {
            let survival = clamp(peak(throughput), 0.05, 0.95);
            if next_random(state) >= survival { break; }
            throughput /= survival;
        }
        let side: f32 = if dot(pt.g,path.wi) < 0.0 { -1.0 } else { 1.0 };
        if side * dot(pt.n,path.wi) < 0.0 { break; }
        let origin = pt.p + pt.g*(side*0.00001);
        let h = trace(tree, origin, path.wi, 1.0e30, id, false);
        result += throughput * reflect_panels(shaders.lights,pt.p,path,h.t);
        if h.id < 0 {
            result += throughput * environment_color(s,path.wi);
            break;
        }
        id = h.id;
        pt = surface(w,id,origin + path.wi*h.t,path.wi,h.u,h.v);
        wo = -path.wi;
    }
    result
}

fn object_color(key: i32) -> float3 {
    let x = key as u32;
    v(uniform(3*x), uniform(3*x+1), uniform(3*x+2))
}

fn shade_strip(s: const Scene&, w: const World&, tree: const Tree&, grid: const ShadowGrid&,
               lut: const Energy&, shaders: const Shading&, cfg: Render, cam: const View&,
               band: Band, sample: i64, q: const f32[:], ids: const i32[:], out: float3[:]) {
    let spp: f32 = cfg.spp;
    let weight = 1.0 / spp;
    if cfg.pass == Pass.Beauty && grid.size > 0 && cfg.bounces == 1 && s.textures.len == 0 {
        point_strip(s, grid, shaders.patches, shaders.finishes, shaders.terms, cam, band, q, ids, out, weight);
        return;
    }
    for index in rows(band) {
        let y = band.top + index*band.stride;
        let row = index * cam.width;
        let output = out[y*cam.width..(y+1)*cam.width];
        for x in cam.width {
            let i = row + x;
            if q[i] == 0.0 {
                if cfg.pass == Pass.Beauty {
                    let bg = if s.environment_texture < 0 { s.environment }
                             else { environment_color(s, unit(camera_ray(cam, x, y))) };
                    output[x] += bg * weight;
                }
                continue;
            }
            let id = ids[i];
            let f .= w.facets[id];
            let d .= shaders.patches[id];
            let dir = camera_ray(cam, x, y);
            let p = cam.eye + dir / q[i];
            let delta = p - w.vertices[f.idx.x].p;
            let pt = surface(w, id, p, dir, dot(delta, d.du), dot(delta, d.dv));
            let m .= s.materials[f.material];
            var rgb_out = float3_0;
            match cfg.pass {
                Beauty => {
                    let key = (y*cam.width + x) as u32 + cfg.seed;
                    rgb_out = radiance(s, w, tree, grid, lut, shaders, cfg, pt, id, -unit(dir), key, sample);
                },
                Albedo => { rgb_out = material_color(s, m, pt.uv, pt.p); },
                Normal => { rgb_out = (pt.n + float3_1)*0.5; },
                UV => { rgb_out = v(fract(pt.uv.x), fract(pt.uv.y), 0.0); },
                Object => { rgb_out = object_color(f.object); },
                Depth => {},
            }
            output[x] += rgb_out * weight;
        }
    }
}

fn expose(s: const Scene&, w: const World&, tree: const Tree&, grid: const ShadowGrid&,
          lut: const Energy&, shaders: const Shading&, cfg: Render, storage: float3[>..]&) {
    let count = cfg.width * cfg.height;
    storage.resize(count + 2 * GUARD, float3_0);
    var n = min(cfg.height, cfg.jobs);
    if n > 1 && share_rgb(storage, 12) == 0 { n = 1; }
    let pixels = storage[GUARD..GUARD+count];
    workers(n) { lane, total =>
        let band = Band { lane, cfg.height, total };
        for index in rows(band) {
            let y = lane + index*total;
            for &p in pixels[y*cfg.width..(y+1)*cfg.width] { p = float3_0; }
        }
        var q: f32[>..] = [];
        var ids: i32[>..] = [];
        q.resize(rows(band)*cfg.width, 0.0);
        ids.resize(q.len, 0);
        for sample in cfg.spp {
            let cam = view(s.camera, cfg.width, cfg.height, pixel_sample(sample, cfg.spp, cfg.seed),
                           lens_sample(sample, cfg.spp, cfg.seed));
            rasterize(w, cam, band, q, ids);
            shade_strip(s, w, tree, grid, lut, shaders, cfg, cam, band, sample, q, ids, pixels);
        }
    };
}
