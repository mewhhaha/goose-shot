import .fixture;
import render from "../src";
import binary;
import os;

fn number(b: u8[:], limit: i64) -> i64 {
    let n, ok = parse_int(b);
    assert(ok && n > 0 && n <= limit);
    return n;
}

fn main() {
    let a = args();
    if a.len < 8 || a.len > 10 {
        write_stderr("usage: render depth|rgb|lambert input.mesh output.f32 width height spp repeats [jobs [--exact]]\n");
        exit(2);
    }
    let exact = a.len == 10;
    if exact { assert(a[9] == "--exact"); }
    let jobs = if a.len >= 9 { number(a[8], 64) } else { 1 };
    let width = number(a[4], 32768);
    let height = number(a[5], 32768);
    assert(width * height <= 33554432);
    let spp = number(a[6], 1024);
    let runs = number(a[7], 1000);
    let depth_only = a[1] == "depth";
    assert((depth_only && spp == 1) || a[1] == "rgb" || a[1] == "lambert");
    var scene = Scene {};
    fixture(scene, a[2], a[1] == "lambert");
    let cfg = Render { width: width, height: height, spp: spp, jobs: jobs, interpolate: !exact,
                       pass: if depth_only { Pass.Depth } else { Pass.Beauty } };
    var tree = Tree {};
    var grid = ShadowGrid {};
    var lut = Energy {};
    var shaders = Shading {};
    let start = clock_ns();
    var w = World {};
    prepare(scene, cfg, w, tree, grid, lut, shaders);
    let cam = view(scene.camera, width, height);
    let setup = (clock_ns() - start) / 1000000.0;
    var timings: f64[>..] = [];
    for i in runs + 1 {
        let t = clock_ns();
        if depth_only { render_depth(shaders.plan, shaders.offsets, shaders.order, cam, jobs); }
        else { expose(scene, w, tree, grid, lut, shaders, cfg); }
        timings.push((clock_ns() - t) / 1000000.0);
    }
    var raw: u8[>..] = [];
    if depth_only {
        for d in depth_pages.storage[GUARD..GUARD+width*height] { binary::write_f32le(raw, d); }
    } else {
        for p in color_pages.storage[GUARD..GUARD+width*height] {
            binary::write_f32le(raw, p.x);
            binary::write_f32le(raw, p.y);
            binary::write_f32le(raw, p.z);
        }
    }
    assert(write_file(a[3], raw));
    var line: u8[>..] = [];
    format(line, "{\"mode\":\"", a[1], "\",\"width\":", width, ",\"height\":", height,
           ",\"spp\":", spp, ",\"vertices\":", w.vertices.len, ",\"triangles\":", w.facets.len,
           ",\"setup_ms\":", setup, ",\"warmup_ms\":", timings[0], ",\"times_ms\":[");
    for i in runs {
        if i > 0 { line.push(','); }
        format(line, timings[i+1]);
    }
    format(line, "]}");
    print(line);
}
