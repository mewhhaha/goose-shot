// Immutable event history and a bounded set of live material projectors.
// Birth times and spacing are properties of the path, independent of how
// often a frame is drawn or which animation samples run first.
namespace marks;
import .marks_binding;
import .rigid;
import dictionary;

struct Fade {
    hold: f32 = 0,
    fade: f32 = 1,
}

struct Brush {
    projector: decal::Projector,
    color: Fade = Fade {},
    roughness: Fade = Fade {},
    detail: Fade = Fade {}, // normal, metallic and emission
    follow: bool = false,
}

struct Knot {
    time: f32, center: float3, intensity: f32 = 1,
    outward: float3 = float3_0, up: float3 = float3_0,
}

struct Touch {
    id: i64, time: f32, receiver: i32,
    position: float3, normal: float3, up: float3,
    intensity: f32 = 1,
}

struct Event {
    id: i64, brush: Brush, start: i64, count: i64, spacing: f32,
    face: i64, weights: float3,
}

struct Sample {
    event: i64, ordinal: i64, knot: Knot, binding: Binding = Binding {},
}

root struct Track {
    first_id: i32 = 1<<28,
    events: Event[>..] = [],
    source: Knot[>..] = [],
    samples: Sample[>..] = [],
    timeline: i64[>..] = [],
    index: dictionary<i64,i64> = dictionary<i64,i64> {},
    duration: f32 = 0,
}

struct Key { event: i64, ordinal: i64 }

struct Active {
    key: Key, time: f32, projector: decal::Projector,
}

root struct Layer {
    active: Active[>..] = [],
    discarded: Key[>..] = [],
}

struct Report {
    error: const u8[:] = "",
    active: i64 = 0, discarded: i64 = 0, expired: i64 = 0, future: i64 = 0,
    failed: Key = Key { -1,-1 },
}

fn weight(f: Fade, age: f32) -> f32 {
    if age < 0 || age >= f.hold+f.fade { return 0; }
    if age <= f.hold { return 1; }
    let t = clamp((f.hold+f.fade-age)/f.fade,0.0,1.0);
    t*t*(3-2*t)
}

fn visible(p: const decal::Projector&) -> bool {
    let a .= p.paint;
    p.opacity > 0 && (a.color_mix > 0 || a.roughness_mix > 0 || a.metallic_mix > 0 ||
                      a.normal_mix > 0 || a.emission_mix > 0)
}

fn dab(var p: decal::Projector, k: Knot) -> decal::Projector {
    p.center = k.center;
    if k.outward != float3_0 { p.outward = k.outward; }
    if k.up != float3_0 { p.up = k.up; }
    p.opacity *= k.intensity;
    p
}

fn frame(s: const Scene&, p: const decal::Projector&, k: Knot) -> const u8[:] {
    if !(k.time >= 0 && is_finite(k.time) && k.intensity >= 0 && k.intensity <= 1) {
        return "invalid mark time or intensity";
    }
    let q = dab(p,k);
    decal::check(s,q)
}

// Carry distance through corners and pauses, accumulating in f64. The
// terminal sample only caps a nonempty residual, never a stationary hold.
fn resample(out: Sample[>..]&, s: const Scene&, event: i64, p: const decal::Projector&,
            path: const Knot[:], spacing: f32, room: i64) -> const u8[:] {
    out.push(Sample { event,0,path[0] });
    var arc: f64 = 0;
    var last = path[0];
    for i in 1..path.len {
        let a = path[i-1];
        let b = path[i];
        if b.time <= a.time { return "mark stroke times must increase"; }
        let from = dab(p,a);
        let to = dab(p,b);
        let length0 = length(projection::wide(b.center)-projection::wide(a.center));
        if length0 == 0 { continue; }
        let end = arc+length0;
        if end/spacing > room { return "too many mark samples"; }
        while (out.len as f64)*spacing <= end {
            if out.len >= room { return "too many mark samples"; }
            let t = (((out.len as f64)*spacing-arc)/length0) as f32;
            let normal = lerp(decal::axis(from.outward),decal::axis(to.outward),t);
            let up = lerp(decal::axis(from.up),decal::axis(to.up),t);
            if !(length_sq(cross(normal,up)) > 1e-10) { return "ambiguous mark stroke rotation"; }
            let k = Knot { lerp(a.time,b.time,t),lerp(a.center,b.center,t),
                           lerp(a.intensity,b.intensity,t),unit(normal),unit(up) };
            let error = frame(s,p,k);
            if error != "" { return error; }
            out.push(Sample { event,out.len,k });
        }
        arc = end;
        last = b;
    }
    if arc > (((out.len-1) as f64)+1e-6)*spacing {
        if out.len >= room { return "too many mark samples"; }
        out.push(Sample { event,out.len,last });
    }
    ""
}

// Merge the new sorted run with the existing time index. Fixed-tick
// recording takes the append path. Equal times favor the larger event ID
// when the active budget is full.
fn earlier(track: const Track&, i: i64, j: i64) -> bool {
    let a .= track.samples[i];
    let b .= track.samples[j];
    if a.knot.time != b.knot.time { return a.knot.time < b.knot.time; }
    if a.event != b.event { return track.events[a.event].id < track.events[b.event].id; }
    a.ordinal < b.ordinal
}

fn merge_run(track: Track&, start: i64) {
    for i in start..track.samples.len { track.timeline.push(i); }
    if start == 0 || earlier(track,track.timeline[start-1],start) { return; }
    var a = start-1;
    var b = track.samples.len-1;
    var cursor = b;
    while b >= start {
        if a >= 0 && earlier(track,b,track.timeline[a]) {
            track.timeline[cursor] = track.timeline[a];
            a--;
        } else {
            track.timeline[cursor] = b;
            b--;
        }
        cursor--;
    }
}

fn record(track: Track&, s: const Scene&, id: i64, brush: Brush, path: const Knot[:],
          spacing: f32, face: i64, weights: float3) -> const u8[:] {
    if id < 0 || track.first_id < 0 { return "invalid mark ID"; }
    let old = track.index.get(id);
    if old {
        let e .= track.events[old];
        if e.brush == brush && e.spacing == spacing && e.face == face && e.weights == weights &&
           track.source[e.start..e.start+e.count] == path { return ""; }
        return "mark event ID reused for different content";
    }
    let start = track.samples.len;
    let room = min((1<<18)-start,2147483648-(track.first_id as i64)-start);
    if room < 1 || track.events.len >= 1<<16 || path.len > (1<<18)-track.source.len {
        return "mark history is full";
    }
    let p .= brush.projector;
    if path.len == 0 || !visible(p) { return "mark needs a path and visible paint"; }
    let issue = decal::check(s,p);
    if issue != "" { return issue; }
    for k in path {
        let invalid = frame(s,p,k);
        if invalid != "" { return invalid; }
    }
    var longest: f32 = 0;
    for f in [brush.color,brush.roughness,brush.detail] {
        let duration = f.hold+f.fade;
        if f.hold < 0 || f.fade < 0 || !mesh_positive(duration) { return "invalid mark lifetime"; }
        longest = max(longest,duration);
    }
    var pending: Sample[>..] = [];
    let error = resample(pending,s,track.events.len,p,path,spacing,room);
    if error != "" { return error; }
    if face >= 0 {
        let b,failed = anchor(s,p,face,weights);
        if failed != "" { return failed; }
        pending[0].binding = b;
    } else if brush.follow {
        var source = Mesh {};
        let invalid = extract_mesh(source,s,s.instances[p.receiver].mesh);
        if invalid != "" { return invalid; }
        var world = World {};
        var tree = Tree {};
        let failed = projection::build(world,tree,source,Transform {});
        if failed != "" { return failed; }
        let cosine = max(0.0,trig::cos(p.cutoff_deg*0.01745329252)-1e-6);
        for &sample in pending {
            let at = dab(p,sample.knot);
            let hit = projection::cast(world,tree,projection::wide(at.center),decal::axis(at.outward),
                                       at.behind,at.ahead,cosine);
            if hit.face < 0 { return "mark missed receiver"; }
            let b,invalid_face = anchor(s,at,hit.face,projection::narrow(hit.bary));
            if invalid_face != "" { return invalid_face; }
            sample.binding = b;
        }
    }
    track.index.insert(id,track.events.len);
    track.events.push(Event { id,brush,track.source.len,path.len,spacing,face,weights });
    track.source.append(path);
    track.samples.append(pending);
    track.duration = max(track.duration,longest);
    merge_run(track,start);
    ""
}

fn stamp(track: Track&, s: const Scene&, id: i64, time: f32, brush: Brush) -> const u8[:] {
    record(track,s,id,brush,[Knot { time,brush.projector.center }],0,-1,float3_0)
}

fn pin(track: Track&, s: const Scene&, id: i64, time: f32, brush: Brush,
       face: i64, weights: float3) -> const u8[:] {
    if face < 0 { return "invalid mark face"; }
    record(track,s,id,brush,[Knot { time,brush.projector.center }],0,face,weights)
}

fn stroke(track: Track&, s: const Scene&, id: i64, brush: Brush,
          path: const Knot[:], spacing: f32 = 0) -> const u8[:] {
    let size = min(brush.projector.size.x,brush.projector.size.y);
    let step = if spacing == 0 { size*0.35 } else { spacing };
    if path.len < 2 || !mesh_positive(step) || step > size*0.5 {
        return "stroke needs two points and spacing up to half its width";
    }
    record(track,s,id,brush,path,step,-1,float3_0)
}

// World-space contact at birth. Capture against the pose from that tick.
fn contact(track: Track&, s: const Scene&, touch: Touch, var brush: Brush) -> const u8[:] {
    if !(touch.intensity >= 0 && touch.intensity <= 1) { return "invalid contact intensity"; }
    brush.projector.receiver = touch.receiver;
    let p,error = decal::picked(s,brush.projector,touch.position,touch.normal,touch.up);
    if error != "" { return error; }
    brush.projector = p;
    brush.projector.opacity *= touch.intensity;
    stamp(track,s,touch.id,touch.time,brush)
}

// The rigid solver numbers static planes after the bodies and stores the
// normal pointing toward A. The caller chooses which side receives paint.
fn touch(state: const rigid::State&, index: i64, body: i64, receiver: i32,
         id: i64, up: float3, intensity: f32 = 1) -> Touch,const u8[:] {
    var hit = Touch { id,0,receiver,float3_0,float3_0,up,intensity };
    if !state.ready || index < 0 || index >= state.contacts.len {
        return hit,"invalid rigid contact";
    }
    let c .= state.contacts[index];
    hit.time = (state.tick as f32)/state.config.hz;
    hit.position = state.parts[c.a].now.position+c.ra;
    if body == c.a {
        hit.normal = -c.n.d;
    } else if body == c.b {
        hit.normal = c.n.d;
        if c.b < state.source.len { hit.position = state.parts[c.b].now.position+c.rb; }
        else {
            let plane = state.config.planes[c.b-state.source.len];
            hit.position += hit.normal*(plane.offset-dot(hit.position,hit.normal));
        }
    } else { return hit,"rigid body is outside contact"; }
    return hit,"";
}

fn first_after(track: const Track&, time: f32) -> i64 {
    var lo: i64 = 0;
    var hi = track.timeline.len;
    while lo < hi {
        let mid = lo+(hi-lo)/2;
        if track.samples[track.timeline[mid]].knot.time <= time { lo = mid+1; }
        else { hi = mid; }
    }
    lo
}

// Apply a complete layer transactionally. A freshly built scene may have
// no previous projectors. Edited projectors belong to the caller.
fn replace(s: Scene&, dst: Layer&, src: const Layer&) -> Report {
    for &entry in dst.active {
        let p .= entry.projector;
        let old = decal::find(s,p.receiver,p.id);
        if old >= 0 && s.decals[old] != p {
            return Report { error: "managed mark was edited", failed: entry.key };
        }
    }
    var prior: decal::Projector[>..] = [];
    prior.append(s.decals);
    for &entry in dst.active {
        let p .= entry.projector;
        decal::remove(s,p.receiver,p.id);
    }
    for i in src.active.len {
        let entry .= src.active[src.active.len-1-i];
        let error = decal::place(s,entry.projector);
        if error != "" {
            s.decals.clear();
            s.decals.append(prior);
            return Report { error: error, failed: entry.key };
        }
    }
    dst.active.clear();
    dst.active.append(src.active);
    dst.discarded.clear();
    dst.discarded.append(src.discarded);
    Report { active: dst.active.len, discarded: dst.discarded.len }
}

fn clear(s: Scene&, layer: Layer&) -> Report {
    let empty = Layer {};
    replace(s,layer,empty)
}

fn seek(s: Scene&, layer: Layer&, track: const Track&, time: f32, limit: i64 = 64) -> Report {
    if !is_finite(time) || time < 0 || limit < 0 || limit > 1024 {
        return Report { error: "invalid mark time or active limit" };
    }
    var next = Layer {};
    let end = first_after(track,time);
    for i in end {
        let j = track.timeline[end-1-i];
        let sample .= track.samples[j];
        let age = time-sample.knot.time;
        if age >= track.duration { break; }
        let event .= track.events[sample.event];
        let brush .= event.brush;
        var p = dab(brush.projector,sample.knot);
        let detail = weight(brush.detail,age);
        p.paint.color_mix *= weight(brush.color,age);
        p.paint.roughness_mix *= weight(brush.roughness,age);
        p.paint.normal_mix *= detail;
        p.paint.metallic_mix *= detail;
        p.paint.emission_mix *= detail;
        if !visible(p) { continue; }
        let key = Key { event.id,sample.ordinal };
        if next.active.len == limit { next.discarded.push(key); continue; }
        if sample.binding.face >= 0 {
            let error = follow(s,p,sample.binding);
            if error != "" { return Report { error: error, failed: key }; }
        }
        p.id = track.first_id+(j as i32);
        next.active.push(Active { key,sample.knot.time,p });
    }
    var report = replace(s,layer,next);
    if report.error == "" {
        report.future = track.samples.len-end;
        report.expired = end-report.active-report.discarded;
    }
    report
}
