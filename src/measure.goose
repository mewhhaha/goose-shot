// Per-pose timings use the same preparation and worker paths as rendering.
// The first exposure warms the allocator, shared pages and CPU caches.
import .render;
import os;

struct Timings {
    setup_ms: f64 = 0.0, warmup_ms: f64 = 0.0,
    vertices: i64 = 0, triangles: i64 = 0,
    times_ms: f64[..1000] = [],
}

fn measure(s: const Scene&, cfg: Render, trials: i64, report: Timings&, crop: Window = Window {}) {
    assert(trials > 0 && trials <= 1000);
    var w = World {};
    var tree = Tree {};
    var grid = ShadowGrid {};
    var lut = Energy {};
    var shaders = Shading {};
    let start = clock_ns();
    prepare(s, cfg, w, tree, grid, lut, shaders);
    let cam = view(s.camera, cfg.width, cfg.height);
    report.setup_ms = (clock_ns() - start) / 1000000.0;
    report.vertices = w.vertices.len;
    report.triangles = w.facets.len;
    report.times_ms.clear();
    for i in trials+1 {
        let t = clock_ns();
        if cfg.pass == Pass.Depth {
            render_depth(shaders.plan, shaders.offsets, shaders.order, cam, cfg.jobs,crop,tree);
        } else {
            expose(s, w, tree, grid, lut, shaders, cfg,crop);
        }
        let elapsed = (clock_ns() - t) / 1000000.0;
        if i == 0 { report.warmup_ms = elapsed; }
        else { report.times_ms.push(elapsed); }
    }
}

fn median_ms(report: const Timings&) -> f64 {
    var ordered: f64[..1000] = [];
    for t in report.times_ms {
        var i = ordered.len;
        ordered.push(t);
        while i > 0 && t < ordered[i-1] {
            ordered[i] = ordered[i-1];
            i -= 1;
        }
        ordered[i] = t;
    }
    let count = ordered.len;
    assert(count > 0);
    0.5 * (ordered[(count-1)/2] + ordered[count/2])
}

fn pass_name(pass: Pass) -> const u8[:] {
    match pass {
        Beauty => "beauty", Albedo => "albedo", Normal => "normal",
        Geometric => "geometric", Position => "position", Depth => "depth",
        Roughness => "roughness", Metallic => "metallic", Emission => "emission",
        Object => "object", UV => "uv", VertexAlpha => "vertex-alpha",
    }
}

fn print_timings(r: const Timings&, cfg: Render, frame: i64, mode: const u8[:], crop: Window = Window {}) {
    let count = if cfg.pass == Pass.Depth { 1 } else { cfg.spp };
    var line: u8[>..] = [];
    format(line, "{\"mode\":\"",mode,"\",\"frame\":",frame,",\"width\":",cfg.width,
           ",\"height\":",cfg.height,",\"spp\":",count,",\"jobs_requested\":",cfg.jobs,
           ",\"shade_block\":",shading_rate(cfg),",\"bounces\":",cfg.bounces,
           ",\"balanced_preview\":",balanced_samples(cfg));
    format_window(line,crop);
    format(line,",\"vertices\":",r.vertices,",\"triangles\":",r.triangles,
           ",\"setup_ms\":",r.setup_ms,",\"warmup_ms\":",r.warmup_ms,
           ",\"first_frame_ms\":",r.setup_ms+r.warmup_ms,",\"median_ms\":",median_ms(r),
           ",\"times_ms\":[");
    for ms,i in r.times_ms {
        if i > 0 { line.push(','); }
        format(line,ms);
    }
    format(line,"]}");
    print(line);
}
