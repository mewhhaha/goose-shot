// Public entry point. A film is a Goose function of time and parameters.
import .mesh;
import .sdf;
import .sim;
import .events;
import .body_binding;
import .rig;
import .arm;
import .rig_export;
import .character;
import .retarget;
import .ik;
import .action;
import .bvh;
import .weights;
import .viseme;
import .groom;
import .scatter;
import .ecology;
import .chunks;
import .water;
import .corridor;
import .biome;
import .terrain;
import .erosion;
import .soft;
import .solid;
import .fracture;
import .rock;
import .species;
import .foliage;
import .grass;
import .wind;
import .options;
import .inspect;
import .fit;
import .qa;
import .measure;
import .daylight;
import .image;
import .resume;
import .frame_cache;
import .coverage;
import .texture_io;
import .bake_texture;

fn linear_plate(path: const u8[:]) -> bool {
    file_format::has_suffix(path, ".pfm") || file_format::has_suffix(path, ".exr")
}

fn save_frame(path: const u8[:], cfg: Render, grade: Grade, pixels: float3[:], pipe: bool = false,
              alpha: const f32[:] = []) -> const u8[:] {
    if !image::dimensions(cfg.width,cfg.height,pixels.len) { return "frame dimensions do not match pixel count"; }
    // Validate author-supplied coverage before grading or converting it to
    // bytes. Film renders send their already resolved values to save_window.
    for a in alpha {
        if !(a >= 0.0 && a <= 1.0) { return "coverage must be finite and between zero and one"; }
    }
    let frame = Window { 0,0,cfg.width,cfg.height };
    save_window(path,cfg,grade,pixels,pipe,frame,frame,"",0,alpha)
}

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

// Develop the filter margin with the image, then emit only the request.
fn save_window(path: const u8[:], cfg: Render, grade: Grade, pixels: float3[:], pipe: bool,
               area: Window, target: Window, stamp: const u8[:] = "", signature: u64 = 0,
               alpha: const f32[:] = []) -> const u8[:] {
    if cfg.transparent || alpha.len != 0 {
        if pipe || !file_format::has_suffix(path,".png") { return "transparent output requires a PNG file"; }
        if alpha.len != pixels.len { return "expected one coverage value per pixel"; }
    }
    var encoded: u8[>..] = [];
    if linear_plate(path) {
        assert(area == target);
        let err = image::encode_linear(encoded,path,target.width,target.height,pixels);
        if err.len > 0 { return err; }
        return resume::publish(path,encoded,stamp,signature);
    }
    var bytes: u8[>..] = [];
    let srgb = frame_bytes(bytes,cfg,grade,pixels,area,target,alpha);
    if alpha.len > 0 {
        png::encode(encoded,target.width,target.height,bytes,srgb,true);
        return resume::publish(path,encoded,stamp,signature);
    }
    if pipe && stamp.len == 0 {
        var header: u8[>..] = [];
        format(header, "P6\n", target.width, " ", target.height, "\n255\n");
        write_stdout(header);
        write_stdout(bytes);
        flush_stdout();
        return "";
    }
    let err = image::encode_rgb(encoded,path,target.width,target.height,bytes,srgb);
    if err.len > 0 { return err; }
    let problem = resume::publish(path,encoded,stamp,signature);
    if problem.len == 0 && pipe {
        write_stdout(encoded);
        flush_stdout();
    }
    problem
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
    change
}

fn film<Draw>(var spec: Film) {
    if spec.frames < 1 || spec.fps < 1 { fail("film length and frame rate must be positive"); }
    var opt = Options {};
    var arguments = args();
    parse_options(spec, opt, arguments);
    if opt.directory.len > 0 && !make_dir(opt.directory) { fail("unable to create frame directory"); }
    let start = clock_ns();
    var model = Scene {};
    let issue = with_input(model,opt.input,opt.clip) { input =>
        if opt.clip_name.len > 0 {
            var choices: u8[>..] = [];
            let id = action_index(input,opt.clip_name,choices);
            if id < 0 {
                let reason = if id == -2 { "ambiguous" } else { "missing" };
                fail(str(reason," animation '",opt.clip_name,"'. Available clips ",choices[..]));
            }
            opt.clip = id;
        }
        shoot(spec,opt,model,input,start,Draw);
    };
    if issue.len > 0 { fail(issue); }
}

// These paths are constant throughout a film invocation. Decode the
// images once and bind their material slots after each call to draw.
fn read_overrides(images: Scene&, opt: const Options&) {
    for map,i in opt.maps {
        let srgb = map.slot == MapSlot.Color || map.slot == MapSlot.Emission;
        let index, issue = load_texture(images,map.path,srgb);
        if issue.len > 0 { fail(issue); }
        assert(index == i);
    }
    if opt.sky.len > 0 {
        let issue = load_environment(images, opt.sky, opt.sky_rotation, opt.sky_gain);
        if issue.len > 0 { fail(issue); }
    }
}

fn apply_overrides(s: Scene&, images: const Scene&, opt: const Options&) {
    let base = asset::append_images(s,images,true);
    for map,i in opt.maps {
        if map.material >= s.materials.len { fail("unknown material index for --map"); }
        let index = base + (i as i32);
        let m .= s.materials[map.material];
        match map.slot {
            Color => { m.texture = index; },
            Normal => { m.normal_texture = index; },
            MetallicRoughness => { m.metallic_roughness_texture = index; },
            Emission => { m.emission_texture = index; },
            Clearcoat => { m.clearcoat_texture = index; },
            CoatRoughness => { m.coat_roughness_texture = index; },
            Transmission => { m.transmission_texture = index; },
            Occlusion => { m.occlusion_texture = index; },
        }
    }
    if images.environment_texture >= 0 {
        s.environment_texture = base + images.environment_texture;
        s.environment_rotation = images.environment_rotation;
        s.environment_strength = images.environment_strength;
    } else {
        s.environment_rotation += opt.sky_rotation;
        if s.environment_texture >= 0 { s.environment_strength *= opt.sky_gain; }
        else { s.environment *= opt.sky_gain; }
    }
}

fn fail_pose(issue: const u8[:], number: i64, step: i64, temporal: i64) {
    if temporal > 1 { fail(str("f",number," shutter sample ",step+1,"/",temporal," - ",issue)); }
    fail(str("f",number," - ",issue));
}

// Image output, inspection and model exports all use the same pose,
// decoded input data and per-frame material overrides. Pass the document
// descriptor by value so Draw may reset its own persistent buffers. The
// slices still refer to the same decoded arrays.
fn draw_pose<Draw>(s: Scene&, spec: const Film&, opt: const Options&, model: const Scene&,
                   input: asset::Document, overrides: const Scene&, number: i64, step: i64) {
    let offset: f32 = (step+0.5)*opt.shutter/(360.0*opt.temporal);
    let seconds = (number + offset) / spec.fps;
    Draw(s, Frame { number, seconds, spec.fps, spec.frames, spec.params,
                    spec.render.width, spec.render.height });
    if opt.input.len > 0 {
        let err = asset::stage_model(s,model,true);
        if err.len > 0 { fail_pose(err,number,step,opt.temporal); }
        if opt.clip >= 0 {
            let sample = asset::AnimationSample { opt.clip,seconds };
            let problem = asset::pose_model(s,input,sample);
            if problem.len > 0 { fail_pose(problem,number,step,opt.temporal); }
        }
    }
    if opt.input.len == 0 && s.nodes.len > 0 {
        let issue = evaluate_nodes(s);
        if issue.len != 0 { fail_pose(issue,number,step,opt.temporal); }
    }
    // Descriptors are ordered by source. An authored sky, when
    // present, precedes the model. File overrides come last.
    let split = s.textures.len;
    apply_overrides(s,overrides,opt);
    let shared = model.textures.len > 0 || overrides.textures.len > 0;
    if shared {
        s.file_images = FileImages.Shared {
            split-model.textures.len, split, s.textures.len, model.texels, overrides.texels
        };
    }
    if opt.ortho_height >= 0.0 { s.camera.ortho_height = opt.ortho_height; }
    if opt.aperture >= 0.0 { s.camera.aperture = opt.aperture; }
    let err = if shared { validate_pose(s) } else { validate(s) };
    if err.len > 0 { fail_pose(err,number,step,opt.temporal); }
    if opt.fit {
        let problem = fit_validated(s,spec.render.width,spec.render.height);
        if problem.len > 0 { fail_pose(problem,number,step,opt.temporal); }
    }
}

// glTF channels target node indices. A draw function must keep the same
// instances, meshes and material data in the same order between samples.
// The model and override image arrays are immutable throughout the clip.
fn check_animation_pose(base: const Scene&, s: const Scene&) -> const u8[:] {
    if s.instances.len != base.instances.len { return "animation changed the instance count"; }
    if s.nodes.len != base.nodes.len || s.node_text != base.node_text {
        return "animation changed the scene hierarchy";
    }
    for &node,i in s.nodes {
        var before = base.nodes[i];
        before.local = node.local;
        if before != node { return "animation changed a node binding"; }
    }
    for &item,i in s.instances {
        if item.mesh != base.instances[i].mesh || item.material != base.instances[i].material {
            return "animation changed an instance's mesh or material binding";
        }
    }
    if s.meshes != base.meshes || s.positions != base.positions || s.normals != base.normals ||
       s.uvs1 != base.uvs1 || s.uvs != base.uvs || s.faces != base.faces {
        return "animation changed mesh data. Use --export for a single deformed pose";
    }
    if s.materials != base.materials || s.textures != base.textures || s.texels != base.texels {
        return "animation changed material or texture data";
    }
    return "";
}

fn append_pose(poses: Transform[>..]&, scene: const Scene&) {
    if scene.nodes.len == 0 {
        for &item in scene.instances { poses.push(item.transform); }
        return;
    }
    var nodes: SceneNode[>..] = [];
    let err = asset::node_table(scene,nodes);
    if err.len > 0 { fail(err); }
    for &node in nodes { poses.push(node.local); }
}

fn export_animation<Draw>(spec: const Film&, opt: const Options&, model: const Scene&,
                          input: asset::Document, overrides: const Scene&, frames: i64) {
    var base = Scene {};
    draw_pose(base,spec,opt,model,input,overrides,opt.first,0,Draw);
    // Keep two scenes and a dense array of transforms. Bound the latter
    // before looping over a potentially long user-supplied frame range.

    var times: f32[>..] = [0];
    var poses: Transform[>..] = [];
    append_pose(poses,base);
    if frames > (512*1024*1024)/(40*poses.len+4) { fail("animation samples exceed 512 MiB"); }
    for index in 1..frames {
        let number = if opt.selection.len > 0 { opt.selection[index] } else { opt.first+index };
        var s = Scene {};
        draw_pose(s,spec,opt,model,input,overrides,number,0,Draw);
        let err = check_animation_pose(base,s);
        if err.len > 0 { fail_pose(err,number,0,1); }
        times.push(((number-opt.first) as f32)/spec.fps);
        append_pose(poses,s);
    }
    let problem = save_animation(base,opt.animation,times,poses);
    if problem.len > 0 { fail(problem); }
    if !opt.quiet { print(spec.title,"  ",frames," keys  ",opt.animation); }
}

fn shoot<Draw>(spec: const Film&, opt: const Options&, model: const Scene&,
               input: const asset::Document&, start: i64) {
    let write = opt.atlas.len > 0 || opt.still.len > 0 || opt.directory.len > 0 || opt.pipe;
    var overrides = Scene {};
    read_overrides(overrides,opt);
    // These arrays remain immutable for the entire frame sequence.
    let model_error = texture::check_pixels(model.texels);
    if model_error.len > 0 { fail(model_error); }
    let map_error = texture::check_pixels(overrides.texels);
    if map_error.len > 0 { fail(map_error); }
    let base = if opt.resuming { resume::sequence(spec,opt,model,overrides) } else { 0 as u64 };
    var audit = qa::State {};
    let frames = if opt.selection.len > 0 { opt.selection.len } else { opt.last-opt.first+1 };
    if opt.animation.len > 0 {
        export_animation(spec,opt,model,input,overrides,frames,Draw);
        return;
    }
    var sheet = sprite::Sheet {};
    if opt.atlas.len > 0 {
        let area = frame_window(opt.crop,spec.render.width,spec.render.height);
        let problem = sprite::begin(sheet,area.width,area.height,frames,opt.sheet);
        if problem.len > 0 { fail(problem); }
    }
    var world = World {};
    var tree = Tree {};
    var grid = ShadowGrid {};
    var shaders = Shading {};
    var cache = frame_cache::State { world,tree,grid,shaders };
    let fixed_input = opt.input.len > 0 && opt.clip < 0;
    for index in frames {
        let number = if opt.selection.len > 0 { opt.selection[index] } else { opt.first+index };
        var path: u8[>..] = [];
        if opt.directory.len > 0 {
            format(path, opt.directory, "/f");
            format_int(path, number, 10, 6, '0');
            format(path, ".", opt.extension);
            check_output(opt,path);
        } else if opt.atlas.len > 0 { path.append(opt.atlas); }
        else { path.append(opt.still); }
        let tick = clock_ns();
        var receipt = resume::Receipt {};
        var stamp: u8[>..] = [];
        var signature: u64 = 0;
        if opt.resuming {
            format(stamp,opt.directory,"/.",path[opt.directory.len+1..],".shot");
            check_output(opt,stamp);
            receipt = resume::lookup(path,stamp);
            signature = hash_combine(base,hash(number));
        }
        // A pose query or export uses the first sample, even without
        // image output. Lint visits every pose a render would use.
        let passes = if write || opt.lint { opt.temporal } else { 1 };
        let display = spec.render.pass == Pass.Beauty && !linear_plate(path);
        let target = frame_window(opt.crop,spec.render.width,spec.render.height);
        var area = target;
        if display && opt.crop.width > 0 {
            let margin = grade_margin(spec.grade,shading_rate(spec.render),spec.render.width,spec.render.height);
            area = expand_window(target,spec.render.width,spec.render.height,margin);
        }
        var pixels: float3[>..] = [];
        var sum: float3[>..] = [];
        var alpha: f32[>..] = [];
        var first_exposure: f32 = 1.0;
        var varying = false;
        for step in passes {
            var s = Scene {};
            draw_pose(s,spec,opt,model,input,overrides,number,step,Draw);
            if opt.resuming {
                signature = resume::pose(signature,s);
                if receipt.present { continue; }
            }
            var cfg = spec.render;
            cfg.seed += step as u32;
            if step == 0 {
                if display { first_exposure = s.exposure; }
                if opt.trials > 0 {
                    var timings = Timings {};
                    measure(s,cfg,opt.trials,timings,opt.crop);
                    print_timings(timings,cfg,number,pass_name(cfg.pass),opt.crop);
                    continue;
                }
                let cam = view(s.camera, cfg.width, cfg.height);
                if opt.audit {
                    qa::check(audit, s, cam, number, opt.qa_settings);
                    qa::print_frame(audit);
                    continue;
                }
                if opt.scout {
                    let problem = inspect::report_scout(s,cam,number,opt.json_output);
                    if problem.len > 0 { fail(problem); }
                }
                if opt.picked {
                    let problem = inspect::report_pick(s,cam,opt.x,opt.y,number,opt.json_output,
                                                       opt.pick_lights,cfg.seed);
                    if problem.len > 0 { fail(problem); }
                }
                if opt.model.len > 0 {
                    let failure = save_scene(s, opt.model);
                    if failure.len > 0 { fail(failure); }
                }
            }
            if write {
                render_sample(cache,s,cfg,pixels,area,frames > 1 || passes > 1,fixed_input);
                if cfg.transparent { coverage::accumulate(alpha,cfg,area,pixels); }
                if passes > 1 {
                    if step == 0 { sum.resize(pixels.len, float3_0); }
                    // Keep a constant exposure in the grade, preserving
                    // its rounding and denoise order. On the first change,
                    // expose the accumulated samples once and continue
                    // weighting each new sample by its own scene gain.
                    if display && !varying && s.exposure != first_exposure {
                        for &p in sum { p *= first_exposure; }
                        varying = true;
                    }
                    if varying {
                        for p,i in pixels { sum[i] += p * s.exposure; }
                    } else {
                        for p,i in pixels { sum[i] += p; }
                    }
                }
            }
        }
        if receipt.present {
            resume::verify(path,receipt,signature,target,opt.pipe);
            if !opt.quiet {
                if opt.pipe && opt.progress { write_stderr(str(index+1,"/",frames,"  f",number,"  reused\n")); }
                if !opt.pipe { print("f",number,"  ",path,"  reused"); }
            }
            continue;
        }
        if write {
            if passes > 1 {
                for p,i in sum { pixels[i] = p / passes; }
            }
            var grade = spec.grade;
            if !varying { grade.exposure *= first_exposure; }
            if spec.render.transparent { coverage::resolve(alpha,spec.render,passes); }
            if opt.atlas.len > 0 {
                var cell: u8[>..] = [];
                frame_bytes(cell,spec.render,grade,pixels,area,target,alpha);
                let error = sprite::push(sheet,number,cell);
                if error.len != 0 { fail(error); }
            } else {
                let err = save_window(path,spec.render,grade,pixels,opt.pipe,area,target,stamp,signature,alpha);
                if err.len > 0 { fail(err); }
            }
            if opt.pipe && opt.progress && !opt.quiet {
                var line: u8[>..] = [];
                format(line, index+1,"/",frames,"  f",number,
                       "  ",(clock_ns()-tick)/1000000.0," ms\n");
                write_stderr(line);
            } else if !opt.pipe && !opt.quiet {
                print("f",number, "  ",path,"  ", (clock_ns()-tick)/1000000.0," ms");
            }
        }
    }
    if opt.atlas.len > 0 {
        let display = display_grade(spec.render.pass,spec.grade);
        let problem = sprite::save(sheet,opt.atlas,spec.fps,display.curve != Curve.Linear);
        if problem.len > 0 { fail(problem); }
    }
    if opt.audit {
        qa::print_summary(audit);
        if opt.strict && audit.total.issues > 0 { flush_stdout(); exit(3); }
    }
    if opt.lint && !opt.quiet {
        print(spec.title, "  checked ", frames, " frames in ", (clock_ns()-start)/1000000.0, " ms");
    }
}
