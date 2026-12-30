// Orthographic card bakes in the coordinate system of an authored group.
namespace impostor;
import .frame_render;
import .inspect;
import .mesh_parts;
import .sprites;
import json;

struct Ring {
    views: i64 = 8,          // one for a single camera-facing card
    size: i64 = 128,
    pivot: float3 = float3_0,
    up: float3 = float3 { 0,1,0 },
    front: float3 = float3 { 0,0,1 },
    origin_deg: f32 = 0,     // positive around up, +Z toward +X for Y up
    reverse: bool = false,
    margin: i64 = 2,         // clear pixels inside each captured view
    padding: i64 = 1,
    extrude: i64 = 1,
    columns: i64 = 0,
    limit: i64 = 8192,
    fixed_light: bool = true,
    spp: i64 = 4,
    jobs: i64 = 1,
    bounces: i64 = 1,
}

struct ViewData {
    eye: float3, right: float3, up: float3, forward: float3,
    direction: float3, // object toward camera
    angle: f32 = 0,
}

root struct RingBake {
    sheet: sprite::Sheet&,
    views: ViewData[>..] = [],
    pivot: float3 = float3_0,
    span: f32 = 0,
    step: f32 = 0,
    fixed_light: bool = true,
}

// Select by placement so repeated instances of the same mesh can be
// included independently. Copy each unique local geometry only once.
// Rendering the group in its source space preserves world-space patterns.
fn subject(dst: Scene&, src: const Scene&, group: const i32[:]) -> const u8[:] {
    let checked = validate(src);
    if checked.len > 0 { return checked; }
    var selected: bool[>..] = [];
    selected.resize(src.instances.len,group.len == 0);
    for id in group {
        if id < 0 || id >= src.instances.len { return "impostor instance outside the scene"; }
        if selected[id] { return "duplicate impostor instance"; }
        selected[id] = true;
    }
    var ids: i32[>..] = [];
    ids.resize(src.meshes.len,-1);
    var mesh = Mesh {};
    dst.wear_layers.append(src.wear_layers);
    shader::copy(dst,src,0);
    for item,i in src.instances {
        if !selected[i] || !src.materials[item.material].camera_visible { continue; }
        if ids[item.mesh] == -1 {
            let err = extract_mesh(mesh,src,item.mesh);
            if err.len > 0 { return err; }
            ids[item.mesh] = add_mesh(dst,mesh);
        }
        let receiver = i as i32;
        for &p in src.decals[decal::first(src,receiver)..] {
            if p.receiver != receiver { break; }
            var copy = p;
            copy.receiver = dst.instances.len as i32;
            dst.decals.push(copy);
        }
        let wear = src.materials[item.material].wear_layer;
        if wear >= 0 { dst.wear_layers[wear].owner = dst.instances.len; }
        instance(dst,ids[item.mesh],item.transform,item.material);
    }
    if dst.instances.len == 0 { return "impostor needs a camera-visible subject"; }
    dst.materials.append(src.materials);
    dst.textures.append(src.textures);
    dst.texels.append(src.texels);
    dst.file_images = src.file_images;
    dst.lights.append(src.lights);
    dst.suns.append(src.suns);
    dst.environment = src.environment;
    dst.environment_texture = src.environment_texture;
    dst.environment_rotation = src.environment_rotation;
    dst.environment_strength = src.environment_strength;
    dst.exposure = src.exposure;
    ""
}

// All azimuths share this cylinder. Include the pivot so it remains
// representable even when the asset leans entirely to one side.
fn bounds(s: const Scene&, pivot: float3, up: float3) -> f32, f32, f32, const u8[:] {
    var low: f32 = 0;
    var high: f32 = 0;
    var radius2: f32 = 0;
    var refs = FaceReferences {};
    for item in s.instances {
        mark_references(refs,s,item.mesh);
        let r = s.meshes[item.mesh];
        let xf = item.transform;
        let rot = normalize(xf.rotation);
        for p,i in s.positions[r.first_vertex..r.first_vertex+r.vertex_count] {
            if !referenced(refs,i) { continue; }
            let delta = rotate(rot,p*xf.scale)+(xf.translation-pivot);
            let y = dot(delta,up);
            let r2 = length_sq(delta-up*y);
            if !is_finite(r2) || !is_finite(y) { return 0,0,0,"non-finite impostor bounds"; }
            radius2 = max(radius2,r2);
            low = min(low,y);
            high = max(high,y);
        }
    }
    return low,high,sqrt(radius2),"";
}

fn basis(cam: const View&, angle: f32 = 0) -> ViewData {
    ViewData { cam.eye,cam.right,cam.up,cam.forward,-cam.forward,angle }
}

fn capture(pixels: float3[>..]&, alpha: f32[>..]&, state: frame_cache::State&,
           s: const Scene&, cfg: Render) {
    let area = Window { 0,0,cfg.width,cfg.height };
    render_sample(state,s,cfg,pixels,area,true,true);
    alpha.clear();
    coverage::accumulate(alpha,cfg,area,pixels);
    coverage::resolve(alpha,cfg,1);
}

fn bake_ring(dst: RingBake&, src: const Scene&, group: const i32[:], options: Ring = Ring {}) -> const u8[:] {
    let size = options.size;
    if size < 4 || size > 8192 || options.margin < 1 || options.margin >= (size+1)/2 ||
       options.views < 1 || options.views > 512 || options.spp < 1 || options.spp > 65536 ||
       options.jobs < 1 || options.jobs > 64 || options.bounces < 1 || options.bounces > 64 {
        return "invalid impostor resolution, margin, views or render settings";
    }
    if !finite3(options.pivot) || !is_finite(length_sq(options.up)) || !is_finite(length_sq(options.front)) ||
       !is_finite(options.origin_deg) { return "invalid impostor pivot or orientation"; }
    let up = unit(options.up);
    let tangent = unit(cross(up,options.front));
    let zero = cross(tangent,up);
    if !(length_sq(zero) > 0.99) { return "impostor up and front need independent axes"; }
    var s = Scene {};
    let selected = subject(s,src,group);
    if selected.len > 0 { return selected; }
    let bottom,top,radius,problem = bounds(s,options.pivot,up);
    if problem.len > 0 { return problem; }
    let mid = (top+bottom)*0.5;
    let extent = max(2*radius,top-bottom);
    let span = extent*size/(size-2*options.margin);
    if !(span > 1e-8) || !is_finite(span) { return "empty or invalid impostor extent"; }
    let center = options.pivot+up*mid;
    // At large coordinates a whole texel can round away even when the
    // camera and pivot still project to the same center.
    let offset = center+rgb(0.5*span/size);
    if offset.x == center.x || offset.y == center.y || offset.z == center.z {
        return "impostor loses subpixel precision at this location";
    }
    let pivot = float2 { 0.5*size,(0.5+mid/span)*size };
    let settings = sprite::Settings { options.columns,options.padding,options.extrude,pivot,options.limit };
    let issue = sprite::begin(dst.sheet,size,size,options.views,settings);
    if issue.len != 0 { return issue; }
    dst.views.clear();
    dst.pivot = options.pivot;
    dst.span = span;
    dst.fixed_light = options.fixed_light;
    dst.step = (if options.reverse { -360.0 } else { 360.0 })/options.views;
    let cfg = Render { width: size,height: size,spp: options.spp,bounces: options.bounces,jobs: options.jobs,
                       pass: if options.fixed_light { Pass.Beauty } else { Pass.Albedo },transparent: true };
    var world = World {};
    var tree = Tree {};
    var grid = ShadowGrid {};
    var shaders = Shading {};
    var state = frame_cache::State { world,tree,grid,shaders };
    var colors: float3[>..] = [];
    var alpha: f32[>..] = [];
    var rgba: u8[>..] = [];
    let area = Window { 0,0,size,size };
    let origin: f32 = 360.0*fract(options.origin_deg/360.0);
    for i in options.views {
        let angle = origin+i*dst.step;
        let rad = angle*0.01745329252;
        let dir = zero*trig::cos(rad)+tangent*trig::sin(rad);
        s.camera = Camera { eye: center+dir*(radius+max(span,0.01)),aim: center,up: up,ortho_height: span };
        let cam = view(s.camera,size,size);
        let anchor = project(cam,options.pivot);
        if !finite3(s.camera.eye) || !(length_sq(cam.forward+dir) < 1e-8) || !finite3(anchor) ||
           abs(anchor.x+0.5-pivot.x) > 0.01 || abs(anchor.y+0.5-pivot.y) > 0.01 {
            return "impostor pivot loses precision at this location";
        }
        capture(colors,alpha,state,s,cfg);
        frame_bytes(rgba,cfg,Grade { exposure: s.exposure },colors,area,area,alpha);
        let err = sprite::push(dst.sheet,i,rgba);
        if err.len > 0 { return err; }
        dst.views.push(basis(cam,angle));
    }
    ""
}

// Nearest view around the first camera. At either pole azimuth is
// undefined, so the first view wins. Invalid directions return -1.
fn ring_index(bake: const RingBake&, direction: float3) -> i64 {
    let count = bake.views.len;
    if count == 0 || !is_finite(length_sq(direction)) || length_sq(direction) <= 0 { return -1; }
    let base = bake.views[0];
    let x = dot(direction,base.right);
    let z = dot(direction,base.direction);
    if count == 1 || x*x+z*z <= 1e-12*length_sq(direction) { return 0; }
    let turns = trig::atan2(x,z)/6.28318530718;
    let phase = fract(if bake.step < 0 { -turns } else { turns })*count;
    let index = (floor(phase) as i64)%count;
    let next = (index+1)%count;
    let epsilon = 1e-6*sqrt(x*x+z*z);
    if count == 2 {
        if abs(z) <= epsilon { return next; }
        return if z > 0 { 0 } else { 1 };
    }
    // Use the actual captured bisector. Rounding the ideal angle alone
    // can choose the previous view at a tie, especially across 360°.
    let middle = bake.views[index].direction+bake.views[next].direction;
    let side = dot(middle,base.direction)*x-dot(middle,base.right)*z;
    if (if bake.step < 0 { -side } else { side }) >= -epsilon { return next; }
    index
}

fn xyz(out: u8[>..]&, key: const u8[:], p: float3) {
    format(out,",\"",key,"\":[",p.x,",",p.y,",",p.z,"]");
}

fn camera_record(out: u8[>..]&, frame: ViewData, cell: Window) {
    format(out,"{\"rect\":[",cell.x,",",cell.y,",",cell.width,",",cell.height,"]");
    xyz(out,"direction",frame.direction);
    xyz(out,"eye",frame.eye);
    xyz(out,"right",frame.right);
    xyz(out,"up",frame.up);
    xyz(out,"forward",frame.forward);
}

fn save_ring(bake: const RingBake&, path: const u8[:]) -> const u8[:] {
    let grid .= bake.sheet.layout;
    if bake.views.len == 0 || bake.views.len != grid.count || bake.sheet.frames.len != grid.count {
        return "incomplete impostor ring";
    }
    var sidecar: u8[>..] = [];
    let problem = sprite::check_paths(sidecar,path);
    if problem.len != 0 { return problem; }
    var out: u8[>..] = [];
    out.append("{\"version\":1,\"kind\":\"ring\",\"image\":");
    var start = 0;
    for ch,i in path { if ch == '/' { start = i+1; } }
    json::format_string(out,path[start..]);
    format(out,",\"origin\":\"top-left\",\"color_space\":\"srgb\",\"alpha\":\"straight\",\"lighting\":\"",
           if bake.fixed_light { "fixed" } else { "albedo" },"\",\"size\":[",grid.width,",",grid.height,
           "],\"pivot_px\":[",grid.pivot.x,",",grid.pivot.y,"],\"span\":",bake.span,
           ",\"padding\":",grid.padding,",\"extrude\":",grid.extrude,",\"step_degrees\":",bake.step);
    xyz(out,"pivot",bake.pivot);
    xyz(out,"up",bake.views[0].up);
    out.append(",\"views\":[");
    for frame,i in bake.views {
        if i > 0 { out.push(','); }
        camera_record(out,frame,sprite::rect(grid,i));
        let half = 0.5*abs(bake.step);
        format(out,",\"angle_degrees\":",frame.angle,",\"range_degrees\":[",frame.angle-half,",",frame.angle+half,"]}");
    }
    out.append("]}\n");
    let issue = save_rgba(path,grid.width,grid.height,bake.sheet.pixels);
    if issue.len > 0 { return issue; }
    if !write_file_atomic(sidecar,out) { return "unable to write impostor metadata"; }
    ""
}
