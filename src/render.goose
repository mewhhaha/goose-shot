// The raster and path passes share a camera, world, material model and
// visibility convention. The framebuffer contains scene-linear radiance.
import .raster;
import .shadow;
import .bsdf;
import .sampling;
import .point;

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

fn direct(s: const Scene&, tree: const Tree&, grid: const ShadowGrid&, lut: const Energy&,
          f: const Finish&, pt: const SamplePoint&, id: i32, wo: float3, state: u32&) -> float3 {
    var light = float3_0;
    let nv = max(0.00001, dot(pt.n, wo));
    for &l in s.lights {
        var delta = l.center - pt.p;
        let panel = l.u != float3_0;
        if panel {
            let du = 2.0 * next_random(state) - 1.0;
            let dv = 2.0 * next_random(state) - 1.0;
            delta += l.u * du + l.v * dv;
        }
        let d2 = max(1.0e-8, length_sq(delta));
        let dist = sqrt(d2);
        let wi = delta / dist;
        let nl = dot(pt.n, wi);
        if nl <= 0.0 { continue; }
        var scale = 1.0 / d2;
        if panel {
            let side = -dot(unit(cross(l.u,l.v)), wi);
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
        light += evaluate(f, lut, nv, nl, dot(wo,h), cosine(dot(pt.n,h))) * l.intensity * scale;
    }
    light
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
    if cfg.pass == Pass.Beauty && grid.size > 0 && cfg.bounces == 1 {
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
                if cfg.pass == Pass.Beauty { output[x] += s.environment * weight; }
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
                    let key = (y*cam.width + x) as u32;
                    var state = mix_bits(key + cfg.seed) ^ mix_bits(sample as u32);
                    let wo = -unit(dir);
                    let look .= shaders.finishes[f.material];
                    rgb_out = m.emission + direct(s, tree, grid, lut, look, pt, id, wo, state);
                },
                Albedo => { rgb_out = m.albedo; },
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
