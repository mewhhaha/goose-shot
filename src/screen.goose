// Screen programs run in scene-linear RGB before shutter accumulation.
// The chain owns no frame buffers and keeps read and write slices distinct.
namespace screen;
import .frame_render;
import .screen_types;

struct Pixel {
    x: i64, y: i64, width: i64, height: i64, seconds: f32, radius: i64, area: Window,
    colors: const float3[:], depths: const float3[:], normals: const float3[:],
    view: View,
}

root struct Plan {
    stages: Effect[>..] = [],
    margin: i64 = 0, depth: bool = false, normals: bool = false,
}

fn index(p: const Pixel&, dx: i64, dy: i64) -> i64 {
    let x = clamp(p.x-p.area.x+clamp(dx,-p.radius,p.radius),0,p.area.width-1);
    let y = clamp(p.y-p.area.y+clamp(dy,-p.radius,p.radius),0,p.area.height-1);
    y*p.area.width+x
}

fn color(p: const Pixel&, dx: i64 = 0, dy: i64 = 0) -> float3 {
    p.colors[index(p,dx,dy)]
}

fn depth(p: const Pixel&, dx: i64 = 0, dy: i64 = 0) -> f32 {
    if p.depths.len == 0 { return 0; }
    p.depths[index(p,dx,dy)].x
}

fn normal(p: const Pixel&, dx: i64 = 0, dy: i64 = 0) -> float3 {
    if p.normals.len == 0 { return float3_0; }
    let i = index(p,dx,dy);
    if p.depths[i].x <= 0 { return float3_0; }
    p.normals[i]*2.0-float3_1
}

fn scalar(name: u8[..32], value: f32) -> Input { Input { name,Kind.Scalar,rgb(value) } }
fn tint(name: u8[..32], value: float3) -> Input { Input { name,Kind.Color,value } }
fn toggle(name: u8[..32], value: bool) -> Input {
    Input { name,Kind.Toggle,if value { float3_1 } else { float3_0 } }
}

var message: u8[256] = [0;256];
fn issue(stage: const u8[:], problem: const u8[:], field: const u8[:] = "") -> const u8[:] {
    let text = str("screen pass ",stage," ",problem,if field.len > 0 { " " } else { "" },field);
    let n = min(text.len,message.len);
    message[..n].move_from(text[..n]);
    message[..n]
}

fn check_inputs(name: const u8[:], fields: const Input[:]) -> const u8[:] {
    for &field,i in fields {
        if !importer::tag(field.name) || !finite3(field.value) { return issue(name,"invalid input",field.name); }
        if field.kind == Kind.Toggle && field.value != float3_1 && field.value != float3_0 {
            return issue(name,"invalid toggle",field.name);
        }
        for &earlier in fields[..i] {
            if field.name == earlier.name { return issue(name,"duplicate input",field.name); }
        }
    }
    ""
}

fn check(effects: const Effect[:]) -> const u8[:] {
    for &effect,i in effects {
        if !importer::tag(effect.name) { return "invalid screen pass name"; }
        if effect.radius < 0 || effect.radius > 16384 { return issue(effect.name,"invalid pixel radius"); }
        let err = check_inputs(effect.name,effect.inputs);
        if err.len > 0 { return err; }
        for &earlier in effects[..i] {
            if earlier.name == effect.name { return issue(effect.name,"registered twice"); }
        }
    }
    ""
}

fn bind(plan: Plan&, effects: const Effect[:], stages: const Stage[:]) -> const u8[:] {
    plan.stages.clear();
    plan.margin = 0;
    plan.depth = false;
    plan.normals = false;
    let err = check(effects);
    if err.len > 0 { return err; }
    if stages.len > 64 { return "screen chain exceeds 64 stages"; }
    for &stage in stages {
        var index0: i64 = -1;
        for &effect,i in effects {
            if effect.name == stage.name { index0 = i; break; }
        }
        if index0 < 0 { return issue(stage.name,"is not registered"); }
        var effect = effects[index0];
        let problem = check_inputs(stage.name,stage.inputs);
        if problem.len > 0 { return problem; }
        for &input in stage.inputs {
            var found = false;
            for &slot in effect.inputs {
                if slot.name != input.name { continue; }
                if slot.kind != input.kind { return issue(stage.name,"wrong type for",slot.name); }
                slot.value = input.value;
                found = true;
                break;
            }
            if !found { return issue(stage.name,"unknown input",input.name); }
        }
        if !stage.enabled { continue; }
        plan.margin += effect.radius;
        plan.depth = plan.depth || effect.depth || effect.normals;
        plan.normals = plan.normals || effect.normals;
        plan.stages.push(effect);
    }
    ""
}

// Use the executable fingerprint for the compiled callback and hash only
// the actual bytes of names and configured values, never borrowed pointers.
fn signature(var key: u64, plan: const Plan&) -> u64 {
    key = hash_combine(key,hash(plan.stages.len));
    for &effect in plan.stages {
        key = hash_combine(key,hash(effect.name[..]));
        key = hash_combine(key,hash(effect.radius));
        key = hash_combine(key,hash(bytes_of([effect.depth,effect.normals])));
        for &field in effect.inputs {
            key = hash_combine(key,hash(field.name[..]));
            key = hash_combine(key,hash(bytes_of([field.kind])));
            key = hash_combine(key,hash(bytes_of([field.value])));
        }
    }
    key
}

fn unavailable(p: const Pixel&, effect: const Effect&) -> float3,bool {
    return float3_0,false;
}

fn apply<Shade>(s: const Scene&, cfg: Render, plan: const Plan&, seconds: f32, target: Window,
                pixels: float3[>..]&) -> const u8[:] {
    var world = World {};
    var tree = Tree {};
    var grid = ShadowGrid {};
    var shaders = Shading {};
    var cache = frame_cache::State { world,tree,grid,shaders };
    apply_with_cache(cache,false,s,cfg,plan,seconds,target,pixels,Shade)
}

fn apply_buffers<Shade>(s: const Scene&, cfg: Render, plan: const Plan&, seconds: f32, target: Window,
                        pixels: float3[>..]&, depths: const float3[:], normals: const float3[:]) -> const u8[:] {
    if !valid_window(target,cfg.width,cfg.height) || !is_finite(seconds) { return "invalid screen pass window or time"; }
    let area = expand_window(target,cfg.width,cfg.height,plan.margin);
    let count = area.width*area.height;
    if count != pixels.len { return "screen input does not cover the requested margins"; }
    if plan.stages.len == 0 { return ""; }
    if plan.depth && depths.len != count { return "screen depth input does not cover the requested margins"; }
    if plan.normals && normals.len != count { return "screen normal input does not cover the requested margins"; }
    var scratch: float3[>..] = [];
    scratch.resize(count,float3_0);
    // Match the center rays used for depth, after film, CLI and glTF
    // camera selection. The crop has full-frame pixel coordinates.
    let center = view(s.camera,cfg.width,cfg.height);
    var margin = plan.margin;
    for &effect,k in plan.stages {
        let src = if k%2 == 0 { pixels[..] } else { scratch[..] };
        let dst = if k%2 == 0 { scratch[..] } else { pixels[..] };
        // Shrink the valid rectangle after each stage. The following
        // pass never reads the uncomputed edge of the scratch buffer.
        margin -= effect.radius;
        let output = expand_window(target,cfg.width,cfg.height,margin);
        var p = Pixel { 0,0,cfg.width,cfg.height,seconds,effect.radius,area,src,depths[..0],normals[..0],center };
        if effect.depth || effect.normals { p.depths = depths; }
        if effect.normals { p.normals = normals; }
        for y in output.y..output.y+output.height {
            p.y = y;
            for x in output.x..output.x+output.width {
                p.x = x;
                let result,ok = Shade(p,effect);
                if !ok { return issue(effect.name,"has no implementation"); }
                if !finite3(result) { return issue(effect.name,"returned non-finite RGB"); }
                dst[(y-area.y)*area.width+x-area.x] = result;
            }
        }
    }
    let final = if plan.stages.len%2 == 0 { pixels[..] } else { scratch[..] };
    for y in target.height {
        let start = (y+target.y-area.y)*area.width+target.x-area.x;
        for x in target.width { pixels[y*target.width+x] = final[start+x]; }
    }
    pixels.resize(target.width*target.height,float3_0);
    ""
}

fn apply_with_cache<Shade>(cache: frame_cache::State&, beauty_ready: bool, s: const Scene&, var cfg: Render,
                           plan: const Plan&, seconds: f32, target: Window, pixels: float3[>..]&) -> const u8[:] {
    if !valid_window(target,cfg.width,cfg.height) || !is_finite(seconds) { return "invalid screen pass window or time"; }
    let area = expand_window(target,cfg.width,cfg.height,plan.margin);
    let count = area.width*area.height;
    if count != pixels.len { return "screen input does not cover the requested margins"; }
    if plan.stages.len == 0 { return ""; }
    var depths: float3[>..] = [];
    var normals: float3[>..] = [];
    cfg.spp = 1;
    cfg.transparent = false;
    cfg.shade_block = 1;
    cfg.balanced_preview = false;
    if plan.depth {
        // A normal pass also requires depth. Reuse the current geometry,
        // mask index and fixed projection across both center samples.
        cfg.pass = if plan.normals { Pass.Normal } else { Pass.Depth };
        let shaders .= cache.shaders;
        if !beauty_ready { prepare(s,cfg,cache.world,cache.tree,cache.grid,film_energy,shaders); }
        let dynamic_lens = shaders.offsets.len == 0;
        if dynamic_lens { plan_camera(s,cfg,cache.world,shaders); }
        cfg.pass = Pass.Depth;
        render_prepared(cache,s,cfg,depths,area);
        if plan.normals {
            cfg.pass = Pass.Normal;
            let emission_only = shaders.emission_only;
            shaders.emission_only = false;
            render_prepared(cache,s,cfg,normals,area);
            shaders.emission_only = emission_only;
        }
        // The beauty cache uses empty offsets to signal per-lens projection.
        if dynamic_lens { shaders.offsets.clear(); }
    }
    apply_buffers(s,cfg,plan,seconds,target,pixels,depths[..],normals[..],Shade)
}
