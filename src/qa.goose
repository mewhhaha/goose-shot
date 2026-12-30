// Screen-space continuity checks. Each slot carries one projected center and
// visibility bit between poses. Nothing from the source scene is retained.
namespace qa;
import .world;
import .subjects;
import json;

struct Settings {
    object: i64 = -1,
    margin_px: f32 = 0.0,
    jump_px: f32 = -1.0,
    include_large: bool = false,
}

struct Counts {
    frames: i64 = 0, checked: i64 = 0, ignored: i64 = 0, issues: i64 = 0,
    near: i64 = 0, offscreen: i64 = 0, edge: i64 = 0, jumps: i64 = 0, visibility: i64 = 0,
}

enum Reason { Outside, Behind, Missing, Nonfinite, Hidden, Ambiguous }
enum Issue {
    Near { min_depth: f32 },
    Offscreen { reason: Reason },
    Edge { clearance_px: f32 },
    Jump { distance_px: f64, px_per_frame: f64 },
    Visibility { visible: bool },
}
struct Finding { object: i64, issue: Issue }

struct Observation {
    center: float2 = float2_0,
    visible: bool = false,
    near: bool = false,
    ignored: bool = false,
    hidden: bool = false, // revealing a flag starts a new visibility history
}

root struct State {
    total: Counts = Counts {},
    current: Counts = Counts {},
    frame: i64 = -1, previous_frame: i64 = -1,
    width: i64 = 0, height: i64 = 0, near_plane: f32 = 0.0,
    settings: Settings = Settings {},
    jump_px: f32 = 0.0,
    selector: u8[>..] = [],
    history: Observation[>..] = [],
    findings: Finding[>..] = [],
}

fn report(state: State&, id: i64, issue: Issue) {
    state.findings.push(Finding { id, issue });
    state.current.issues += 1;
    match issue {
        Near => { state.current.near += 1; },
        Offscreen => { state.current.offscreen += 1; },
        Edge => { state.current.edge += 1; },
        Jump => { state.current.jumps += 1; },
        Visibility => { state.current.visibility += 1; },
    }
}

// Do the triangle and frame lie on opposite sides of edge AB? Project the
// frame half-extents onto the edge normal to test both windings.
fn separates(a: float3, b: float3, c: float3, hx: f64, hy: f64) -> bool {
    let nx: f64 = b.y - a.y;
    let ny: f64 = a.x - b.x;
    let limit = hx * abs(nx) + hy * abs(ny);
    let edge = (a.x + 0.5 - hx)*nx + (a.y + 0.5 - hy)*ny;
    let side = (c.x - a.x)*nx + (c.y - a.y)*ny;
    (edge > limit && side >= 0.0) || (edge < -limit && side <= 0.0)
}

fn intersects(cam: const View&, a: float3, b: float3, c: float3) -> bool {
    if max(a.x,max(b.x,c.x)) < -0.5 || min(a.x,min(b.x,c.x)) > cam.width - 0.5 ||
       max(a.y,max(b.y,c.y)) < -0.5 || min(a.y,min(b.y,c.y)) > cam.height - 0.5 { return false; }
    let hx: f64 = cam.width * 0.5;
    let hy: f64 = cam.height * 0.5;
    !separates(a,b,c,hx,hy) && !separates(b,c,a,hx,hy) && !separates(c,a,b,hx,hy)
}

// Only needed when bounds overlap but no vertex is in frame. A triangle
// can cover the entire image, or miss a corner despite overlapping bounds.
fn face_in_frame(s: const Scene&, cam: const View&, mesh: MeshRange, xf: Transform) -> bool {
    for f in s.faces[mesh.first_face..mesh.first_face+mesh.face_count] {
        let tri = [f.x, f.y, f.z];
        var poly: float3[..7] = [];
        var prev = rotate(xf.rotation, s.positions[f.z] * xf.scale) + xf.translation;
        var depth = dot(cam.forward, prev - cam.eye);
        for id in tri {
            let curr = rotate(xf.rotation, s.positions[id] * xf.scale) + xf.translation;
            let p = project(cam, curr);
            // An edge can cross both clipping planes. Insert intersections
            // in travel order to keep the polygon fan consistently wound.
            if cam.far > 0 && depth > cam.far && p.z <= cam.far {
                let t = (cam.far-depth)/(p.z-depth);
                poly.push(project(cam,prev+(curr-prev)*t));
            }
            if (depth >= cam.near) != (p.z >= cam.near) {
                let t = (cam.near - depth) / (p.z - depth);
                poly.push(project(cam, prev + (curr - prev) * t));
            }
            if cam.far > 0 && depth <= cam.far && p.z > cam.far {
                let t = (cam.far-depth)/(p.z-depth);
                poly.push(project(cam,prev+(curr-prev)*t));
            }
            if p.z >= cam.near && (cam.far == 0 || p.z <= cam.far) { poly.push(p); }
            prev = curr;
            depth = p.z;
        }
        for i in 2..poly.len {
            if intersects(cam, poly[0], poly[i-1], poly[i]) { return true; }
        }
    }
    return false;
}

fn inspect(state: State&, s: const Scene&, cam: const View&, id: i64, first: bool,
           refs: FaceReferences&) -> Observation {
    let item = s.instances[id];
    let mesh = s.meshes[item.mesh];
    var xf = item.transform;
    xf.rotation = normalize(xf.rotation);
    let right: f32 = cam.width - 0.5;
    let bottom: f32 = cam.height - 0.5;
    var lo = float3_0;
    var hi = float3_0;
    var inside = false;
    var start = true;
    mark_references(refs,s,item.mesh);
    for local,i in s.positions[mesh.first_vertex..mesh.first_vertex+mesh.vertex_count] {
        if !referenced(refs,i) { continue; }
        let p = project(cam, rotate(xf.rotation, local * xf.scale) + xf.translation);
        if !finite3(p) {
            report(state, id, Issue.Offscreen { Reason.Nonfinite });
            return Observation {};
        }
        if start { start = false; lo = p; hi = p; }
        lo = v(min(lo.x,p.x),min(lo.y,p.y),min(lo.z,p.z));
        hi = v(max(hi.x,p.x),max(hi.y,p.y),max(hi.z,p.z));
        if p.z >= cam.near && (cam.far == 0 || p.z <= cam.far) && p.x >= -0.5 && p.x <= right && p.y >= -0.5 && p.y <= bottom {
            inside = true;
        }
    }

    // Classify floors and backdrops once. A push-in on a previously framed
    // subject must still trigger a warning, however large the subject gets.
    if first && !state.settings.include_large && state.settings.object < 0 &&
       hi.z >= length(s.camera.aim - cam.eye) &&
       ((lo.x < -0.5 && hi.x > right && hi.x - lo.x > 1.5 * cam.width) ||
        (lo.y < -0.5 && hi.y > bottom && hi.y - lo.y > 1.5 * cam.height)) {
        return Observation { ignored: true };
    }

    let near = lo.z < cam.near;
    if near { report(state, id, Issue.Near { lo.z }); }
    let outside = hi.x < -0.5 || hi.y < -0.5 || lo.x > right || lo.y > bottom;
    if !inside && (hi.z < cam.near || (cam.far > 0 && lo.z > cam.far) || (!near && outside) || !face_in_frame(s, cam, mesh, xf)) {
        let reason = if hi.z < cam.near { Reason.Behind } else { Reason.Outside };
        report(state, id, Issue.Offscreen { reason });
        return Observation { near: near };
    }
    let clearance = min(min(lo.x + 0.5, lo.y + 0.5), min(right - hi.x, bottom - hi.y));
    if !near && clearance < state.settings.margin_px { report(state, id, Issue.Edge { clearance }); }
    let center = float2 { lo.x*0.5 + hi.x*0.5, lo.y*0.5 + hi.y*0.5 };
    return Observation { center, true, near };
}

// Pass a validated scene and its center-sample pinhole view. Changing the
// selection or resolution, or seeking back, resets history but keeps totals.
fn check(state: State&, s: const Scene&, cam: const View&, number: i64, settings: Settings = Settings {}) {
    check_slot(state,s,cam,number,settings,settings.object,"");
}

// The CLI resolves a name at every pose. Keep its one history entry
// even when a different instance now precedes the requested subject.
fn check_slot(state: State&, s: const Scene&, cam: const View&, number: i64,
              settings: Settings, slot: i64, selector: const u8[:]) {
    let compare = state.frame >= 0 && number > state.frame && cam.width == state.width &&
                  cam.height == state.height && settings.object == state.settings.object &&
                  settings.include_large == state.settings.include_large && selector == state.selector[..];
    if !compare {
        state.history.clear();
        state.selector.clear();
        state.selector.append(selector);
    }
    state.previous_frame = if compare { state.frame } else { -1 };
    state.frame = number;
    state.width = cam.width;
    state.height = cam.height;
    state.near_plane = cam.near;
    state.settings = settings;
    state.jump_px = if settings.jump_px < 0.0 { 3 * min(cam.width,cam.height) / 20.0 } else { settings.jump_px };
    state.findings.clear();
    state.current = Counts { frames: 1 };

    // An explicit ID occupies one slot even when absent from the pose.
    let selected = selector.len > 0 || settings.object >= 0;
    let count = if selected { 1 } else { s.instances.len };
    let before = state.history.len;
    state.history.resize(max(before,count), Observation {});
    var refs = FaceReferences {};
    for i in state.history.len {
        let id = if selected { slot } else { i };
        let old = state.history[i];
        var now = Observation {};
        if id < 0 {
            let reason = if id == -2 { Reason.Ambiguous } else { Reason.Missing };
            report(state,id,Issue.Offscreen { reason });
        } else if id >= s.instances.len {
            if selected { report(state, id, Issue.Offscreen { Reason.Missing }); }
            else if !old.visible { continue; }
        } else if !s.materials[s.instances[id].material].camera_visible {
            if selected { report(state,id,Issue.Offscreen { Reason.Hidden }); }
            else {
                state.history[i] = Observation { hidden: true };
                state.current.ignored += 1;
                continue;
            }
        } else if old.ignored {
            state.current.ignored += 1;
            continue;
        } else {
            now = inspect(state, s, cam, id, !selected && (i >= before || old.hidden), refs);
        }
        state.history[i] = now;
        if now.ignored {
            state.current.ignored += 1;
            continue;
        }
        state.current.checked += 1;
        if !compare || old.hidden { continue; }
        if now.visible != old.visible {
            report(state, id, Issue.Visibility { now.visible });
        } else if now.visible && !now.near && !old.near && state.jump_px > 0.0 {
            let dx: f64 = now.center.x as f64 - old.center.x;
            let dy: f64 = now.center.y as f64 - old.center.y;
            let distance = sqrt(dx*dx + dy*dy);
            let speed = distance / (number - state.previous_frame);
            if speed > state.jump_px { report(state, id, Issue.Jump { distance, speed }); }
        }
    }
    state.history.resize(count, Observation {});
    let c = state.current;
    state.total.frames += 1;
    state.total.checked += c.checked;
    state.total.ignored += c.ignored;
    state.total.issues += c.issues;
    state.total.near += c.near;
    state.total.offscreen += c.offscreen;
    state.total.edge += c.edge;
    state.total.jumps += c.jumps;
    state.total.visibility += c.visibility;
}

fn format_counts(dst: u8[>..]&, c: Counts) {
    format(dst, ",\"checked\":",c.checked,",\"ignored\":",c.ignored,",\"issues\":",c.issues,
           ",\"near\":",c.near,",\"offscreen\":",c.offscreen,",\"edge\":",c.edge,
           ",\"jumps\":",c.jumps,",\"visibility\":",c.visibility);
}

fn reason_name(reason: Reason) -> const u8[:] {
    match reason {
        Outside => "outside", Behind => "behind", Missing => "missing", Nonfinite => "nonfinite",
        Hidden => "hidden", Ambiguous => "ambiguous",
    }
}

fn format_frame(dst: u8[>..]&, state: const State&) {
    var empty = Scene {};
    var subjects = subject::Index {};
    format_scene_frame(dst,state,empty,subjects,-1,"");
}

fn format_scene_frame(dst: u8[>..]&, state: const State&, s: const Scene&,
                      subjects: const subject::Index&, slot: i64, selector: const u8[:]) {
    format(dst, "{\"type\":\"qa_frame\",\"frame\":",state.frame,",\"previous_frame\":");
    if state.previous_frame < 0 { format(dst,"null"); } else { format(dst,state.previous_frame); }
    format(dst, ",\"width\":",state.width,",\"height\":",state.height,",\"near_plane\":",state.near_plane,
           ",\"margin_px\":",state.settings.margin_px,",\"jump_px\":",state.jump_px);
    format_counts(dst, state.current);
    if slot >= 0 || selector.len > 0 {
        dst.append(",\"selection\":{");
        if selector.len > 0 {
            dst.append("\"query\":");
            json::format_string(dst,selector);
            dst.push(',');
        }
        dst.append("\"object\":");
        if slot < 0 { dst.append("null"); } else { format(dst,slot); }
        subject::fields(dst,subjects,s,slot);
        dst.push('}');
    }
    format(dst, ",\"findings\":[");
    for item,i in state.findings {
        if i > 0 { dst.push(','); }
        dst.append("{\"object\":");
        if item.object < 0 { dst.append("null"); } else { format(dst,item.object); }
        if item.object >= 0 && item.object < s.instances.len {
            subject::fields(dst,subjects,s,item.object);
        }
        dst.append(",\"kind\":");
        match item.issue {
            Near n => { format(dst,"\"near\",\"min_depth\":",n.min_depth); },
            Offscreen o => { format(dst,"\"offscreen\",\"reason\":\"",reason_name(o.reason),"\""); },
            Edge e => { format(dst,"\"edge\",\"clearance_px\":",e.clearance_px); },
            Jump j => { format(dst,"\"jump\",\"distance_px\":",j.distance_px,",\"px_per_frame\":",j.px_per_frame); },
            Visibility v => { format(dst,"\"visibility\",\"visible\":",v.visible); },
        }
        dst.push('}');
    }
    format(dst,"]}");
}

// Resolve and format while the pose is live. State never borrows scene text.
fn report_pose(state: State&, s: const Scene&, cam: const View&, number: i64,
               settings: Settings, selector: const u8[:]) -> const u8[:] {
    var subjects = subject::Index {};
    let problem = subject::index_scene(subjects,s);
    if problem.len > 0 { return problem; }
    let named = selector.len > 0;
    let slot = if named { subject::resolve(subjects,s,selector) } else { settings.object };
    check_slot(state,s,cam,number,settings,slot,selector);
    var line: u8[>..] = [];
    format_scene_frame(line,state,s,subjects,slot,selector);
    print(line);
    ""
}

fn format_summary(dst: u8[>..]&, state: const State&) {
    format(dst,"{\"type\":\"qa_summary\",\"frames\":",state.total.frames);
    format_counts(dst,state.total);
    dst.push('}');
}

fn print_frame(state: const State&) {
    var line: u8[>..] = [];
    format_frame(line, state);
    print(line);
}

fn print_summary(state: const State&) {
    var line: u8[>..] = [];
    format_summary(line, state);
    print(line);
}
