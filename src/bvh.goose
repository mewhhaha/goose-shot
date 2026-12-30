// Biovision Hierarchy motion capture. Parse into scratch storage, then
// publish an editable Goose skeleton and an independently reusable clip.
namespace bvh;
import .action;
import os;

enum Channel { Xposition, Yposition, Zposition, Xrotation, Yrotation, Zrotation }
struct Joint {
    parent: i32,
    name: u8[..192] = [],
    offset: float3 = float3_0,
    channels: Channel[..6] = [],
    end_site: bool = false,
}
struct Space {
    scale: f32 = 1.0,
    rotation: floatq = floatq_identity,
    mirror_x: bool = false,
}
root struct Take {
    joints: Joint[>..] = [],
    frames: i64 = 0,
    frame_time: f64 = 0,
    last_time: f64 = 0,
}
struct Diagnostic { message: const u8[:] = "", line: i64 = 0, column: i64 = 0 }
struct Cursor {
    at: i64 = 0, row: i64 = 1, start: i64 = 0,
    line: i64 = 1, column: i64 = 1,
}

fn error(c: Cursor, message: const u8[:]) -> Diagnostic {
    Diagnostic { message,c.line,c.column }
}

fn word(text: const u8[:], c: Cursor&) -> const u8[:] {
    while c.at < text.len && is_space(text[c.at]) {
        if text[c.at] == '\n' || (text[c.at] == '\r' &&
           (c.at+1 == text.len || text[c.at+1] != '\n')) {
            c.row++;
            c.start = c.at+1;
        }
        c.at++;
    }
    let first = c.at;
    c.line = c.row;
    c.column = first-c.start+1;
    while c.at < text.len && !is_space(text[c.at]) {
        if text[c.at] == '{' || text[c.at] == '}' {
            if c.at == first { c.at++; }
            break;
        }
        c.at++;
    }
    text[first..c.at]
}

fn label(text: const u8[:], c: Cursor&, name: const u8[:]) -> bool {
    let field = word(text,c);
    let end = name.len;
    if field == name {
        let suffix = word(text,c);
        if suffix.len == 0 || suffix[0] != ':' { return false; }
        c.at -= suffix.len-1;
        return true;
    }
    if field.len <= end || field[end] != ':' || field[..end] != name { return false; }
    // Leave the value for the next word, including in "Frames:120".
    c.at -= field.len-end-1;
    true
}

fn channel(name: const u8[:]) -> Channel, bool {
    if name == "Xposition" { return Channel.Xposition,true; }
    if name == "Yposition" { return Channel.Yposition,true; }
    if name == "Zposition" { return Channel.Zposition,true; }
    if name == "Xrotation" { return Channel.Xrotation,true; }
    if name == "Yrotation" { return Channel.Yrotation,true; }
    if name == "Zrotation" { return Channel.Zrotation,true; }
    return Channel.Xposition,false;
}

fn moving(ch: Channel) -> bool {
    ch == Channel.Xposition || ch == Channel.Yposition || ch == Channel.Zposition
}

fn axis(ch: Channel) -> float3 {
    if ch == Channel.Xposition || ch == Channel.Xrotation { return v(1,0,0); }
    if ch == Channel.Yposition || ch == Channel.Yrotation { return v(0,1,0); }
    v(0,0,1)
}

// The same signed basis change applies to offsets, translations and
// rotations at every depth. Quaternion vector components are axial.
fn convert(p: float3, space: Space) -> float3 {
    let local = if space.mirror_x { v(-p.x,p.y,p.z) } else { p };
    rotate(space.rotation,local)
}

fn orient(q: floatq, space: Space) -> floatq {
    let local = if space.mirror_x { floatq { q.x,-q.y,-q.z,q.w } } else { q };
    normalize(mul(mul(space.rotation,local),conjugate(space.rotation)))
}

fn hierarchy(joints: Joint[>..]&, text: const u8[:], c: Cursor&, space: Space) -> Diagnostic {
    if word(text,c) != "HIERARCHY" { return error(c,"expected HIERARCHY"); }
    // Ascend via parent indices so the guest stack never depends on file depth.
    var parent: i32 = -1;
    while true {
        let kind = word(text,c);
        if kind == "}" && parent >= 0 {
            parent = joints[parent].parent;
            if parent == -1 { break; }
            continue;
        }
        if (parent == -1 && kind != "ROOT") ||
           (parent >= 0 && kind != "JOINT" && kind != "End") {
            return error(c,"expected root, child joint, End Site or closing brace");
        }
        if joints.len >= 65536 { return error(c,"too many BVH joints"); }
        var joint = Joint { parent:parent,end_site:kind == "End" };
        let name = word(text,c);
        if joint.end_site {
            if name != "Site" { return error(c,"expected End Site"); }
            joint.name.append("End Site");
        } else {
            if name.len == 0 || name.len > 192 || name == "{" || name == "}" {
                return error(c,"expected a joint name of 1 to 192 bytes");
            }
            joint.name.append(name);
        }
        if word(text,c) != "{" || word(text,c) != "OFFSET" {
            return error(c,"expected opening brace and OFFSET");
        }
        var xyz: f32[3] = [0;3];
        for i in 3 {
            let number,valid = parse_flt(word(text,c));
            let scaled = number*space.scale;
            if !valid || !(abs(scaled) <= 1e28) { return error(c,"invalid BVH offset"); }
            xyz[i] = scaled as f32;
        }
        joint.offset = convert(v(xyz[0],xyz[1],xyz[2]),space);
        if joint.end_site {
            if word(text,c) != "}" { return error(c,"expected closing brace after End Site"); }
            joints.push(joint);
            continue;
        }
        if word(text,c) != "CHANNELS" { return error(c,"expected CHANNELS"); }
        let count,ok = parse_int(word(text,c));
        if !ok || count < 0 || count > 6 { return error(c,"expected zero to six channels"); }
        for i in count {
            let ch,valid = channel(word(text,c));
            if !valid { return error(c,"unknown BVH channel"); }
            for previous in joint.channels {
                if previous == ch { return error(c,"duplicate BVH channel"); }
            }
            joint.channels.push(ch);
        }
        parent = joints.len as i32;
        joints.push(joint);
    }
    Diagnostic {}
}

fn parse(take: Take&, skeleton: rig::Skeleton&, clip: action::Clip&, text: const u8[:],
         var space: Space = Space {}) -> Diagnostic {
    if !mesh_positive(space.scale) || !mesh_positive(length_sq(space.rotation)) {
        return Diagnostic { "expected a positive scale and valid basis rotation" };
    }
    space.rotation = normalize(space.rotation);
    var c = Cursor {};
    var joints: Joint[>..] = [];
    let problem = hierarchy(joints,text,c,space);
    if problem.message.len != 0 { return problem; }
    if word(text,c) != "MOTION" || !label(text,c,"Frames") { return error(c,"expected MOTION and Frames"); }
    let frames,ok = parse_int(word(text,c));
    if !ok || frames <= 0 { return error(c,"invalid BVH frame count"); }
    if word(text,c) != "Frame" || !label(text,c,"Time") { return error(c,"expected Frame Time"); }
    let step,valid = parse_flt(word(text,c));
    let last = (frames-1)*step;
    if !valid || !mesh_positive(step as f32) || !is_finite(last as f32) {
        return error(c,"invalid BVH frame time");
    }
    var tracks: action::Track[>..] = [];
    var width = 0;
    for &joint,id in joints {
        if joint.channels.len == 0 { continue; }
        var position = false;
        var rotation = false;
        for ch in joint.channels {
            if moving(ch) { position = true; } else { rotation = true; }
        }
        let target = if position && rotation { action::Channel.Pose }
                     else if position { action::Channel.Translation }
                     else { action::Channel.Rotation };
        if frames > (256*1024*1024)/(40*(tracks.len+1)) { return error(c,"BVH take exceeds motion key budget"); }
        width += joint.channels.len;
        tracks.push(action::Track { id as i32,target,tracks.len*frames,frames });
    }
    if width == 0 { return error(c,"no motion channels"); }
    // Every declared channel sample needs at least one source byte.
    // Avoid allocating a large key buffer for a truncated header.
    if frames*width > text.len-c.at {
        // Report the missing data at EOF, even on this early exit.
        while word(text,c).len > 0 {}
        return error(c,"truncated BVH frame data");
    }
    var keys: Key<rig::Pose>[>..] = [];
    let initial = Key<rig::Pose> { 0,rig::Pose {},Ease.Linear };
    keys.resize(frames*tracks.len,initial);
    var previous = c.line;
    for frame in frames {
        let time = (frame*step) as f32;
        if frame > 0 && time <= keys[frame-1].time {
            return error(c,"BVH frame times collapse in single precision");
        }
        var row = 0;
        for track in tracks {
            var local = rig::Pose {};
            for ch in joints[track.joint].channels {
                let field = word(text,c);
                if field.len == 0 || (row > 0 && c.line != row) {
                    return error(c,"truncated BVH frame");
                }
                if c.line == previous { return error(c,"unexpected data before next BVH frame"); }
                row = c.line;
                let value,number = parse_flt(field);
                if !number || !is_finite(value) { return error(c,"invalid BVH channel value"); }
                let unit = axis(ch);
                if moving(ch) {
                    let scaled = value*space.scale;
                    if abs(scaled) > 1e28 { return error(c,"BVH translation out of range"); }
                    local.translation += rotate(local.rotation,unit*(scaled as f32));
                } else {
                    if abs(value) > 1e9 { return error(c,"BVH rotation out of range"); }
                    let degrees = value - 360.0*floor(value/360.0+0.5);
                    let angle = (degrees*0.017453292519943295) as f32;
                    local.rotation = mul(local.rotation,spin(unit,angle));
                }
            }
            let pose = rig::Pose { convert(local.translation,space),orient(local.rotation,space) };
            keys[track.first+frame] = Key<rig::Pose> { time,pose,Ease.Linear };
        }
        previous = row;
    }
    if word(text,c).len > 0 { return error(c,"unexpected data after final BVH frame"); }

    take.joints.clear();
    take.joints.append(joints);
    take.frames = frames;
    take.frame_time = step;
    take.last_time = last;
    skeleton.joints.clear();
    for &joint in joints { rig::joint(skeleton,joint.parent,joint.offset); }
    clip.tracks.clear();
    clip.keys.clear();
    clip.tracks.append(tracks);
    clip.keys.append(keys);
    clip.joints = joints.len;
    clip.duration = last as f32;
    Diagnostic {}
}

fn load(take: Take&, skeleton: rig::Skeleton&, clip: action::Clip&, path: const u8[:],
        space: Space = Space {}) -> Diagnostic {
    var text: u8[>..] = [];
    if !read_file(path,text) { return Diagnostic { "unable to read motion capture file" }; }
    parse(take,skeleton,clip,text[..],space)
}
