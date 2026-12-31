// Keyed character poses from an editable JSON file. Each pose turns or
// moves named joints and can send a hand or foot to a point. Poses add to
// the rig's current motion, so a sheet also layers over a walk or gallop.
namespace poses;
import .rig;
import .body;
import .quad;
import .gait;
import .asset_json;
import .asset_buffers;
import .options;

// Flow passes through a pose without stopping unless the motion reverses.
enum Blend { Flow, Hold, Linear, Smooth, In, Out }
enum Kind { Turn, Move, Reach }
struct Key { time: f32, value: float3, weight: f32 = 1, blend: Blend = Blend.Flow }
struct Track { joint: i32, kind: Kind, first: i64, count: i64 }
root struct Sheet {
    tracks: Track[>..] = [],
    keys: Key[>..] = [],
    plant: i32[>..] = [],
    legs: i32[>..] = [], // joints whose limb bends forward at the knee
    joints: i64 = 0,
    length: f32 = 0, // seconds
    cyclic: bool = false,
    scale: f32 = 1, // metres per unit of move and reach, kept when reading
}

struct Diagnostic { message: const u8[:] = "", pose: i64 = -1, name: u8[..64] = [] }
struct Report {
    message: const u8[:] = "",
    joint: i32 = -1,   // hand or foot with the largest miss
    residual: f32 = 0, // its distance from the goal in metres
}

struct Entry { pose: i64, joint: i32, kind: Kind, value: float3, weight: f32 }
struct Stop { time: f32, blend: Blend, name: u8[..64], first: i64, count: i64 }

fn label(text: const u8[:]) -> u8[..64] {
    var out: u8[..64] = [];
    for ch in text[..min(text.len,64)] { out.push(ch); }
    out
}

fn find_joint(names: const u8[:][:], name: const u8[:]) -> i32 {
    for n,i in names { if n == name { return i as i32; } }
    -1
}

// ElbowL pairs with ElbowR. A joint without a partner mirrors onto itself.
fn partner(names: const u8[:][:], joint: i32) -> i32 {
    let name = names[joint];
    if name.len < 2 { return joint; }
    let side = name[name.len-1];
    if side != 'L' && side != 'R' { return joint; }
    let other: u8 = if side == 'L' { 'R' } else { 'L' };
    for n,i in names {
        if n.len == name.len && n[n.len-1] == other && n[..n.len-1] == name[..name.len-1] { return i as i32; }
    }
    joint
}

fn read_blend(text: const u8[:]) -> Blend, bool {
    if text == "flow" { return Blend.Flow,true; }
    if text == "hold" { return Blend.Hold,true; }
    if text == "linear" { return Blend.Linear,true; }
    if text == "smooth" { return Blend.Smooth,true; }
    if text == "in" { return Blend.In,true; }
    if text == "out" { return Blend.Out,true; }
    return Blend.Flow,false;
}

fn read_vector(n: json::Node?) -> float3, bool {
    guard n else { return float3_0,false; }
    if asset::array_len(n) != 3 { return float3_0,false; }
    var out: f32[3] = [0,0,0];
    var c = n.first;
    for i in 3 {
        let x,ok = json::as_f64(c);
        if !ok || !(abs(x) <= 1e6) { return float3_0,false; }
        out[i] = x as f32;
        guard c else { return float3_0,false; }
        c .= c.next;
    }
    return v(out[0],out[1],out[2]),true;
}

fn known(key: const u8[:], allowed: const u8[:][:]) -> bool {
    for a in allowed { if a == key { return true; } }
    false
}

// The last entry for a joint in one pose wins, so a copy can be adjusted.
fn put(entries: Entry[>..]&, first: i64, e: Entry) {
    for i in first..entries.len {
        if entries[i].joint == e.joint && entries[i].kind == e.kind {
            entries[i] = e;
            return;
        }
    }
    entries.push(e);
}

fn read_group(entries: Entry[>..]&, first: i64, pose: i64, group: json::Node?, kind: Kind,
              names: const u8[:][:]) -> Diagnostic {
    guard group else { return Diagnostic {}; }
    if !is_object(group) { return Diagnostic { "turn, move and reach map joint names to [x, y, z]",pose }; }
    var c = group.first;
    while c {
        let joint = find_joint(names,c.key);
        if joint < 0 { return Diagnostic { "unknown joint",pose,label(c.key) }; }
        let value,ok = read_vector(c);
        let released = kind == Kind.Reach && is_null(c);
        if !ok && !released { return Diagnostic { "expected three finite numbers",pose,label(c.key) }; }
        put(entries,first,Entry { pose,joint,kind,value,if released { 0.0 } else { 1.0 } });
        c .= c.next;
    }
    Diagnostic {}
}

fn is_object(n: json::Node?) -> bool {
    guard n else { return false; }
    match n.val { Obj o => true, _ => false }
}

fn is_null(n: json::Node?) -> bool {
    guard n else { return false; }
    match n.val { Null => true, _ => false }
}

// Read a sheet for a skeleton whose joints have these names, in order.
// An error leaves the previous sheet in place.
fn read(out: Sheet&, text: const u8[:], names: const u8[:][:]) -> Diagnostic {
    var doc: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let root = asset::gltf_json(text,doc,decoded,false);
    guard root else { return Diagnostic { "a pose sheet must be one valid JSON object" }; }
    var c = root.first;
    while c {
        if !known(c.key,["version","fps","length","loop","plant","poses"]) {
            return Diagnostic { "unknown sheet field",-1,label(c.key) };
        }
        c .= c.next;
    }
    let version,numbered = json::as_i64(json::member(root,"version"));
    if !numbered || version != 1 { return Diagnostic { "expected \"version\": 1" }; }
    var fps: f64 = 30;
    if json::member(root,"fps") {
        let rate,ok = json::as_f64(json::member(root,"fps"));
        if !ok || !(rate > 0 && rate <= 1000) { return Diagnostic { "fps must be in (0, 1000]" }; }
        fps = rate;
    }
    var cyclic = false;
    if json::member(root,"loop") {
        let on,ok = json::as_bool(json::member(root,"loop"));
        if !ok { return Diagnostic { "loop must be true or false" }; }
        cyclic = on;
    }
    var next = Sheet { cyclic:cyclic };
    let held = json::member(root,"plant");
    if held && asset::array_len(held) < 0 { return Diagnostic { "plant must list hand or foot joints" }; }
    c .= asset::array_first(held);
    while c {
        let name,ok = json::as_string(c);
        let joint = if ok { find_joint(names,name) } else { -1 };
        if joint < 0 { return Diagnostic { "unknown joint in plant",-1,label(name) }; }
        for other in next.plant { if other == joint { return Diagnostic { "duplicate joint in plant",-1,label(name) }; } }
        next.plant.push(joint);
        c .= c.next;
    }

    var stops: Stop[>..] = [];
    var entries: Entry[>..] = [];
    c .= asset::array_first(json::member(root,"poses"));
    if !c { return Diagnostic { "poses must list at least one pose" }; }
    while c {
        let id = stops.len;
        if !is_object(c) { return Diagnostic { "each pose must be an object",id }; }
        var field = c.first;
        while field {
            if !known(field.key,["at","name","note","blend","copy","mirror","turn","move","reach"]) {
                return Diagnostic { "unknown pose field",id,label(field.key) };
            }
            field .= field.next;
        }
        let at,timed = json::as_f64(json::member(c,"at"));
        if !timed || !(at >= 0 && at <= 1e6) { return Diagnostic { "give each pose a frame number in at",id }; }
        let time = (at/fps) as f32;
        if id > 0 && time <= stops[id-1].time { return Diagnostic { "poses need increasing frame numbers",id }; }
        var blend = Blend.Flow;
        if json::member(c,"blend") {
            let word,ok = json::as_string(json::member(c,"blend"));
            let kind,valid = read_blend(word);
            if !ok || !valid { return Diagnostic { "blend must be flow, hold, linear, smooth, in or out",id,label(word) }; }
            blend = kind;
        }
        let first = entries.len;
        for flip in [false,true] {
            let source = json::member(c,if flip { "mirror" } else { "copy" });
            if !source { continue; }
            let word,ok = json::as_string(source);
            var from = -1;
            for i in id { if ok && word.len > 0 && stops[i].name[..] == word { from = i; } }
            if from < 0 { return Diagnostic { "copy and mirror need the name of an earlier pose",id,label(word) }; }
            let span = stops[from];
            for i in span.count {
                var e = entries[span.first+i];
                e.pose = id;
                if flip {
                    e.joint = partner(names,e.joint);
                    // Reflect across the plane between the left and right side.
                    if e.kind == Kind.Turn { e.value = v(e.value.x,-e.value.y,-e.value.z); }
                    else { e.value.x = -e.value.x; }
                }
                put(entries,first,e);
            }
        }
        var problem = read_group(entries,first,id,json::member(c,"turn"),Kind.Turn,names);
        if problem.message.len == 0 { problem = read_group(entries,first,id,json::member(c,"move"),Kind.Move,names); }
        if problem.message.len == 0 { problem = read_group(entries,first,id,json::member(c,"reach"),Kind.Reach,names); }
        if problem.message.len > 0 { return problem; }
        let title,_ = json::as_string(json::member(c,"name"));
        stops.push(Stop { time,blend,label(title),first,entries.len-first });
        c .= c.next;
    }

    next.length = stops[stops.len-1].time;
    if json::member(root,"length") {
        let frames,ok = json::as_f64(json::member(root,"length"));
        let end = (frames/fps) as f32;
        if !ok || !(end >= next.length) { return Diagnostic { "length must reach the last pose" }; }
        next.length = end;
    }
    if cyclic && next.length <= 0 { return Diagnostic { "a loop needs a length" }; }
    for joint in names.len {
        for kind in [Kind.Turn,Kind.Move,Kind.Reach] {
            let first = next.keys.len;
            for e in entries {
                if e.joint != joint || e.kind != kind { continue; }
                next.keys.push(Key { stops[e.pose].time,e.value,e.weight,stops[e.pose].blend });
            }
            if next.keys.len == first { continue; }
            // The first pose starts every joint it leaves out at rest.
            if next.keys[first].time != stops[0].time {
                next.keys.push(Key { 0,float3_0 });
                var i = next.keys.len-1;
                while i > first { next.keys[i] = next.keys[i-1]; i -= 1; }
                next.keys[first] = Key { stops[0].time,float3_0,if kind == Kind.Reach { 0.0 } else { 1.0 },stops[0].blend };
            }
            if kind == Kind.Reach { carry_goals(next.keys[first..]); }
            let a = next.keys[first];
            let b = next.keys[next.keys.len-1];
            // Drop the repeated end of a loop, or keep going into the start.
            if cyclic && next.keys.len > first+1 && a.time == 0 && b.time == next.length {
                if a.value != b.value || a.weight != b.weight {
                    return Diagnostic { "the first and last pose of a loop must match",stops.len-1,label(names[joint]) };
                }
                next.keys.pop();
            }
            next.tracks.push(Track { joint as i32,kind,first,next.keys.len-first });
        }
    }
    next.joints = names.len;
    for name,i in names {
        var leg = false;
        for prefix in ["Foot","Toe","Ankle"] {
            if name.len >= prefix.len && name[..prefix.len] == prefix { leg = true; }
        }
        for joint in next.plant { if joint == i { leg = true; } }
        if leg { next.legs.push(i as i32); }
    }
    out.tracks.clear();
    out.tracks.append(next.tracks);
    out.keys.clear();
    out.keys.append(next.keys);
    out.plant.clear();
    out.plant.append(next.plant);
    out.legs.clear();
    out.legs.append(next.legs);
    out.joints = next.joints;
    out.length = next.length;
    out.cyclic = next.cyclic;
    Diagnostic {}
}

// A released goal keeps the position it is leaving or approaching.
fn carry_goals(keys: Key[:]) {
    for i in keys.len {
        if keys[i].weight > 0 { continue; }
        var found = false;
        for j in i { if keys[j].weight > 0 { keys[i].value = keys[j].value; found = true; } }
        for j in i+1..keys.len {
            if !found && keys[j].weight > 0 { keys[i].value = keys[j].value; found = true; }
        }
    }
}

fn load(out: Sheet&, path: const u8[:], names: const u8[:][:]) -> Diagnostic {
    var text: u8[>..] = [];
    if !read_file(path,text) { return Diagnostic { "unable to read pose sheet" }; }
    read(out,text,names)
}

// The name of one pose, or nothing when the text has no such pose.
fn title(text: const u8[:], pose: i64) -> u8[..64] {
    var doc: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let root = asset::gltf_json(text,doc,decoded,false);
    guard root else { return []; }
    var c = asset::array_first(json::member(root,"poses"));
    for i in pose { if c { c .= c.next; } }
    guard c else { return []; }
    let name,ok = json::as_string(json::member(c,"name"));
    if ok { label(name) } else { [] }
}

// Load a sheet or stop the film with the pose and joint to correct.
fn open(out: Sheet&, path: const u8[:], names: const u8[:][:]) {
    let d = load(out,path,names);
    if d.message.len == 0 { return; }
    var text: u8[>..] = [];
    text.append(path);
    if d.pose >= 0 {
        text.append(str(" pose ",d.pose));
        var source: u8[>..] = [];
        if read_file(path,source) {
            let name = title(source,d.pose);
            if name.len > 0 { text.append(str(" (",name[..],")")); }
        }
    }
    text.append(": ");
    text.append(d.message);
    if d.name.len > 0 { text.append(str(" \"",d.name[..],"\"")); }
    if d.message[..min(d.message.len,13)] == "unknown joint" {
        text.append(". Joints:");
        for name in names { text.append(" "); text.append(name); }
    }
    fail(text);
}

// Zero at the ends and where the motion turns around. The weighted
// harmonic mean elsewhere never overshoots a pose.
fn slope(h0: f32, s0: f32, h1: f32, s1: f32) -> f32 {
    if s0*s1 <= 0 { return 0; }
    let a = 2*h1+h0;
    let b = h1+2*h0;
    (a+b)/(a/s0+b/s1)
}

// Neighbours wrap around a loop and carry its period in their time.
fn key_at(sheet: const Sheet&, track: Track, i: i64) -> Key, bool {
    if i >= 0 && i < track.count { return sheet.keys[track.first+i],true; }
    if !sheet.cyclic { return Key { 0,float3_0 },false; }
    var key = sheet.keys[track.first+(i+track.count)%track.count];
    key.time += if i < 0 { -sheet.length } else { sheet.length };
    return key,true;
}

fn tangent(sheet: const Sheet&, track: Track, i: i64) -> float3 {
    let a,before = key_at(sheet,track,i-1);
    let b,here = key_at(sheet,track,i);
    let c,after = key_at(sheet,track,i+1);
    if !before || !after || a.blend != Blend.Flow || b.blend != Blend.Flow { return float3_0; }
    let h0 = b.time-a.time;
    let h1 = c.time-b.time;
    let s0 = (b.value-a.value)/h0;
    let s1 = (c.value-b.value)/h1;
    v(slope(h0,s0.x,h1,s1.x),slope(h0,s0.y,h1,s1.y),slope(h0,s0.z,h1,s1.z))
}

fn shaped(t: f32, blend: Blend) -> f32 {
    match blend {
        Hold => ease(t,Ease.Hold),
        Linear => t,
        In => ease(t,Ease.In),
        Out => ease(t,Ease.Out),
        _ => ease(t,Ease.Smooth),
    }
}

fn at_time(sheet: const Sheet&, track: Track, time: f32) -> float3, f32 {
    var t = time;
    if sheet.cyclic {
        t = time-sheet.length*floor(time/sheet.length);
        if t >= sheet.length { t = 0; }
    }
    let first = sheet.keys[track.first];
    if track.count == 1 { return first.value,first.weight; }
    var i = -1;
    for k in track.count { if sheet.keys[track.first+k].time <= t { i = k; } }
    let a,early = key_at(sheet,track,i);
    if !early { return first.value,first.weight; }
    let b,late = key_at(sheet,track,i+1);
    if !late { return a.value,a.weight; }
    let h = b.time-a.time;
    let u = clamp((t-a.time)/h,0,1);
    let w = lerp(a.weight,b.weight,shaped(u,a.blend));
    if a.blend != Blend.Flow { return lerp(a.value,b.value,shaped(u,a.blend)),w; }
    // Hermite segment between monotone tangents.
    let m0 = tangent(sheet,track,if i < 0 { i+track.count } else { i })*h;
    let m1 = tangent(sheet,track,(i+1)%track.count)*h;
    let u2 = u*u;
    let u3 = u2*u;
    return a.value*(2*u3-3*u2+1)+m0*(u3-2*u2+u)+b.value*(3*u2-2*u3)+m1*(u3-u2),w;
}

// Degrees about the joint's own X, then Y, then Z axis at rest.
fn turned(degrees: float3) -> floatq {
    let r = degrees*(PI/180) as f32;
    normalize(mul(spin(v(0,0,1),r.z),mul(spin(v(0,1,0),r.y),spin(v(1,0,0),r.x))))
}

struct Tip { joint: i32, planted: bool, place: rig::Pose, goal: float3 = float3_0, weight: f32 = 0, floor: f32 = 0 }

fn layer(s: rig::Skeleton&, sheet: const Sheet&, time: f32, tips: Tip[>..]&) -> const u8[:] {
    if sheet.joints != s.joints.len || !is_finite(time) || !mesh_positive(sheet.scale) {
        return "expected a sheet for this skeleton, a finite time and a positive scale";
    }
    rig::evaluate(s);
    for joint in sheet.plant { 
        let place = s.joints[joint].world;
        tips.push(Tip { joint:joint,planted:true,place:place,floor:place.translation.y });
    }
    for track in sheet.tracks {
        let value,weight = at_time(sheet,track,time);
        let joint = track.joint;
        if track.kind == Kind.Move {
            // Moving a planted foot shifts its spot in world axes. Other
            // joints move in the rest frame of their parent.
            var held = false;
            for &tip in tips {
                if tip.planted && tip.joint == joint { tip.place.translation += value*sheet.scale; held = true; }
            }
            if !held { s.joints[joint].delta.translation += value*sheet.scale; }
        } else if track.kind == Kind.Turn {
            let turn = turned(value);
            s.joints[joint].delta.rotation = normalize(mul(s.joints[joint].delta.rotation,turn));
            // A planted foot keeps its spot and still accepts its own turn.
            for &tip in tips {
                if tip.joint == joint { tip.place.rotation = normalize(mul(tip.place.rotation,turn)); }
            }
        } else {
            var found = false;
            for &tip in tips {
                if tip.joint == joint { tip.goal = value*sheet.scale; tip.weight = weight; found = true; }
            }
            if !found { tips.push(Tip { joint,false,rig::Pose {},value*sheet.scale,weight }); }
        }
    }
    rig::evaluate(s);
    ""
}

fn target(s: const rig::Skeleton&, tip: Tip) -> rig::Pose {
    let from = if tip.planted { tip.place } else { s.joints[tip.joint].world };
    rig::Pose { lerp(from.translation,tip.goal,tip.weight),from.rotation }
}

fn measure(out: Report&, s: const rig::Skeleton&, joint: i32, goal: float3) {
    let miss = distance(s.joints[joint].world.translation,goal);
    if miss > out.residual { out.residual = miss; out.joint = joint; }
}

// Bend the two links above the tip toward the goal. The limb keeps the
// side it already bends to. A straight knee points forward and a little up,
// a straight elbow down and back, relative to the parent joint.
fn two_links(s: rig::Skeleton&, tip: Tip, place: rig::Pose, leg: bool) -> const u8[:] {
    let mid = s.joints[tip.joint].parent;
    let base = if mid < 0 { -1 } else { s.joints[mid].parent };
    if base < 0 { return "a reaching or planted joint needs two links above it"; }
    let a = s.joints[base].world.translation;
    let b = s.joints[mid].world.translation-a;
    let c = s.joints[tip.joint].world.translation-a;
    let size = length(b)+length(c-b);
    if !(size > 0) { return "a reaching or planted joint needs two links with length"; }
    let along = mesh_unit(c,v(0,-1,0));
    let side = (b-along*dot(b,along))/size;
    let parent = s.joints[base].parent;
    let frame = if parent < 0 { floatq_identity } else { s.joints[parent].real };
    let hint = rotate(frame,if leg { v(0,0.3,1) } else { v(0,-1,-0.5) });
    let pole = a+(side+hint*0.02)*(50*size);
    // A body::build limb gets true hinges. Other rigs swing both links.
    let wrist = s.joints[tip.joint].delta;
    let hit = body::reach(s,tip.joint,place.translation,pole,place.rotation,
                          body::Flex { max_angle:2.9,reverse:!leg });
    if hit.message.len > 0 { rig::reach(s,tip.joint,place.translation,pole); }
    if tip.planted { rig::orient(s,tip.joint,place.rotation); }
    else {
        s.joints[tip.joint].delta = wrist;
        rig::evaluate(s);
    }
    ""
}

// Add the sheet to the current pose at a time in seconds. Call rig::reset
// first for a clip made only from the sheet. Planted joints return to where
// they stood before the sheet moved the body, plus their own move.
fn apply(s: rig::Skeleton&, sheet: const Sheet&, time: f32) -> Report {
    var tips: Tip[>..] = [];
    var out = Report { layer(s,sheet,time,tips) };
    if out.message.len > 0 { return out; }
    for tip in tips {
        if !tip.planted && tip.weight == 0 { continue; }
        let place = target(s,tip);
        var leg = false;
        for joint in sheet.legs { if joint == tip.joint { leg = true; } }
        out.message = two_links(s,tip,place,leg);
        if out.message.len > 0 { out.joint = tip.joint; return out; }
        measure(out,s,tip.joint,place.translation);
    }
    out
}

// Fold the wrist or hock further as the elbow or stifle nears its stop.
// Shallow bends keep the standing proportions.
fn compact(s: const rig::Skeleton&, ids: quad::Ids, shape: const quad::Shape&, i: i64, goal: float3) -> f32 {
    let leg = if i < 2 { shape.fore } else { shape.hind };
    let _,stop = quad::flex_limits(leg,leg.ratio);
    let span = goal-s.joints[ids.legs[i].root].world.translation;
    let flex,_ = quad::angles(leg,length_sq(double3 { span.x,span.y,span.z }));
    let fold = ease(ramp(flex,(stop-0.7) as f32,(stop-0.05) as f32),Ease.Smooth);
    // Equal bends fold a leg shortest. Beyond that the ankle stops first.
    gait::folded(leg,fold,max(1,leg.ratio)).ratio
}

// A foreleg that carries weight keeps its wrist in line with the forearm,
// and the elbow does the folding. This puts the elbow near the ground and the
// paw far in front in a bow. A lifted paw may hang from a bent wrist.
fn loaded(s: const rig::Skeleton&, ids: quad::Ids, shape: const quad::Shape&, i: i64, goal: float3, lift: f32) -> f32 {
    var leg = shape.fore;
    let hang = compact(s,ids,shape,i,goal);
    let free = ease(ramp(lift,0,0.15*leg.height),Ease.Smooth);
    if leg.min_ankle > 0 || free == 1 { return hang; }
    let span = goal-s.joints[ids.legs[i].root].world.translation;
    let far = length_sq(double3 { span.x,span.y,span.z });
    let down: f64 = leg.height-leg.sole;
    let rest,_ = quad::angles(leg,down*down+(leg.advance as f64)*leg.advance);
    let flex,_ = quad::angles(leg,far);
    // Straighten as the elbow folds or as the paw reaches ahead.
    let nose = rotate(s.joints[ids.chest].world.rotation,v(0,0,1));
    let ahead = mesh_unit(v(nose.x,0,nose.z),v(0,0,1));
    let lean = trig::atan2(dot(span,ahead),max(-span.y,0.0))-trig::atan2(leg.advance,down as f32);
    let hold = (1-ease(ramp(flex,rest+0.05,rest+0.6),Ease.Smooth))*(1-ease(ramp(lean,0.08,0.7),Ease.Smooth));
    var ratio = leg.ratio*hold;
    // A paw too close to the shoulder needs some bend at the wrist.
    var hi = max(ratio,hang);
    if !within(leg,ratio,far) && within(leg,hi,far) {
        for step in 24 {
            let mid = (ratio+hi)*0.5;
            if within(leg,mid,far) { hi = mid; } else { ratio = mid; }
        }
        ratio = hi;
    }
    lerp(ratio,hang,free)
}

// Whether a leg with this wrist ratio can fold as short as the distance.
fn within(var leg: quad::Leg, ratio: f32, far: f64) -> bool {
    leg.ratio = ratio;
    let _,stop = quad::flex_limits(leg,ratio);
    let y,z = quad::offset(leg,stop);
    y*y+z*z <= far
}

// The same for a dog, cat or horse. Paws and hooves use the leg solver.
// After a gait, pass the ratio of gait::swing_leg for each of the four legs.
fn apply_quad(s: rig::Skeleton&, ids: quad::Ids, shape: quad::Shape, sheet: const Sheet&, time: f32,
              ratios: const f32[:] = []) -> Report {
    if ratios.len != 0 && ratios.len != 4 { return Report { "expected one ankle ratio per leg" }; }
    var tips: Tip[>..] = [];
    var out = Report { layer(s,sheet,time,tips) };
    if out.message.len > 0 { return out; }
    for tip in tips {
        if !tip.planted && tip.weight == 0 { continue; }
        let place = target(s,tip);
        var leg = -1;
        for limb,i in ids.legs { if limb.foot == tip.joint { leg = i; } }
        if leg < 0 { return Report { "only the four feet can reach or stay planted",tip.joint }; }
        let ratio = if ratios.len > 0 { ratios[leg] }
                    else if leg < 2 && tip.planted { loaded(s,ids,shape,leg,place.translation,place.translation.y-tip.floor) }
                    else { compact(s,ids,shape,leg,place.translation) };
        let hit = quad::plant_coupled(s,ids,shape,leg,place.translation,place.rotation,ratio);
        if hit.message.len > 0 { return Report { hit.message,tip.joint }; }
        measure(out,s,tip.joint,place.translation);
    }
    out
}
