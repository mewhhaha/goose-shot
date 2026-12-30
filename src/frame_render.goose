// Shared film and asset bake entry points. Retain the same exposure,
// coloration and coverage conventions for CLI and library callers.
import .frame_cache;
import .coverage;
import .options;

// Develop the exact same bytes for loose frames and atlas cells.
fn frame_bytes(bytes: u8[>..]&, cfg: Render, grade: Grade, pixels: float3[:],
               area: Window, target: Window, alpha: const f32[:]) -> bool {
    let display = display_grade(cfg.pass,grade);
    if cfg.pass == Pass.Depth {
        for &p,i in pixels {
            let a = if alpha.len == 0 { 1.0 } else { alpha[i] };
            if p.x > 0.0 { p = rgb(max(0.0, a - p.x / cfg.depth_range)); }
        }
    }
    develop(pixels,area.width,area.height,display,bytes,cfg.jobs,shading_rate(cfg),area,cfg.width,cfg.height,alpha);
    let channels = if alpha.len == 0 { 3 } else { 4 };
    if channels == 4 { coverage::pack(bytes,alpha); }
    if area != target {
        // The destination is never ahead of the source. Compact rows in
        // place so a large request needs just one display byte buffer.
        let length = target.width*channels;
        for y in target.height {
            let first = ((target.y-area.y+y)*area.width+target.x-area.x)*channels;
            let out = y*length;
            for i in length { bytes[out+i] = bytes[first+i]; }
        }
        bytes.resize(length*target.height);
    }
    return display.curve != Curve.Linear;
}

// Unpack the embedded directional albedo table once for the whole film.
var film_energy = Energy {};

// Render a validated scene without the CLI. Result is camera-linear RGB.
// The depth pass stores positive axial distances in all three channels.
// A window keeps the projection, sample pattern and coordinates of the
// full image, returning just its requested rectangle in row-major order.
fn render(s: const Scene&, cfg: Render, dst: float3[>..]&, crop: Window = Window {}) {
    var world = World {};
    var tree = Tree {};
    var grid = ShadowGrid {};
    var shaders = Shading {};
    var state = frame_cache::State { world,tree,grid,shaders };
    render_sample(state,s,cfg,dst,crop,false,false);
}

// Premultiplied scene-linear color and geometric coverage, before grading.
// The underlying shared visibility buffers are copied into caller storage.
fn render_covered(s: const Scene&, var cfg: Render, pixels: float3[>..]&, alpha: f32[>..]&,
                  crop: Window = Window {}) {
    cfg.transparent = true;
    render(s,cfg,pixels,crop);
    alpha.clear();
    coverage::accumulate(alpha,cfg,frame_window(crop,cfg.width,cfg.height),pixels);
    coverage::resolve(alpha,cfg,1);
}

fn render_sample(state: frame_cache::State&, s: const Scene&, cfg: Render, dst: float3[>..]&,
                 crop: Window, reuse: bool, fixed_input: bool) -> frame_cache::Change {
    let area = frame_window(crop,cfg.width,cfg.height);
    let change = frame_cache::update(state,s,cfg,film_energy,reuse,fixed_input);
    render_prepared(state,s,cfg,dst,area);
    change
}

// Draw with a matching scene, camera plan and material setup already in
// memory. Screen passes can reuse the beauty sample's visibility setup.
fn render_prepared(state: frame_cache::State&, s: const Scene&, cfg: Render, dst: float3[>..]&, area: Window) {
    let shaders .= state.shaders;
    let rows = if area.width == cfg.width { 1 } else { area.height };
    let length = area.width*(area.height/rows);
    let base = GUARD + area.y*cfg.width + area.x;
    dst.clear();
    if cfg.pass == Pass.Depth {
        let cam = view(s.camera, cfg.width, cfg.height);
        render_depth(shaders.plan, shaders.offsets, shaders.order, cam, cfg.jobs,area,state.tree);
        for i in rows {
            let offset = base+i*cfg.width;
            for d in depth_pages.storage[offset..offset+length] { dst.push(rgb(d)); }
        }
    } else {
        expose(s,state.world,state.tree,state.grid,film_energy,shaders,cfg,area);
        for i in rows {
            let offset = base+i*cfg.width;
            dst.append(color_pages.storage[offset..offset+length]);
        }
    }
}
