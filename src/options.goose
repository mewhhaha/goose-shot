import .animation;
import .roughness;
import .sprites;
import .costs;
import .importers;
import .qa;
import .render;
import .grade;
import .gpu_preview;
import .layers_types;
import .format_path;
import .file_info;
import os;
import json;

struct Film {
    title: const u8[:],
    frames: i64 = 120,
    fps: i64 = 60,
    render: Render = Render { jobs: 4 },
    params: Param[..32] = [],
    grade: Grade = Grade {},
}

enum MapSlot { Color, Normal, MetallicRoughness, Roughness, Emission, Clearcoat, CoatRoughness, Transmission, Occlusion }
struct MapOption {
    material: i64, slot: MapSlot, path: const u8[:],
    channel: ScalarChannel = ScalarChannel.Red, smoothness: bool = false,
    argument: i64 = -1, // distinguish repeated --map options on a late decode failure
}

enum FilmQuery { None, Info, Params, Help, Readers }

struct Options {
    sky: const u8[:] = "",
    sky_rotation: f32 = 0.0,
    sky_gain: f32 = 1.0,
    maps: MapOption[..32] = [],
    still: const u8[:] = "",
    default_still: const u8[:] = "still.png",
    directory: const u8[:] = "",
    atlas: const u8[:] = "",
    sheet: sprite::Settings = sprite::Settings {},
    resuming: bool = false,
    preview_link: gpu_preview::Link = gpu_preview::Link.Off,
    preview_strict: bool = false,
    preview_id: const u8[:] = "",
    extension: const u8[:] = "png",
    layered: bool = false, layers: layers::Passes = layers::Passes {},
    matte_paths: bool = false, matte_solo: const u8[:] = "",
    model: const u8[:] = "", godot_bundle: bool = false, decal_bundle: bool = false,
    report: const u8[:] = "", costs: cost::Check = cost::Check {},
    animation: const u8[:] = "", animation_substeps: i64 = 1,
    factors: MaterialTarget[..64] = [],
    vat_path: const u8[:] = "",
    vat_instance: i64 = 0, vat_limit: i64 = 4096, vat_mib: i64 = 256, vat_substeps: i64 = 1,
    input: const u8[:] = "",
    variant: const u8[:] = "",
    custom: importer::Settings = importer::Settings {},
    query: FilmQuery = FilmQuery.None, input_deps: bool = false,
    defaults: f32[..32] = [],
    clip: i64 = -1,
    clip_name: const u8[:] = "",
    fit: bool = false,
    input_camera: i64 = -1, input_lights: bool = false,
    export_camera: bool = false, export_lights: bool = false,
    crop: Window = Window {},
    first: i64 = 0, last: i64 = -1,
    trials: i64 = 0,
    audit: bool = false, strict: bool = false,
    qa_name: const u8[:] = "",
    qa_settings: qa::Settings = qa::Settings {},
    picked: bool = false, pick_lights: bool = false, x: i64 = 0, y: i64 = 0,
    aperture: f32 = -1.0,
    ortho_height: f32 = -1.0,
    shutter: f32 = 0.0, temporal: i64 = 1,
    lint: bool = false, scout: bool = false, quiet: bool = false, pipe: bool = false,
    progress: bool = false, json_output: bool = false,
    selection: i64[>..] = [],
}

fn fail(msg: const u8[:], code: const u8[:] = "", key: const u8[:] = "", bounds: const u8[:] = "") {
    if diagnostic::current.enabled { diagnostic::error(msg,code,key,bounds); }
    write_stderr("goose-shot: ");
    write_stderr(msg);
    write_stderr("\n");
    exit(2);
}

// Compare identities so a different spelling of the same name cannot
// turn a posed export into a lost rig.
fn same_file(path: const u8[:], destination: const i64[6]&) -> bool {
    if path.len == 0 { return false; }
    var info: i64[6] = [0; 6];
    wt_stat(path, info) != 0 && info[4] == destination[4] && info[5] == destination[5]
}

fn check_output(opt: const Options&, path: const u8[:]) {
    if path.len == 0 || (opt.input.len == 0 && opt.sky.len == 0 && opt.maps.len == 0) { return; }
    var info: i64[6] = [0; 6];
    if wt_stat(path,info) == 0 { return; }
    if same_file(opt.input,info) { fail(str("choose a separate output file for --input ",opt.input)); }
    if same_file(opt.sky,info) { fail(str("choose a separate output file for --environment ",opt.sky)); }
    for map in opt.maps {
        if same_file(map.path,info) { fail(str("choose a separate output file for --map ",map.path)); }
    }
}

fn help(spec: const Film&) {
    print(spec.title, "   ", spec.frames, " frames at ", spec.fps, " fps");
    print("  --still FILE        PNG or PPM display image, EXR or PFM linear image");
    print("  --stills DIR        Render f000000.png, f000001.png, ...");
    print("  --atlas FILE        RGBA sprite atlas PNG and JSON playback metadata");
    print("  --columns N         Atlas columns (default auto)");
    print("  --padding N         Clear pixels outside each extrusion (default 1)");
    print("  --extrude N         Duplicate this many edge pixels (default 1)");
    print("  --pivot X,Y         Anchor in source pixels from top left (default center)");
    print("  --atlas-limit N     Maximum atlas edge (default 8192)");
    print("  --transparent       Transparent camera misses for RGBA PNG or multilayer EXR");
    print("  --layers LIST       Multilayer EXR, all or a comma-separated selection of");
    print("                      beauty,depth,normal,emission,object,material");
    print("  --matte-pairs N     Cryptomatte pairs per ID type (1–8, default 3)");
    print("  --matte-paths       Use full node paths in object matte labels");
    print("  --matte-solo NAME   Isolate a subject in an object-only or material-only EXR");
    print("  --resume            Reuse verified frames from --stills DIR (PPM with --pipe or movie)");
    print("  --pipe              Stream binary PPM frames to stdout");
    print("  --progress          Report streamed frame numbers on stderr");
    print("  --format EXT        png, ppm, exr or pfm for --stills");
    print("  --at fN | Ns        Frame, seconds or an ordered list like f0,0.5s,f32");
    print("  --range A:B         Inclusive frame range for a sequence or inspection");
    print("  --size WxH          Output resolution");
    print("  --crop X,Y,W,H      Render a rectangle in full-frame pixels from the top left");
    print("  --draft             Preview at up to 320 pixels on the long side, 1 spp, 1 bounce");
    print("  --preview           Full-size lighting review, 4 spp, 5 bounces, shared shading and denoising");
    print("  --shade-block N     Share lighting within 2x2 or 4x4 blocks for previews (default 1)");
    print("  --filter-gloss      Filter distant roughness, coat and normal maps");
    print("  --exact             Disable interpolation and shared lighting");
    print("  --spp N             Samples per pixel");
    print("  --bounces N         1 for direct light, higher for indirect paths");
    print("  --jobs N            Worker processes, 1 to 64");
    print("  --seed N            Reproducible sample key");
    print("  --pass NAME         beauty, depth, normal, geometric, position, albedo,");
    print("                      roughness, metallic, emission, object, vertex-alpha or uv");
    print("  --depth-range D     Distance mapped to black in a display depth image");
    print("  --ortho HEIGHT      Vertical span in world units, zero for perspective");
    print("  --aperture R        Lens radius, zero for pinhole");
    print("  --shutter DEG       Motion blur over a fraction of a frame, 0 to 360");
    print("  --temporal N        Time samples across the shutter");
    print("  --exposure N        Linear display gain");
    print("  --denoise N         Edge-aware filter strength, 0 to 1");
    print("  --denoise-passes N  Edge-aware filter passes, 1 to 5");
    print("  --denoise-range R   Relative color tolerance, 0 to 1");
    print("  --curve NAME        aces, srgb or linear");
    print("  --params            Show adjustable parameters");
    print("  --set NAME=VALUE    Override a parameter without rebuilding");
    print("  --export FILE       Export this pose to GLB, glTF or OBJ");
    print("  --export-decals FILE.glb  Write a GLB and editable local decal sidecar");
    print("  --export-godot FILE.glb  Write a GLB and editable surface shader files");
    print("  --asset-report FILE   Save GLB or glTF cost breakdown as JSON");
    print("  --budgets FILE --profile NAME  Check inclusive per-asset limits");
    print("  --budget-strict      Block over-budget exports before publishing");
    print("  --lod NAME           Identify this level in the report and log");
    print("  --export-animation FILE  Save moving instance transforms to GLB or glTF");
    print("  --animation-substeps N   Divide each selected key interval into N steps (1 to 64)");
    print("  --animate-material N.PROPERTY   Include emission or base-color keys");
    print("  --export-vat FILE   Bake a fixed-topology instance to .gsvat");
    print("  --vat-instance N    Zero-based instance to bake (default 0)");
    print("  --vat-limit N       Maximum texture side in pixels (default 4096)");
    print("  --vat-substeps N    Split each selected frame interval into N samples");
    print("  --vat-mib N         Maximum total file size in MiB (default 256)");
    print("  --input FILE        Replace geometry from GLB, glTF or OBJ");
    print("  --variant NAME      Preview a named material variant");
    print("  --fit               Frame the current --input pose in the active camera");
    print("  --input-camera N    Use glTF camera N on its first active node, starting at zero");
    print("  --input-lights      Replace film direct lighting with input punctual sources");
    print("  --export-camera     Add the film camera to the exported glTF hierarchy");
    print("  --export-lights     Add the film punctual lights to the exported glTF hierarchy");
    print("  --readers           List project importers, options and features as JSON");
    print("  --reader-option KEY=VALUE  Pass a custom input option");
    print("  --require-input TAG  Require a feature from the selected reader");
    print("  --input-deps        List additional input paths on a quiet export");
    print("  --clip N|NAME       Sample a glTF animation by zero-based index or name");
    print("  --clip-name NAME    Select a literal name, including numeric names");
    print("  --map N.roughness=FILE   Linear red channel. Use smoothness for 1-x");
    print("                           Append -r, -g, -b or -a to select a channel");
    print("  --map N=FILE        Modulate material N with a color texture");
    print("  --map N.SLOT=FILE   Override normal, metallic-roughness, emission,");
    print("                      clearcoat, coat-roughness, transmission or occlusion");
    print("  --environment FILE  Lat-long PNG, JPEG, PPM, HDR or PFM environment");
    print("  --env-rotation DEG  Y rotation of the environment");
    print("  --env-strength N    Linear environment gain");
    print("  --lint              Check scene data over the selected frames");
    print("  --qa                Find framing issues and jumps, report JSON Lines");
    print("  --qa-object ID      Check only this zero-based object index");
    print("  --qa-name NAME      Follow a unique name or /path of named nodes");
    print("  --qa-all            Include oversized backgrounds");
    print("  --qa-margin PX      Inset the frame by this many pixels on each side");
    print("  --qa-jump PX        Maximum center motion per frame, 0 disables");
    print("  --qa-strict         Return code 3 when --qa finds issues");
    print("  --measure N         Report setup, first frame and N warm timings as JSON");
    print("  --scout             Report projected object bounds without rendering");
    print("  --pick X,Y          Inspect the centre ray of one pixel");
    print("  --lights            Add direct lighting and shadow details to --pick");
    print("  --json              JSON for --params, --lint, --info, --pick or --scout and errors");
    print("  --info              Print title and effective render settings as JSON");
    print("  --quiet             Omit frame timings");
}

fn integer(s: u8[:], lo: i64, hi: i64, message: const u8[:] = "expected an integer in the supported range") -> i64 {
    let n, ok = parse_int(s);
    if !ok || n < lo || n > hi {
        fail(message,if ok { "out_of_range" } else { "invalid_integer" },
             "",str(",\"min\":",lo,",\"max\":",hi));
    }
    return n;
}

fn decimal(s: u8[:], lo: f32, hi: f32) -> f32 {
    let x, ok = parse_flt(s);
    if !ok || !is_finite(x) || x as f32 < lo || x as f32 > hi {
        let code = if ok && is_finite(x) { "out_of_range" } else { "invalid_number" };
        fail("expected a finite number in the supported range",code,"",str(",\"min\":",lo,",\"max\":",hi));
    }
    return x as f32;
}

fn pair(s: u8[:], sep: u8, low: i64, high: i64, message: const u8[:]) -> i64, i64 {
    let k = position(s, sep);
    if k <= 0 || k + 1 >= s.len { fail("expected two separated integers"); }
    return integer(s[..k],low,high,message), integer(s[k+1..],low,high,message);
}

fn crop_rect(s: u8[:]) -> Window {
    var xywh: i64[4] = [0; 4];
    var start = 0;
    for i in 4 {
        let next = position(s[start..],',');
        if (i < 3 && next <= 0) || (i == 3 && (next >= 0 || start == s.len)) {
            fail("--crop expects X,Y,W,H in full-frame pixels");
        }
        let end = if next < 0 { s.len } else { start+next };
        xywh[i] = integer(s[start..end],if i < 2 { 0 } else { 1 },32768);
        start = end+1;
    }
    Window { xywh[0],xywh[1],xywh[2],xywh[3] }
}

fn check_crop(crop: Window, width: i64, height: i64) {
    if crop.width > 0 && !valid_window(crop,width,height) {
        fail(str("--crop lies outside the ",width,"x",height," image"),"invalid_crop","--crop");
    }
}

fn pick_pixel(s: u8[:]) -> i64, i64 {
    let k = position(s, ',');
    let message = "--pick requires two nonnegative pixel coordinates, for example --pick 320,180";
    if k <= 0 || k + 1 >= s.len { fail(message); }
    let x, valid_x = parse_int(s[..k]);
    let y, valid_y = parse_int(s[k+1..]);
    if !valid_x || !valid_y || x < 0 || y < 0 { fail(message); }
    return x,y;
}

fn frame_at(s: u8[:], spec: const Film&) -> i64 {
    if s.len > 0 && s[0] == 'f' { return integer(s[1..], 0, spec.frames-1); }
    if s.len > 0 && s[s.len-1] == 's' {
        let t, ok = parse_flt(s[..s.len-1]);
        if !ok || !is_finite(t) || t < 0.0 || t * spec.fps >= spec.frames {
            fail("time is outside the film","invalid_time","",
                 str(",\"min\":0,\"max_exclusive\":",spec.frames/(spec.fps as f64)));
        }
        return floor(t * spec.fps + 1.0e-9) as i64;
    }
    return integer(s, 0, spec.frames-1);
}

// Keep contiguous ranges implicit. A sparse review list draws only the
// requested poses and keeps the original frame numbers in file names.
fn select_poses(opt: Options&, spec: const Film&, value: u8[:]) {
    var start = 0;
    for i in value.len+1 {
        if i < value.len && value[i] != ',' { continue; }
        if i == start { fail("missing frame in --at list"); }
        let frame = frame_at(value[start..i],spec);
        if opt.selection.len == 0 { opt.first = frame; }
        else if frame <= opt.last { fail("use increasing, distinct frames in --at"); }
        opt.selection.push(frame);
        opt.last = frame;
        start = i+1;
    }
}

fn override_param(spec: Film&, value: u8[:]) {
    let eq = position(value, '=');
    if eq <= 0 || eq+1 == value.len { fail("expected --set name=value","malformed_parameter"); }
    for &p in spec.params {
        if p.name == value[..eq] {
            p.value = decimal(value[eq+1..], p.low, p.high);
            return;
        }
    }
    fail("unknown parameter, use --params to list controls","unknown_parameter");
}

// Movie tags must describe the same bytes saved by the display passes.
fn display_grade(pass: Pass, grade: Grade) -> Grade {
    if pass == Pass.Beauty { return grade; }
    Grade { curve: if pass == Pass.Albedo { Curve.SRGB } else { Curve.Linear } }
}

fn parse_pass(name: const u8[:]) -> Pass {
    if name == "beauty" { return Pass.Beauty; }
    if name == "depth" { return Pass.Depth; }
    if name == "normal" { return Pass.Normal; }
    if name == "geometric" { return Pass.Geometric; }
    if name == "position" { return Pass.Position; }
    if name == "roughness" { return Pass.Roughness; }
    if name == "metallic" { return Pass.Metallic; }
    if name == "emission" { return Pass.Emission; }
    if name == "albedo" { return Pass.Albedo; }
    if name == "object" { return Pass.Object; }
    if name == "vertex-alpha" { return Pass.VertexAlpha; }
    if name == "uv" { return Pass.UV; }
    fail("unknown pass");
    return Pass.Beauty;
}

// Preserve the authored framing for a quick motion check. Round the
// short axis to the nearest pixel and never enlarge a small film.
fn draft_size(w: i64, h: i64) -> i64, i64 {
    let edge = max(w,h);
    if edge <= 320 || edge > 32768 || min(w,h) <= 0 { return w,h; }
    return max(1,(w*320 + edge/2)/edge), max(1,(h*320 + edge/2)/edge);
}

fn parse_layers(value: u8[:], pairs: i64) -> layers::Passes {
    if value == "all" { return layers::Passes { pairs: pairs }; }
    var p = layers::Passes { false,false,false,false,false,false,pairs };
    for name in split(value,',') {
        if name == "beauty" && !p.beauty { p.beauty = true; }
        else if name == "depth" && !p.depth { p.depth = true; }
        else if name == "normal" && !p.normal { p.normal = true; }
        else if name == "emission" && !p.emission { p.emission = true; }
        else if name == "object" && !p.object { p.object = true; }
        else if name == "material" && !p.material { p.material = true; }
        else { fail("unknown, empty or repeated --layers pass"); }
    }
    p
}

fn request_query(opt: Options&, query: FilmQuery) {
    if opt.query != FilmQuery.None && opt.query != query {
        fail("choose one of --info, --params, --help or --readers");
    }
    opt.query = query;
}

// Run only after all options have been validated, before opening inputs
// or creating any output. This also covers the export-only parse paths.
fn print_query(spec: const Film&, opt: const Options&, readers: const importer::Reader[:]) {
    if opt.query == FilmQuery.Help { help(spec); return; }
    if opt.query == FilmQuery.Readers { importer::describe(readers); return; }
    if opt.query == FilmQuery.Params {
        if opt.json_output {
            var line: u8[>..] = [];
            line.append("{\"version\":1,\"type\":\"params\",\"title\":");
            diagnostic::text(line,spec.title);
            line.append(",\"params\":[");
            for p,i in spec.params {
                if i > 0 { line.push(','); }
                line.append("{\"name\":");
                json::format_string(line,p.name);
                format(line,",\"min\":",p.low,",\"max\":",p.high,",\"default\":",opt.defaults[i],
                       ",\"value\":",p.value,"}");
            }
            line.append("]}");
            print(line);
            return;
        }
        for p in spec.params { print(p.name,"=",p.value,"  [",p.low,", ",p.high,"]"); }
        return;
    }
    let r = spec.render;
    let samples = if r.pass == Pass.Depth { 1 } else { r.spp };
    var line: u8[>..] = [];
    format(line, "{\"title\":");
    json::format_string(line, spec.title);
    format(line, ",\"frames\":", spec.frames, ",\"fps\":", spec.fps, ",\"width\":", r.width,
           ",\"height\":", r.height, ",\"spp\":", samples, ",\"bounces\":", r.bounces,
           ",\"shade_block\":", shading_rate(r), ",\"balanced_preview\":", balanced_samples(r));
    format_window(line,opt.crop);
    line.push('}');
    print(line);
}

fn parse_options(spec: Film&, opt: Options&, arguments: u8[:][:]) {
    let r .= spec.render;
    var selected = false;
    var movie_info = false;
    var qa_option = false;
    var format_chosen = false;
    var single_pass = false;
    var pairs_chosen = false;
    var sheet_option = false;
    var lod_option = false;
    var size_chosen = false;
    var spp_chosen = false;
    var bounces_chosen = false;
    var block_chosen = false;
    var strength_chosen = false;
    var passes_chosen = false;
    var range_chosen = false;
    var draft = false;
    var preview = false;
    var angle_chosen = false;
    var temporal_chosen = false;
    var animation_option = false;
    var vat_option = false;
    if opt.json_output {
        for p,i in spec.params {
            if !events::valid_text(p.name) || p.name.len == 0 || !is_finite(p.low) ||
               !is_finite(p.high) || !is_finite(p.value) || p.value < p.low || p.value > p.high {
                diagnostic::error("expected a named parameter with finite bounds containing its default",
                                  "invalid_parameter","","",p.name);
            }
            for previous in spec.params[..i] {
                if previous.name == p.name {
                    diagnostic::error("duplicate film parameter","duplicate_parameter","","",p.name);
                }
            }
            opt.defaults.push(p.value);
        }
    }
    var i = 1;
    while i < arguments.len {
        let key = arguments[i];
        i += 1;
        diagnostic::option(i-1);
        if key == "--json" { continue; }
        if key == "--help" || key == "-h" { request_query(opt,FilmQuery.Help); continue; }
        if key == "--info" { request_query(opt,FilmQuery.Info); continue; }
        if key == "--params" { request_query(opt,FilmQuery.Params); continue; }
        if key == "--readers" { request_query(opt,FilmQuery.Readers); continue; }
        if key == "--matte-paths" { opt.matte_paths = true; continue; }
        if key == "--transparent" { r.transparent = true; continue; }
        if key == "--input-deps" { opt.input_deps = true; continue; }
        if key == "--fit" { opt.fit = true; continue; }
        if key == "--input-lights" { opt.input_lights = true; continue; }
        if key == "--export-camera" { opt.export_camera = true; continue; }
        if key == "--export-lights" { opt.export_lights = true; continue; }
        if key == "--budget-strict" { opt.costs.strict = true; continue; }
        if key == "--lint" { opt.lint = true; continue; }
        if key == "--qa" { opt.audit = true; continue; }
        if key == "--qa-all" { opt.qa_settings.include_large = true; qa_option = true; continue; }
        if key == "--qa-strict" { opt.strict = true; qa_option = true; continue; }
        if key == "--lights" { opt.pick_lights = true; continue; }
        if key == "--scout" { opt.scout = true; continue; }
        if key == "--draft" {
            if preview { fail("choose --draft or --preview"); }
            draft = true;
            if !size_chosen {
                let w, h = draft_size(r.width,r.height);
                r.width = w;
                r.height = h;
            }
            if !spp_chosen { r.spp = 1; }
            if !bounces_chosen { r.bounces = 1; }
            continue;
        }
        if key == "--preview" {
            if draft { fail("choose --draft or --preview"); }
            preview = true;
            r.balanced_preview = true;
            if !spp_chosen { r.spp = 4; }
            if !bounces_chosen { r.bounces = 5; }
            if !block_chosen { r.shade_block = 4; }
            if !strength_chosen { spec.grade.denoise = 0.95; }
            if !range_chosen { spec.grade.denoise_range = 0.65; }
            if !passes_chosen { spec.grade.denoise_passes = 4; }
            continue;
        }
        if key == "--filter-gloss" { r.filter_gloss = true; continue; }
        if key == "--exact" { r.interpolate = false; continue; }
        if key == "--quiet" { opt.quiet = true; continue; }
        if key == "--pipe" { opt.pipe = true; continue; }
        if key == "--resume" { opt.resuming = true; continue; }
        // The launcher needs the final transfer after every film override.
        if key == "--movie-info" { opt.pipe = true; movie_info = true; continue; }
        if key == "--progress" { opt.progress = true; continue; }
        if key == "--pick" && (i >= arguments.len || arguments[i].len == 0) { fail("--pick requires X,Y"); }
        if i >= arguments.len { fail("missing argument, see --help","missing_argument"); }
        let value = arguments[i];
        // Never mistake a trailing query for an output path. Literal
        // identifiers such as --clip-name may themselves begin with "--".
        if key != "--clip-name" && key != "--variant" && key != "--lod" && key != "--profile" &&
           (value == "-h" || (value.len >= 2 && value[..2] == "--")) {
            fail(str("missing argument for ",key),"missing_argument");
        }
        diagnostic::current.value = i;
        if value.len == 0 { fail("empty option value","empty_value"); }
        i += 1;
        if key == "--preview-link" {
            if opt.preview_link != gpu_preview::Link.Off { fail("use one GPU launcher"); }
            opt.preview_strict = value == "device-required" || value == "wgpu-required";
            if value == "device" || value == "device-required" { opt.preview_link = gpu_preview::Link.Device; }
            else if value == "wgpu" || value == "wgpu-required" { opt.preview_link = gpu_preview::Link.Wgpu; }
            else if value == "cpu" { opt.preview_link = gpu_preview::Link.CPU; }
            else { fail("use the goose-shot gpu launcher"); }
        }
        else if key == "--preview-id" { opt.preview_id = value; }
        else if key == "--still" { opt.still = value; }
        else if key == "--default-still" { opt.default_still = value; }
        else if key == "--crop" { opt.crop = crop_rect(value); }
        else if key == "--stills" { opt.directory = value; }
        else if key == "--atlas" {
            if opt.atlas.len > 0 { fail("choose one sprite atlas"); }
            opt.atlas = value;
            r.transparent = true;
        }
        else if key == "--columns" { opt.sheet.columns = integer(value,1,8192); sheet_option = true; }
        else if key == "--padding" { opt.sheet.padding = integer(value,0,8192); sheet_option = true; }
        else if key == "--extrude" { opt.sheet.extrude = integer(value,0,8192); sheet_option = true; }
        else if key == "--atlas-limit" { opt.sheet.limit = integer(value,1,8192); sheet_option = true; }
        else if key == "--pivot" {
            let at = position(value,',');
            if at < 1 || at+1 == value.len { fail("--pivot needs X,Y in source pixels"); }
            opt.sheet.pivot = float2 { decimal(value[..at],0,8192),decimal(value[at+1..],0,8192) };
            sheet_option = true;
        }
        else if key == "--asset-report" { opt.report = value; }
        else if key == "--budgets" { opt.costs.budgets = value; }
        else if key == "--profile" { opt.costs.profile = value; }
        else if key == "--lod" { opt.costs.level = value; lod_option = true; }
        else if key == "--export" || key == "--export-godot" || key == "--export-decals" {
            if opt.model.len > 0 { fail("choose one model export"); }
            opt.model = value;
            opt.godot_bundle = key == "--export-godot";
            opt.decal_bundle = key == "--export-decals";
            if opt.decal_bundle && (value.len <= 4 || value[value.len-4..] != ".glb") {
                fail("--export-decals requires FILE.glb");
            }
            if opt.godot_bundle && (value.len <= 4 || value[value.len-4..] != ".glb") {
                fail("--export-godot requires FILE.glb");
            }
        }
        else if key == "--animate-material" {
            if opt.factors.len == 64 { fail("choose at most 64 material tracks"); }
            let at = position(value,'.');
            if at < 1 { fail("expected --animate-material N.emission or N.base-color"); }
            let id = integer(value[..at],0,2147483647);
            let name = value[at+1..];
            let property = if name == "emission" { MaterialProperty.Emission }
                           else if name == "base-color" { MaterialProperty.BaseColor }
                           else { fail(str("unsupported material property ",value)); MaterialProperty.BaseColor };
            let target = MaterialTarget { id,property };
            for other in opt.factors {
                if other == target { fail(asset::factor_issue(target,"duplicate animation target")); }
            }
            opt.factors.push(target);
        }
        else if key == "--export-animation" {
            if opt.animation.len > 0 { fail("choose one animation file"); }
            opt.animation = value;
        }
        else if key == "--animation-substeps" {
            opt.animation_substeps = integer(value,1,64);
            animation_option = true;
        }
        else if key == "--reader-option" {
            if opt.custom.options.len == 16 { fail("too many reader options"); }
            opt.custom.options.push(value);
        }
        else if key == "--require-input" {
            if opt.custom.require.len == 16 { fail("too many required reader features"); }
            opt.custom.require.push(value);
        }
        else if key == "--export-vat" {
            if opt.vat_path.len > 0 { fail("choose one vertex animation file"); }
            opt.vat_path = value;
        }
        else if key == "--vat-instance" { opt.vat_instance = integer(value,0,2147483647); vat_option = true; }
        else if key == "--vat-limit" { opt.vat_limit = integer(value,1,16384); vat_option = true; }
        else if key == "--vat-substeps" { opt.vat_substeps = integer(value,1,64); vat_option = true; }
        else if key == "--vat-mib" { opt.vat_mib = integer(value,1,512); vat_option = true; }
        else if key == "--input" { opt.input = value; }
        else if key == "--variant" {
            if value.len == 0 || opt.variant.len > 0 { fail("choose one named material variant"); }
            opt.variant = value;
        }
        else if key == "--clip" || key == "--clip-name" {
            if opt.clip >= 0 { fail("choose one input clip"); }
            let _, numeric = parse_int(value);
            if key == "--clip" && numeric { opt.clip = integer(value,0,2147483647); }
            else { opt.clip = 0; opt.clip_name = value; }
        }
        else if key == "--map" {
            let at = position(value,'=');
            if at < 1 || at+1 == value.len { fail("expected --map INDEX=FILE"); }
            if opt.maps.len == 32 { fail("too many material overrides"); }
            let dot_at = position(value[..at],'.');
            var slot = MapSlot.Color;
            var channel = ScalarChannel.Red;
            var smooth = false;
            if dot_at >= 0 {
                let part = value[dot_at+1..at];
                if part == "normal" { slot = MapSlot.Normal; }
                else if part == "metallic-roughness" { slot = MapSlot.MetallicRoughness; }
                else if part == "roughness" || part == "smoothness" ||
                        (part.len == 11 && part[..10] == "roughness-") ||
                        (part.len == 12 && part[..11] == "smoothness-") {
                    slot = MapSlot.Roughness;
                    smooth = part[0] == 's';
                    if part.len > 10 {
                        let c = part[part.len-1];
                        if c == 'g' { channel = ScalarChannel.Green; }
                        else if c == 'b' { channel = ScalarChannel.Blue; }
                        else if c == 'a' { channel = ScalarChannel.Alpha; }
                        else if c != 'r' { fail("expected roughness channel r, g, b or a"); }
                    }
                }
                else if part == "emission" { slot = MapSlot.Emission; }
                else if part == "clearcoat" { slot = MapSlot.Clearcoat; }
                else if part == "coat-roughness" { slot = MapSlot.CoatRoughness; }
                else if part == "transmission" { slot = MapSlot.Transmission; }
                else if part == "occlusion" { slot = MapSlot.Occlusion; }
                else if part != "color" { fail("unknown material texture slot"); }
            }
            let end = if dot_at < 0 { at } else { dot_at };
            let material = integer(value[..end],0,2147483647);
            if slot == MapSlot.Roughness {
                for &prev in opt.maps {
                    if prev.material == material && prev.slot == slot { fail("choose one roughness input per material"); }
                }
            }
            opt.maps.push(MapOption { material,slot,value[at+1..],channel,smooth,i-1 });
        }
        else if key == "--environment" { opt.sky = value; }
        else if key == "--env-rotation" { opt.sky_rotation = decimal(value,-36000,36000)*0.017453293; }
        else if key == "--env-strength" { opt.sky_gain = decimal(value,0,1.0e8); }
        else if key == "--format" { opt.extension = value; format_chosen = true; }
        else if key == "--pass" { r.pass = parse_pass(value); single_pass = true; }
        else if key == "--layers" {
            if opt.layered { fail("choose one --layers list"); }
            opt.layers = parse_layers(value,opt.layers.pairs);
            opt.layered = true;
        }
        else if key == "--matte-pairs" { opt.layers.pairs = integer(value,1,8); pairs_chosen = true; }
        else if key == "--matte-solo" {
            if opt.matte_solo.len > 0 { fail("choose one --matte-solo subject"); }
            opt.matte_solo = value;
        }
        else if key == "--set" { override_param(spec, value); }
        else if key == "--size" {
            size_chosen = true;
            let w, h = pair(value,'x',1,32768,"invalid image size");
            r.width = w;
            r.height = h;
        } else if key == "--pick" {
            if opt.picked && opt.json_output { fail("choose one --pick X,Y for JSON output"); }
            let x, y = pick_pixel(value);
            opt.picked = true;
            opt.x = x;
            opt.y = y;
        } else if key == "--range" {
            let begin, end = pair(value,':',0,spec.frames-1,"invalid frame range");
            if selected { fail("use only one frame selection"); }
            opt.first = begin;
            opt.last = end;
            selected = true;
        } else if key == "--at" {
            if selected { fail("use only one frame selection"); }
            select_poses(opt, spec, value);
            selected = true;
        } else if key == "--curve" {
            if value == "aces" { spec.grade.curve = Curve.ACES; }
            else if value == "linear" { spec.grade.curve = Curve.Linear; }
            else if value == "srgb" { spec.grade.curve = Curve.SRGB; }
            else { fail("unknown display curve"); }
        }
        else if key == "--shade-block" {
            r.shade_block = integer(value,1,4);
            block_chosen = true;
            if r.shade_block == 3 { fail("--shade-block expects 1, 2 or 4"); }
        }
        else if key == "--spp" { r.spp = integer(value, 1, 65536); spp_chosen = true; }
        else if key == "--bounces" { r.bounces = integer(value, 1, 64); bounces_chosen = true; }
        else if key == "--jobs" { r.jobs = integer(value, 1, 64); }
        else if key == "--seed" { r.seed = integer(value, 0, 4294967295) as u32; }
        else if key == "--depth-range" { r.depth_range = decimal(value, 0.000001, 1.0e15); }
        else if key == "--input-camera" { opt.input_camera = integer(value,0,2147483647); }
        else if key == "--ortho" { opt.ortho_height = decimal(value,0.0,1.0e12); }
        else if key == "--aperture" { opt.aperture = decimal(value, 0.0, 100000.0); }
        else if key == "--exposure" { spec.grade.exposure = decimal(value, 0.0, 1.0e6); }
        else if key == "--denoise" { spec.grade.denoise = decimal(value, 0.0, 1.0); strength_chosen = true; }
        else if key == "--denoise-passes" { spec.grade.denoise_passes = integer(value, 1, 5); passes_chosen = true; }
        else if key == "--denoise-range" { spec.grade.denoise_range = decimal(value, 0.0, 1.0); range_chosen = true; }
        else if key == "--shutter" { opt.shutter = decimal(value, 0.0, 360.0); angle_chosen = true; }
        else if key == "--temporal" { opt.temporal = integer(value, 1, 256); temporal_chosen = true; }
        else if key == "--qa-object" {
            if opt.qa_settings.object >= 0 { fail("choose one --qa-object"); }
            opt.qa_settings.object = integer(value,0,2147483647);
            qa_option = true;
        }
        else if key == "--qa-name" {
            if opt.qa_name.len > 0 { fail("choose one --qa-name"); }
            opt.qa_name = value;
            qa_option = true;
        }
        else if key == "--qa-margin" { opt.qa_settings.margin_px = decimal(value,0.0,16384.0); qa_option = true; }
        else if key == "--qa-jump" { opt.qa_settings.jump_px = decimal(value,0.0,1.0e8); qa_option = true; }
        else if key == "--measure" { opt.trials = integer(value,1,1000); }
        else { fail("unknown option, see --help","unknown_option"); }
    }
    diagnostic::option(-1);
    if opt.query != FilmQuery.None && (opt.pipe || opt.input_deps ||
       opt.scout || opt.picked || opt.audit || opt.lint || opt.trials > 0) {
        fail("use a separate command for film settings and inspection or streaming");
    }
    if opt.preview_link != gpu_preview::Link.Off {
        // The persistent preview host owns stdin/stdout for the entire film.
        let legacy = opt.preview_id.len == 0;
        if (legacy && (opt.pipe || opt.atlas.len > 0 || opt.resuming)) || opt.layered || opt.scout || opt.picked ||
           opt.audit || opt.lint || opt.trials > 0 || opt.input_deps || opt.model.len > 0 ||
           opt.animation.len > 0 || opt.vat_path.len > 0 || opt.query != FilmQuery.None {
            fail("GPU rendering needs image output without exports, inspection or layers");
        }
        opt.quiet = true;
    }
    if opt.input_deps && (!opt.quiet || opt.pipe || opt.audit || opt.lint || opt.picked || opt.scout || opt.trials > 0) {
        fail("--input-deps needs a quiet file export");
    }
    if opt.report.len > 0 {
        if opt.godot_bundle || opt.decal_bundle || (opt.model.len == 0 && opt.animation.len == 0) || opt.lint || opt.picked || opt.scout ||
           opt.still.len > 0 || opt.directory.len > 0 || opt.pipe || opt.audit || opt.trials > 0 {
            fail("--asset-report requires an isolated GLB or glTF export");
        }
        check_output(opt,opt.report);
    } else if opt.costs.profile.len > 0 || opt.costs.budgets.len > 0 || opt.costs.strict || lod_option {
        fail("asset budget options require --asset-report FILE");
    }
    if animation_option && opt.animation.len == 0 { fail("--animation-substeps requires --export-animation FILE"); }
    if vat_option && opt.vat_path.len == 0 { fail("vertex animation controls require --export-vat FILE"); }
    if opt.pick_lights && !opt.picked { fail("--lights requires --pick X,Y"); }
    if opt.json_output {
        let inspect = opt.picked || opt.scout;
        if !inspect && !opt.lint && opt.query != FilmQuery.Params && opt.query != FilmQuery.Info {
            fail("--json requires --params, --lint, --info, --pick X,Y or --scout");
        }
        if opt.lint && inspect { fail("use --lint separately from --pick and --scout in JSON mode"); }
        if opt.query == FilmQuery.None && (opt.still.len > 0 || opt.directory.len > 0 ||
           opt.model.len > 0 || opt.pipe || opt.audit || opt.trials > 0) {
            fail("--json inspections cannot be combined with rendering, export, QA or timings");
        }
    }
    if sheet_option && opt.atlas.len == 0 { fail("sprite layout options require --atlas FILE"); }
    if opt.atlas.len > 0 {
        if opt.still.len > 0 || opt.directory.len > 0 || opt.resuming || opt.pipe || opt.lint ||
           opt.scout || opt.picked || opt.audit || opt.trials > 0 || opt.model.len > 0 || opt.animation.len > 0 {
            fail("--atlas is a separate image sequence output");
        }
        var sidecar: u8[>..] = [];
        let issue = sprite::check_paths(sidecar,opt.atlas);
        if issue.len != 0 { fail(issue); }
        check_output(opt,opt.atlas);
        check_output(opt,sidecar);
    }
    if !selected {
        opt.last = if opt.atlas.len > 0 || opt.directory.len > 0 || opt.lint || opt.pipe || opt.audit || opt.animation.len > 0 || opt.vat_path.len > 0 { spec.frames - 1 } else { opt.first };
    }
    if opt.first < 0 || opt.first > opt.last || opt.last >= spec.frames {
        fail("invalid frame range","invalid_range","--range",str(",\"min\":0,\"max\":",spec.frames-1));
    }
    if opt.atlas.len > 0 && (spec.fps > 2147483647 || opt.last > 2147483647) {
        fail("atlas frame numbers and rate must fit signed 32-bit integers");
    }
    if opt.last != opt.first && (opt.still.len > 0 || opt.model.len > 0) {
        fail("a still or model export requires one frame");
    }
    if opt.still.len > 0 && opt.directory.len > 0 { fail("choose --still or --stills"); }
    if opt.resuming && (opt.directory.len == 0 || opt.lint || opt.scout || opt.picked || opt.model.len > 0 ||
                        opt.audit || opt.trials > 0) {
        fail("--resume requires --stills DIR without inspection, timing or export options");
    }
    if opt.resuming && opt.pipe {
        if format_chosen && opt.extension != "ppm" { fail("streaming with --resume requires PPM"); }
        opt.extension = "ppm";
    }
    if opt.matte_paths && (!opt.layered || !opt.layers.object) { fail("--matte-paths needs object in --layers"); }
    if opt.matte_solo.len > 0 && (!opt.layered || !layers::single_matte(opt.layers)) {
        fail("--matte-solo needs --layers object or --layers material alone");
    }
    if pairs_chosen && (!opt.layered || (!opt.layers.object && !opt.layers.material)) {
        fail("--matte-pairs needs object or material in --layers");
    }
    if opt.layered {
        if (opt.still.len == 0 && opt.directory.len == 0) ||
           (opt.still.len > 0 && !file_format::has_suffix(opt.still,".exr")) ||
           (format_chosen && opt.extension != "exr") || opt.pipe || movie_info || opt.atlas.len > 0 {
            fail("--layers requires --still FILE.exr or --stills DIR in EXR format");
        }
        if single_pass || opt.resuming || opt.temporal > 1 || opt.shutter > 0 {
            fail("--layers uses one pose without --pass, --resume or shutter sampling");
        }
        opt.extension = "exr";
    }
    if !opt.layered && r.transparent && (opt.pipe || movie_info ||
       (opt.still.len > 0 && !file_format::has_suffix(opt.still,".png")) ||
       (opt.directory.len > 0 && opt.extension != "png")) {
        fail("--transparent requires PNG output");
    }
    if opt.factors.len > 0 && opt.animation.len == 0 { fail("--animate-material requires --export-animation"); }
    if (opt.input_lights || opt.input_camera >= 0) && opt.input.len == 0 {
        fail("--input-camera and --input-lights need --input FILE");
    }
    if opt.export_camera || opt.export_lights {
        if opt.animation.len == 0 && !file_format::has_suffix(opt.model,".glb") &&
           !file_format::has_suffix(opt.model,".gltf") {
            fail("--export-camera and --export-lights need a GLB or glTF export");
        }
        if (opt.input_camera >= 0 && opt.export_camera) || (opt.input_lights && opt.export_lights) {
            fail("input camera and light nodes are already preserved on glTF export");
        }
    }
    if opt.fit && opt.input.len == 0 { fail("--fit requires --input FILE"); }
    if opt.clip >= 0 && opt.input.len == 0 { fail("--clip requires --input FILE"); }
    if opt.progress && !opt.pipe { fail("--progress requires --pipe"); }
    if opt.pipe && (opt.still.len > 0 || opt.model.len > 0 || opt.scout || opt.picked || opt.lint ||
                    (!opt.resuming && (opt.directory.len > 0 || format_chosen))) {
        fail("--pipe writes only PPM frames. Use --stills DIR with --resume to keep them");
    }
    if opt.extension != "png" && opt.extension != "ppm" && opt.extension != "pfm" && opt.extension != "exr" {
        fail("unknown sequence format");
    }
    if format_chosen && opt.directory.len == 0 { fail("--format requires --stills DIR. For a still, use the file extension"); }
    if r.width <= 0 || r.height <= 0 || r.width > 32768 || r.height > 32768 || r.width*r.height > 33554432 {
        fail("invalid size, maximum 33554432 pixels","invalid_size","--size",",\"min\":1,\"max\":32768,\"max_pixels\":33554432");
    }
    check_crop(opt.crop,r.width,r.height);
    if opt.crop.width > 0 && opt.still.len == 0 && opt.directory.len == 0 && !opt.pipe &&
       (opt.audit || opt.picked || opt.scout || opt.model.len > 0 || opt.lint) {
        fail("--crop needs image output or --measure");
    }
    if r.spp < 1 || r.spp > 65536 || r.bounces < 1 || r.bounces > 64 || r.jobs < 1 || r.jobs > 64 {
        fail("invalid film defaults for samples, bounces or workers");
    }
    if r.shade_block != 1 && r.shade_block != 2 && r.shade_block != 4 {
        fail("shade_block must be 1, 2 or 4");
    }
    if spec.grade.denoise_passes < 1 || spec.grade.denoise_passes > 5 {
        fail("denoise passes must be between 1 and 5");
    }
    if !is_finite(r.depth_range) || r.depth_range <= 0.0 {
        fail("depth range must be finite and positive");
    }
    if opt.x >= r.width || opt.y >= r.height {
        fail(str("--pick ",opt.x,",",opt.y," lies outside the ",r.width,"x",r.height," image"),"invalid_pick","--pick");
    }
    if opt.shutter > 0.0 && !temporal_chosen { opt.temporal = 4; }
    if opt.temporal > 1 && !angle_chosen { opt.shutter = 180.0; }
    if opt.shutter == 0.0 { opt.temporal = 1; }
    if opt.vat_path.len > 0 {
        if opt.model.len > 0 || opt.animation.len > 0 || opt.report.len > 0 || opt.atlas.len > 0 ||
           opt.still.len > 0 || opt.directory.len > 0 || opt.pipe || opt.crop.width > 0 ||
           opt.scout || opt.picked || opt.audit || qa_option || opt.lint || opt.trials > 0 || opt.shutter > 0.0 {
            fail("--export-vat uses the frame time without shutter, inspection or other output options");
        }
        if opt.first == opt.last { fail("--export-vat requires at least two frames"); }
        if !file_format::has_suffix(opt.vat_path,".gsvat") { fail("--export-vat expects a .gsvat file"); }
        check_output(opt,opt.vat_path);
        return;
    }
    if opt.animation.len > 0 {
        if opt.model.len > 0 || opt.still.len > 0 || opt.directory.len > 0 || opt.pipe || opt.crop.width > 0 ||
           opt.scout || opt.picked || opt.audit || qa_option || opt.lint || opt.trials > 0 || opt.shutter > 0.0 {
            fail("--export-animation uses the frame time without shutter, inspection or other output options");
        }
        if opt.first == opt.last { fail("--export-animation requires at least two frames"); }
        if !file_format::has_suffix(opt.animation,".glb") && !file_format::has_suffix(opt.animation,".gltf") {
            fail("--export-animation expects a .glb or .gltf file");
        }
        check_output(opt,opt.animation);
        return;
    }
    if opt.json_output && (opt.picked || opt.scout) && opt.shutter > 0.0 {
        fail("--json inspections use the frame time without shutter sampling");
    }
    if qa_option && !opt.audit { fail("inspection settings require --qa"); }
    if opt.audit {
        if opt.still.len > 0 || opt.directory.len > 0 || opt.model.len > 0 || opt.pipe ||
           opt.scout || opt.picked || opt.lint || opt.shutter > 0.0 || opt.trials > 0 {
            fail("--qa checks poses without shutter or other output options");
        }
        if opt.qa_settings.margin_px * 2.0 >= min(r.width,r.height) { fail("empty frame inside QA margin"); }
        if opt.qa_name.len > 0 && (opt.qa_settings.object >= 0 || opt.qa_settings.include_large) {
            fail("choose just one of --qa-name, --qa-all or --qa-object");
        }
        if opt.qa_settings.object >= 0 && opt.qa_settings.include_large { fail("choose --qa-all or --qa-object"); }
        return;
    }
    if opt.trials > 0 {
        if opt.still.len > 0 || opt.directory.len > 0 || opt.model.len > 0 || opt.pipe ||
           opt.scout || opt.picked || opt.lint || opt.shutter > 0.0 {
            fail("--measure needs a fixed pose without shutter or other output options");
        }
        return;
    }
    if opt.query == FilmQuery.None && opt.atlas.len == 0 && !opt.pipe && opt.still.len == 0 &&
       opt.directory.len == 0 && opt.model.len == 0 && !opt.scout && !opt.picked && !opt.lint {
        if opt.first != opt.last { fail("a range of images requires --stills DIR or --pipe"); }
        opt.still = opt.default_still;
    }
    check_output(opt,opt.model);
    check_output(opt,opt.still);
    if movie_info {
        let display = display_grade(r.pass,spec.grade);
        print(spec.fps," ",if display.curve == Curve.Linear { "linear" } else { "iec61966-2-1" });
        exit(0);
    }
}
