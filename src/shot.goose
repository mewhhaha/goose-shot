// Public entry point. A film is a Goose function of time and parameters.
import .mesh;
import .trace;
import .carve_paint;
import .stance;
import .stance_bind;
import .stance_skin;
import .cutscene;
import .layers;
import .layers_exr;
import .bevel;
import .lod_export;
import .cage_loops;
import .retopo;
import .subdivision;
import .multires_io;
import .mesh_convert;
import .sdf;
import .clay_mesh;
import .cage_shape;
import .sim;
import .garment_sleeve;
import .garment_layers;
import .garment_detail;
import .garment_motion;
import .events;
import .marks;
import .body_binding;
import .joint_export;
import .rig;
import .arm;
import .muscle;
import .fat;
import .arm_envelope;
import .rig_export;
import .scene_skin;
import .character;
import .retarget;
import .ik;
import .body;
import .body_walk;
import .body_cone;
import .quad;
import .action;
import .poses;
import .bvh;
import .weights;
import .body_weights;
import .quad_weights;
import .normal_bake;
import .skin;
import .gait;
import .gait_run;
import .gait_impact;
import .feline;
import .feline_flesh;
import .feline_moves;
import .feline_leap;
import .feline_track;
import .feline_run;
import .feline_film;
import .canine;
import .equine;
import .arm_limb;
import .viseme;
import .groom;
import .groom_fibres;
import .scatter;
import .ecology;
import .chunks;
import .water;
import .water_foam;
import .liquid_surface;
import .corridor;
import .biome;
import .terrain;
import .erosion;
import .granular;
import .soft;
import .solid;
import .fracture;
import .fracture_bonds;
import .rock;
import .species;
import .foliage;
import .grass;
import .wind;
import .options;
import .gpu_wgpu;
import .inspect;
import .fit;
import .qa;
import .measure;
import .daylight;
import .image;
import .resume;
import .frame_render;
import .screen;
import .volume_export;
import .impostor;
import .octahedral;
import .texture_io;
import .bake_texture;
import .baker;
import .decal_bake;
import .decal_export;
import .triplanar;
import .unwrap;
import .wear;
import .shader_bake;
import .shader_vertex;
import .shader_godot;
import .vat;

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

// Develop the filter margin with the image, then emit only the request.
fn save_window(path: const u8[:], cfg: Render, grade: Grade, pixels: float3[:], pipe: bool,
               area: Window, target: Window, stamp: const u8[:] = "", signature: u64 = 0,
               alpha: const f32[:] = [], linked: bool = false) -> const u8[:] {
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
        if linked { gpu_preview::message(5,0,header.len+bytes.len); }
        write_stdout(header);
        write_stdout(bytes);
        flush_stdout();
        return "";
    }
    let err = image::encode_rgb(encoded,path,target.width,target.height,bytes,srgb);
    if err.len > 0 { return err; }
    let problem = resume::publish(path,encoded,stamp,signature);
    if problem.len == 0 && pipe {
        if linked { gpu_preview::message(5,0,encoded.len); }
        write_stdout(encoded);
        flush_stdout();
    }
    problem
}

fn film<Draw>(spec: Film) {
    var readers: importer::Reader[0] = [];
    film(spec,readers,Draw,importer::unavailable);
}

fn film<Draw,Read>(spec: Film, readers: const importer::Reader[:]) {
    var effects: screen::Effect[0] = [];
    film(spec,readers,effects,Draw,Read,screen::unavailable);
}

fn film_with_passes<Draw,Shade>(spec: Film, effects: const screen::Effect[:]) {
    var readers: importer::Reader[0] = [];
    film(spec,readers,effects,Draw,importer::unavailable,Shade);
}

fn film<Draw,Read,Shade>(var spec: Film, readers: const importer::Reader[:], effects: const screen::Effect[:]) {
    var opt = Options {};
    var arguments = args();
    opt.json_output = diagnostic::begin(arguments);
    let registry_error = screen::check(effects);
    if registry_error.len > 0 { fail(registry_error); }
    if spec.frames < 1 || spec.fps < 1 { fail("film length and frame rate must be positive"); }
    parse_options(spec, opt, arguments);
    let bad = importer::check(readers);
    if bad.len > 0 { fail(bad); }
    let project = opt.input.len != 0 && !importer::native(opt.input);
    if !project && opt.custom.options.len+opt.custom.require.len > 0 { fail("reader options need a custom input"); }
    if opt.input_deps && !project { fail("--input-deps needs a custom input"); }
    if project && readers.len > 0 && opt.clip >= 0 { fail(str(opt.input," custom readers provide static models only")); }
    if opt.query != FilmQuery.None { print_query(spec,opt,readers); return; }
    if opt.directory.len > 0 && !make_dir(opt.directory) { fail("unable to create frame directory"); }
    let start = clock_ns();
    var model = Scene {};
    let builtin_input = if project && readers.len > 0 {
        var result = importer::Result {};
        if !importer::decode(model,opt.input,readers,result,opt.custom,false,Read) {
            fail(result.error,"input_error","--input");
        }
        if opt.input_deps {
            print("{\"version\":1,\"files\":[",result.related,"],\"observed\":[",result.observed,"]}");
        }
        ""
    } else { opt.input };
    let issue = with_input(model,builtin_input,opt.clip) { input =>
        if opt.clip_name.len > 0 {
            var choices: u8[>..] = [];
            let id = action_index(input,opt.clip_name,choices);
            if id < 0 {
                let reason = if id == -2 { "ambiguous" } else { "missing" };
                fail(str(reason," animation '",opt.clip_name,"'. Available clips ",choices[..]));
            }
            opt.clip = id;
        }
        shoot(spec,opt,model,input,start,effects,Draw,Shade);
    };
    if issue.len > 0 { fail(issue,"input_error","--input"); }
}

// These paths are constant throughout a film invocation. Decode the
// images once and bind their material slots after each call to draw.
fn packed_override(opt: const Options&, material: i64) -> i32 {
    var id: i32 = -1;
    for &map,i in opt.maps {
        if map.slot == MapSlot.MetallicRoughness && map.material == material { id = i as i32; }
    }
    id
}

fn fail_map(map: MapOption, message: const u8[:]) {
    diagnostic::option(map.argument-1);
    diagnostic::current.value = map.argument;
    fail(message,"input_error");
}

fn read_overrides(images: Scene&, opt: const Options&, model: const Scene&) {
    for map,i in opt.maps {
        let srgb = map.slot == MapSlot.Color || map.slot == MapSlot.Emission;
        let index, issue = load_texture(images,map.path,srgb);
        if issue.len > 0 { fail_map(map,issue); }
        assert(index == i);
    }
    // A file-backed ORM is immutable across frames. Pack it once, after
    // all maps are decoded, regardless of command-line order.
    var packed: float3[>..] = [];
    for &map,i in opt.maps {
        if map.slot != MapSlot.Roughness { continue; }
        let source = finish::source(images,i as i32);
        let id = packed_override(opt,map.material);
        let base = if id < 0 && map.material < model.materials.len {
            model.materials[map.material].metallic_roughness_texture
        } else { -1 };
        let old = if id < 0 { finish::source(model,base) } else { finish::source(images,id) };
        let err = finish::pack(packed,source,old,base != -1 || id >= 0,map.channel,map.smoothness);
        if err.len > 0 { fail_map(map,str(map.path," - ",err)); }
        let w = max(source.width,old.width);
        let h = max(source.height,old.height);
        match images.textures[i] {
            Image img => {
                let first = if packed.len == source.pixels.len { img.first } else { images.texels.len };
                if first == images.texels.len { images.texels.append(packed); }
                else { for c,j in packed { images.texels[first+j] = c; } }
                let mode = if old.width > 0 { old.sampler } else { source.sampler };
                images.textures[i] = Texture.Image { first,w,h,false,mode };
            },
            Procedural _ => { fail("expected a roughness image"); },
        }
    }
    if opt.sky.len > 0 {
        let issue = load_environment(images, opt.sky, opt.sky_rotation, opt.sky_gain);
        if issue.len > 0 { fail(issue,"input_error","--environment"); }
    }
}

fn apply_overrides(s: Scene&, images: const Scene&, opt: const Options&) {
    let base = asset::append_images(s,images,true);
    for map,i in opt.maps {
        if map.material >= s.materials.len { fail_map(map,"unknown material index for --map"); }
        let index = base + (i as i32);
        let m .= s.materials[map.material];
        match map.slot {
            Color => { m.texture = index; },
            Normal => { m.normal_texture = index; },
            MetallicRoughness => { m.metallic_roughness_texture = index; },
            Roughness => {},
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

fn fail_pose(issue: const u8[:], number: i64, step: i64, temporal: i64, key: const u8[:] = "") {
    if diagnostic::current.enabled {
        diagnostic::exposure(number,step,temporal);
        diagnostic::error(issue,"invalid_pose",key);
    }
    if temporal > 1 { fail(str("f",number," shutter sample ",step+1,"/",temporal," - ",issue)); }
    fail(str("f",number," - ",issue));
}

// Image output, inspection and model exports all use the same pose,
// decoded input data and per-frame material overrides. Pass the document
// descriptor by value so Draw may reset its own persistent buffers. The
// slices still refer to the same decoded arrays.
fn draw_pose<Draw>(s: Scene&, spec: const Film&, opt: const Options&, model: const Scene&,
                   input: asset::Document, overrides: const Scene&, number: i64, step: i64) -> f32 {
    let offset: f32 = (step+0.5)*opt.shutter/(360.0*opt.temporal);
    let seconds = (number + offset) / spec.fps;
    draw_at(s,spec,opt,model,input,overrides,number,step,seconds,Draw);
    seconds
}

fn draw_at<Draw>(s: Scene&, spec: const Film&, opt: const Options&, model: const Scene&,
                 input: asset::Document, overrides: const Scene&, number: i64, step: i64, seconds: f32) {
    diagnostic::exposure(number,step,opt.temporal);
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
    if opt.input_camera >= 0 || opt.input_lights {
        let id = cutscene::camera_node(s,opt.input_camera);
        if opt.input_camera >= 0 && id < 0 {
            fail_pose("missing input camera node",number,step,opt.temporal,"--input-camera");
        }
        let err = cutscene::activate(s,id,opt.input_lights);
        if err != "" { fail_pose(err,number,step,opt.temporal); }
    }
    if opt.input.len == 0 && s.nodes.len > 0 {
        let issue = evaluate_nodes(s);
        if issue.len != 0 { fail_pose(issue,number,step,opt.temporal); }
    }
    // Descriptors are ordered by source. An authored sky, when
    // present, precedes the model. File overrides come last.
    let split = s.textures.len;
    apply_overrides(s,overrides,opt);
    if opt.variant.len > 0 {
        let problem = select_variant(s,opt.variant);
        if problem.len > 0 { fail_pose(str(problem," ",opt.variant),number,step,opt.temporal,"--variant"); }
    }
    let shared = model.textures.len > 0 || overrides.textures.len > 0;
    if shared {
        s.file_images = FileImages.Shared {
            split-model.textures.len, split, s.textures.len, model.texels, overrides.texels
        };
    }
    for &map,i in opt.maps {
        if map.slot != MapSlot.Roughness { continue; }
        let source = (split+i) as i32;
        if opt.input.len > 0 || packed_override(opt,map.material) >= 0 ||
           s.materials[map.material].metallic_roughness_texture == -1 {
            s.materials[map.material].metallic_roughness_texture = source;
        } else {
            // A film may author different metalness every frame.
            let issue = roughness_map(s,map.material,source,ScalarChannel.Green);
            if issue.len != 0 { fail_pose(issue,number,step,opt.temporal); }
        }
    }
    if opt.ortho_height >= 0.0 { s.camera.ortho_height = opt.ortho_height; }
    if opt.aperture >= 0.0 { s.camera.aperture = opt.aperture; }
    let err = if shared { validate_pose(s) } else { validate(s) };
    if err.len > 0 { fail_pose(err,number,step,opt.temporal); }
    if opt.fit {
        let problem = fit_validated(s,spec.render.width,spec.render.height);
        if problem.len > 0 { fail_pose(problem,number,step,opt.temporal); }
    }
    if opt.export_camera || opt.export_lights {
        let aspect = (spec.render.width as f32)/spec.render.height;
        let problem = cutscene::capture(s,opt.export_camera,opt.export_lights,aspect);
        if problem != "" { fail_pose(problem,number,step,opt.temporal); }
    }
}

// glTF channels target node indices. A draw function must keep the same
// instances, meshes and material data in the same order between samples.
// The model and override image arrays are immutable throughout the clip.
fn check_animation_pose(base: const Scene&, s: const Scene&, factors: const MaterialTarget[:] = []) -> const u8[:] {
    if s.instances.len != base.instances.len { return "animation changed the instance count"; }
    if s.cameras != base.cameras || s.punctual != base.punctual || s.rig_text != base.rig_text ||
       s.require_punctual != base.require_punctual {
        return "animation changed camera projection or light parameters, use static values and animate node poses";
    }
    if s.nodes.len != base.nodes.len || s.node_text != base.node_text {
        return "animation changed the scene hierarchy";
    }
    for &node,i in s.nodes {
        var before = base.nodes[i];
        before.local = node.local;
        if before != node { return "animation changed a node binding"; }
    }
    // frame_mesh tracks the importer's local source for a generated
    // preview. The node, mesh and actual tangent bindings are exported.
    for &item,i in s.instances {
        if item.mesh != base.instances[i].mesh || looks::original(item) != looks::original(base.instances[i]) ||
           item.mapping != base.instances[i].mapping || item.tangent != base.instances[i].tangent {
            return "animation changed an instance's mesh or material binding";
        }
    }
    let geometry = asset::check_animation_geometry(base,s);
    if geometry != "" { return geometry; }
    if s.map_labels != base.map_labels || s.texture_labels != base.texture_labels {
        return "animation changed image, texture or sampler metadata";
    }
    if s.look_text != base.look_text || s.material_names != base.material_names ||
       s.variant_names != base.variant_names || s.variant_maps != base.variant_maps {
        return "animation changed material names or variants";
    }
    if s.shader_programs != base.shader_programs || s.shader_operations != base.shader_operations ||
       s.shader_parameters != base.shader_parameters || s.shader_bindings != base.shader_bindings ||
       s.shader_values != base.shader_values { return "animation changed shader data"; }
    if s.decals != base.decals { return "animation changed a decal projector"; }
    if s.wear_layers != base.wear_layers { return "animation changed a material wear mask"; }
    if s.materials.len != base.materials.len || s.textures != base.textures || s.texels != base.texels {
        return "animation changed material or texture data";
    }
    if s.materials != base.materials {
        for &m,i in s.materials {
            var initial = base.materials[i];
            if initial == m { continue; }
            for target in factors {
                if target.material != i { continue; }
                if target.property == MaterialProperty.BaseColor {
                    if initial.unlit_base { initial.emission = m.emission; }
                    else { initial.albedo = m.albedo; }
                    initial.alpha = m.alpha;
                } else if !initial.unlit_base { initial.emission = m.emission; }
            }
            if initial != m { return "animation changed material or texture data"; }
        }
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

// Subdivide each selected interval, even when --at leaves uneven gaps.
// Frame.number names the containing frame. Keep the fractional time separate
// so rebasing a clip to zero does not lose precision on a late selection.
fn export_sample(opt: const Options&, index: i64, divisions: i64) -> i64, f32 {
    let slot = index/divisions;
    let step = index%divisions;
    let a = if opt.selection.len > 0 { opt.selection[slot] } else { opt.first+slot };
    if step == 0 { return a,0; }
    let b = if opt.selection.len > 0 { opt.selection[slot+1] } else { a+1 };
    // Divide first to avoid overflowing (b-a)*step on a long shot.
    let span = b-a;
    let tail = (span%divisions)*step;
    let whole = (span/divisions)*step+tail/divisions;
    return a+whole,((tail%divisions) as f32)/divisions;
}

fn check_animation_sample(issue: const u8[:], number: i64, index: i64, divisions: i64) {
    if issue.len == 0 { return; }
    if divisions > 1 { fail_pose(str("sample ",index," - ",issue),number,0,1); }
    fail_pose(issue,number,0,1);
}

fn export_animation<Draw>(spec: const Film&, opt: const Options&, model: const Scene&,
                          input: asset::Document, overrides: const Scene&, frames: i64) {
    var base = Scene {};
    var previous = draw_pose(base,spec,opt,model,input,overrides,opt.first,0,Draw);
    // Keep two scenes and a dense array of transforms. Bound the latter
    // before looping over a potentially long user-supplied frame range.

    var times: f32[>..] = [0];
    var poses: Transform[>..] = [];
    append_pose(poses,base);
    let stride = 40*poses.len+4+16*opt.factors.len;
    let limit = (512*1024*1024)/stride;
    let divisions = opt.animation_substeps;
    if limit < 2 || frames-1 > (limit-1)/divisions { fail("animation samples exceed 512 MiB"); }
    let count = (frames-1)*divisions+1;
    var colors: float4[>..] = [];
    let initial = append_material_pose(colors,base,opt.factors);
    if initial.len > 0 { fail(initial); }
    for index in 1..count {
        let number,fraction = export_sample(opt,index,divisions);
        let seconds = (number+fraction)/spec.fps;
        let relative = ((number-opt.first)+fraction)/spec.fps;
        if divisions > 1 && (seconds <= previous || relative <= times[index-1]) {
            fail_pose("animation sample times overlap at float precision, reduce --animation-substeps",number,0,1);
        }
        var s = Scene {};
        draw_at(s,spec,opt,model,input,overrides,number,0,seconds,Draw);
        let err = check_animation_pose(base,s,opt.factors);
        check_animation_sample(err,number,index,divisions);
        previous = seconds;
        times.push(relative);
        append_pose(poses,s);
        let invalid = append_material_pose(colors,s,opt.factors);
        check_animation_sample(invalid,number,index,divisions);
    }
    let keys = MaterialKeys { opt.factors[..],colors[..] };
    let problem = if opt.report.len > 0 { cost::save(base,opt.animation,opt.report,opt.costs,times,poses,keys) }
                  else { save_animation(base,opt.animation,times,poses,"",keys) };
    if problem.len > 0 { fail(problem); }
    if !opt.quiet { print(spec.title,"  ",count," keys  ",opt.animation); }
}

// Extract one selected instance in scene coordinates. The first draw
// preflights the full file before collecting further poses.
fn export_vat<Draw>(spec: const Film&, opt: const Options&, model: const Scene&,
                    input: asset::Document, overrides: const Scene&, frames: i64) {
    var clip = vat::Clip { limits:vat::Limits { opt.vat_limit,opt.vat_mib*1048576 } };
    var mesh_id: i32 = -1;
    let divisions = opt.vat_substeps;
    if frames-1 > 268435455/divisions { fail(vat::reason(vat::Status.TextureLimit)); }
    let count = (frames-1)*divisions+1;
    for index in count {
        let number,fraction = export_sample(opt,index,divisions);
        var s = Scene {};
        draw_at(s,spec,opt,model,input,overrides,number,0,(number+fraction)/spec.fps,Draw);
        if opt.vat_instance >= s.instances.len { fail_pose(str("missing vertex animation instance at sample ",index),number,0,1); }
        let item = s.instances[opt.vat_instance];
        if index == 0 {
            mesh_id = item.mesh;
            let range = s.meshes[mesh_id];
            let plan = vat::estimate(range.vertex_count,range.face_count,count,range.has_uv1,clip.limits);
            if plan.status != vat::Status.Ok { fail(vat::reason(plan.status)); }
        } else if mesh_id != item.mesh { fail_pose(str("vertex animation instance changed mesh at sample ",index),number,0,1); }
        var mesh = Mesh {};
        let issue = extract_mesh(mesh,s,item);
        if issue.len > 0 { fail_pose(issue,number,0,1); }
        let report = vat::record(clip,mesh,((number-opt.first)+fraction)/spec.fps);
        if report.status != vat::Status.Ok {
            let why = str(vat::reason(report.status)," at sample ",index);
            if report.vertex >= 0 { fail_pose(str(why," at vertex ",report.vertex),number,0,1); }
            if report.face >= 0 { fail_pose(str(why," at face ",report.face),number,0,1); }
            fail_pose(why,number,0,1);
        }
    }
    let issue = vat::save(opt.vat_path,clip);
    if issue.len > 0 { fail(issue); }
    let plan = vat::plan(clip);
    if !opt.quiet {
        print(spec.title,"  ",count," samples  ",clip.ids.len," vertices  2 x ",
              plan.width,"x",plan.height," RGBA32F  ",plan.file_bytes," bytes  ",opt.vat_path);
    }
}

fn add_coverage(alpha: f32[>..]&, area: Window, sample_area: Window, sample_alpha: const f32[:]) {
    let count = area.width*area.height;
    if alpha.len == 0 { alpha.resize(count,0.0); }
    assert(alpha.len == count && sample_alpha.len == sample_area.width*sample_area.height);
    let ox = area.x-sample_area.x;
    let oy = area.y-sample_area.y;
    for y in area.height {
        let src = (oy+y)*sample_area.width+ox;
        let dst = y*area.width;
        for x in area.width { alpha[dst+x] += sample_alpha[src+x]; }
    }
}

// Draw beauty and any auxiliary depth or normal passes needed by active screen
// stages on WebGPU. Only commit cropped coverage after every draw succeeds so
// mid-sample device loss can fall back cleanly to CPU without corrupting alpha.
fn wgpu_sample(web_cache: gpu_preview::WebCache&, web_tree: Tree&, s: const Scene&, cfg: Render,
               plan: const screen::Plan&, active: bool, frame: i64, area: Window, sample_area: Window,
               pixels: float3[>..]&, depths: float3[>..]&, normals: float3[>..]&,
               alpha: f32[>..]&) -> bool {
    var sample_alpha: f32[>..] = [];
    if !gpu_preview::wgpu_draw(web_cache,web_tree,s,cfg,frame,sample_area,pixels,sample_alpha) {
        return false;
    }
    if active && plan.depth {
        var aux = cfg;
        aux.pass = Pass.Depth;
        aux.spp = 1;
        aux.bounces = 1;
        aux.transparent = false;
        aux.shade_block = 1;
        aux.balanced_preview = false;
        var unused: f32[>..] = [];
        if !gpu_preview::wgpu_draw(web_cache,web_tree,s,aux,frame,sample_area,depths,unused) {
            return false;
        }
        if plan.normals {
            aux.pass = Pass.Normal;
            if !gpu_preview::wgpu_draw(web_cache,web_tree,s,aux,frame,sample_area,normals,unused) {
                return false;
            }
        }
    }
    if cfg.transparent { add_coverage(alpha,area,sample_area,sample_alpha); }
    true
}

fn shoot<Draw,Shade>(spec: const Film&, opt: const Options&, model: const Scene&,
               input: const asset::Document&, start: i64, effects: const screen::Effect[:]) {
    let write = opt.atlas.len > 0 || opt.still.len > 0 || opt.directory.len > 0 || opt.pipe;
    var overrides = Scene {};
    read_overrides(overrides,opt,model);
    // These arrays remain immutable for the entire frame sequence.
    let model_error = texture::check_pixels(model.texels);
    if model_error.len > 0 { fail(model_error); }
    let map_error = texture::check_pixels(overrides.texels);
    if map_error.len > 0 { fail(map_error); }
    let base = if opt.resuming { resume::sequence(spec,opt,model,overrides) } else { 0 as u64 };
    var audit = qa::State {};
    let frames = if opt.selection.len > 0 { opt.selection.len } else { opt.last-opt.first+1 };
    if opt.vat_path.len > 0 {
        export_vat(spec,opt,model,input,overrides,frames,Draw);
        return;
    }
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
    var web_tree = Tree {};
    var surface_passes = false;
    for &effect in effects {
        if effect.depth || effect.normals { surface_passes = true; break; }
    }
    var web_cache = gpu_preview::WebCache { opt.preview_id.len > 0 && (frames > 1 || opt.temporal > 1 || surface_passes) };
    let linked = opt.preview_link != gpu_preview::Link.Off;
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
        var plate = layers::Frame {};
        var accelerated = false;
        var used_device = false;
        var first_exposure: f32 = 1.0;
        var varying = false;
        // Preserve the model's first shutter pose until every sample has
        // bound and run its screen passes. A late failure must not
        // replace a companion model while rendering the still.
        var first_pose = Scene {};
        var current = Scene {};
        for step in passes {
            var s .= current;
            if step == 0 && opt.model.len > 0 { s .= first_pose; }
            if step > 0 { clear_scene(s); }
            let seconds = draw_pose(s,spec,opt,model,input,overrides,number,step,Draw);
            var plan = screen::Plan {};
            if s.screen_passes.len > 0 {
                let err = screen::bind(plan,effects,s.screen_passes);
                if err.len > 0 { fail_pose(err,number,step,opt.temporal); }
            }
            if opt.resuming {
                signature = screen::signature(signature,plan);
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
                    let problem = qa::report_pose(audit,s,cam,number,opt.qa_settings,opt.qa_name);
                    if problem.len > 0 { fail_pose(problem,number,step,opt.temporal); }
                    continue;
                }
                if opt.scout {
                    let problem = inspect::report_scout(s,cam,number,opt.json_output);
                    if problem.len > 0 { fail(problem); }
                }
                if opt.picked {
                    let problem = inspect::report_pick(s,cam,opt.x,opt.y,number,opt.json_output,
                                                       opt.pick_lights,cfg.seed,cfg.filter_gloss);
                    if problem.len > 0 { fail(problem); }
                }
            }
            if write && step == 0 && opt.preview_link == gpu_preview::Link.Device {
                accelerated = gpu_preview::exchange(s,cfg,number,passes,area,pixels);
                if accelerated { used_device = true; continue; }
                if opt.preview_strict { fail("the requested GPU could not render this frame"); }
            }
            if write && opt.layered {
                if plan.stages.len > 0 { fail("multilayer EXR requires a scene without screen effects"); }
                let problem = layers::render(plate,s,cfg,opt.layers,target,opt.matte_paths,opt.matte_solo);
                if problem.len > 0 { fail_pose(problem,number,step,opt.temporal); }
                continue;
            }
            if write {
                let active = plan.stages.len > 0 && cfg.pass == Pass.Beauty;
                let sample_area = if active { expand_window(area,cfg.width,cfg.height,plan.margin) } else { area };
                let web = opt.preview_link == gpu_preview::Link.Wgpu;
                var depths: float3[>..] = [];
                var normals: float3[>..] = [];
                let drawn = web && wgpu_sample(web_cache,web_tree,s,cfg,plan,active,number,area,sample_area,pixels,depths,normals,alpha);
                if web {
                    accelerated = drawn && (step == 0 || accelerated);
                    used_device = used_device || drawn;
                }
                if !drawn {
                    if opt.preview_strict { fail("the requested GPU could not render this frame"); }
                    render_sample(cache,s,cfg,pixels,sample_area,frames > 1 || passes > 1,fixed_input);
                    if cfg.transparent { coverage::accumulate(alpha,cfg,area,pixels[..area.width*area.height]); }
                }
                if active {
                    let err = if drawn {
                        screen::apply_buffers(s,cfg,plan,seconds,area,pixels,depths[..],normals[..],Shade)
                    } else {
                        screen::apply_with_cache(cache,true,s,cfg,plan,seconds,area,pixels,Shade)
                    };
                    if err.len > 0 { fail_pose(err,number,step,opt.temporal); }
                }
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
        if opt.model.len > 0 {
            let s .= first_pose;
            if opt.godot_bundle {
                let prefix = opt.model[..opt.model.len-4];
                check_output(opt,str(prefix,".shaders.json"));
                for i in s.textures.len { check_output(opt,str(prefix,".tex-",i,".png")); }
                for i in s.instances.len+s.nodes.len { check_output(opt,str(prefix,".node-",i,".gdshader")); }
            }
            if opt.decal_bundle { check_output(opt,str(opt.model[..opt.model.len-4],".decals.json")); }
            let failure = if opt.decal_bundle { decal::save(s,opt.model[..opt.model.len-4]) }
                          else if opt.godot_bundle { godot::save(s,opt.model[..opt.model.len-4]) }
                          else if opt.report.len > 0 { cost::save(s,opt.model,opt.report,opt.costs) }
                          else { save_scene(s,opt.model) };
            if failure.len > 0 { fail(failure); }
        }
        if opt.resuming && (used_device || (receipt.present && (opt.preview_strict || signature != receipt.signature))) {
            signature = resume::device(signature,opt);
        }
        if receipt.present {
            resume::verify(path,receipt,signature,target,opt.pipe,linked);
            if linked {
                gpu_preview::message(6,number,path.len);
                write_stdout(path);
                flush_stdout();
            }
            if !opt.quiet {
                if opt.pipe && opt.progress { write_stderr(str(index+1,"/",frames,"  f",number,"  reused\n")); }
                if !opt.pipe { print("f",number,"  ",path,"  reused"); }
            }
            continue;
        }
        if write {
            let rendered = if opt.preview_link == gpu_preview::Link.Off { tick } else { clock_ns() };
            if passes > 1 {
                for p,i in sum { pixels[i] = p / passes; }
            }
            var grade = spec.grade;
            if !varying { grade.exposure *= first_exposure; }
            if spec.render.transparent && !opt.layered { coverage::resolve(alpha,spec.render,passes); }
            if opt.layered {
                let problem = layers::save(plate,path);
                if problem.len > 0 { fail(problem); }
            } else if opt.atlas.len > 0 {
                var cell: u8[>..] = [];
                frame_bytes(cell,spec.render,grade,pixels,area,target,alpha);
                let error = sprite::push(sheet,number,cell);
                if error.len != 0 { fail(error); }
            } else {
                let err = save_window(path,spec.render,grade,pixels,opt.pipe,area,target,stamp,signature,alpha,linked);
                if err.len > 0 { fail(err); }
            }
            if linked {
                let name: const u8[:] = if opt.preview_id.len > 0 { path[..] } else { "" };
                gpu_preview::complete(number,tick,rendered,accelerated,name);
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
    if opt.lint && opt.json_output {
        var line: u8[>..] = [];
        format(line,"{\"version\":1,\"type\":\"lint\",\"ok\":true,\"frames\":",frames,
               ",\"first\":",opt.first,",\"last\":",opt.last,",\"samples_per_frame\":",opt.temporal);
        if opt.selection.len > 0 {
            line.append(",\"selection\":[");
            for frame,i in opt.selection {
                if i > 0 { line.push(','); }
                format(line,frame);
            }
            line.push(']');
        }
        line.push('}');
        print(line);
    } else if opt.lint && !opt.quiet {
        print(spec.title, "  checked ", frames, " frames in ", (clock_ns()-start)/1000000.0, " ms");
    }
}
