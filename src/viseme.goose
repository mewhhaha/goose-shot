// Reusable timed mouth shapes. A character resolves the cue vocabulary
// once, then searches only the envelopes near the requested time.
namespace viseme;
import .rig;
import os;

struct Diagnostic { message: const u8[:] = "", line: i64 = 0, column: i64 = 0 }
struct Cue {
    start: f32, end: f32, name: u8[..96], strength: f32,
    line: i64, column: i64, required: bool,
}
root struct Track { cues: Cue[>..] = [] }

struct Rule {
    cue: u8[..96],
    target: u8[..96] = [],
    gain: f32 = 1.0,
    jaw: f32 = 0.0,
}
struct Timing {
    lead: f32 = 0.0,
    transition: f32 = 0.04,
    release: f32 = 0.06,
}
struct Channel { index: i64, gain: f32 }
struct Segment {
    start: f32, end: f32, strength: f32, jaw: f32,
    first: i64, count: i64,
}
root struct Performance {
    segments: Segment[>..] = [],
    channels: Channel[>..] = [],
    controlled: i64[>..] = [],
    width: i64 = 0,
}

fn field(text: const u8[:], at: i64&) -> const u8[:], i64 {
    while at < text.len && is_space(text[at]) { at++; }
    let start = at;
    while at < text.len && text[at] != '#' && !is_space(text[at]) { at++; }
    return text[start..at],start+1;
}

fn parse(track: Track&, text: const u8[:]) -> Diagnostic {
    var cues: Cue[>..] = [];
    var line = 0;
    var previous_end: f64 = 0;
    var at = 0;
    while at < text.len {
        line++;
        let start = at;
        while at < text.len && text[at] != '\n' { at++; }
        let row = text[start..at];
        if at < text.len { at++; }
        var cursor = 0;
        let a,ca = field(row,cursor);
        if a.len == 0 { continue; }
        let b,cb = field(row,cursor);
        let tag,ct = field(row,cursor);
        let amount,cs = field(row,cursor);
        let extra,ce = field(row,cursor);
        let lo,ok_a = parse_flt(a);
        let hi,ok_b = parse_flt(b);
        let from = lo as f32;
        let to = hi as f32;
        // Check the source times before rounding to playback precision.
        if !ok_a || !is_finite(from) || lo < previous_end {
            return Diagnostic { "expected a nonnegative start after the previous cue",line,ca };
        }
        if !ok_b || !is_finite(to) || to <= from {
            return Diagnostic { "expected an end time after the cue start",line,cb };
        }
        let optional = tag.len > 0 && tag[0] == '?';
        let name = if optional { tag[1..] } else { tag };
        if name.len == 0 || name.len > 96 {
            return Diagnostic { "expected a cue name of 1 to 96 bytes",line,ct };
        }
        var strength: f32 = 1.0;
        if amount.len > 0 {
            let value,ok = parse_flt(amount);
            if !ok || !(value >= 0.0 && value <= 1.0) {
                return Diagnostic { "expected cue strength in [0,1]",line,cs };
            }
            strength = value as f32;
        }
        if extra.len > 0 { return Diagnostic { "unexpected cue field",line,ce }; }
        var cue = Cue { from,to,[],strength,line,ct,!optional };
        cue.name.append(name);
        cues.push(cue);
        previous_end = hi;
    }
    track.cues.clear();
    track.cues.append(cues);
    Diagnostic {}
}

fn load(track: Track&, path: const u8[:]) -> Diagnostic {
    var text: u8[>..] = [];
    if !read_file(path,text) { return Diagnostic { "unable to read dialogue cue file" }; }
    parse(track,text[..])
}

// Resolve target names only on the current character. Multiple rules for
// one cue can drive several different shapes and one signed jaw angle.
fn bind(out: Performance&, track: const Track&, rules: const Rule[:],
        targets: const u8[:][:] = []) -> Diagnostic {
    var segments: Segment[>..] = [];
    var channels: Channel[>..] = [];
    var controlled: i64[>..] = [];
    var used: bool[>..] = [];
    used.resize(targets.len,false);
    var resolved: i64[>..] = [];
    // Resolve every declared control, including vowels absent from a silent
    // take. Switching to that take must clear the previous mouth shape.
    for &rule,r in rules {
        var row = 0;
        var col = 0;
        for &cue in track.cues {
            if cue.name == rule.cue { row = cue.line; col = cue.column; break; }
        }
        if rule.cue.len == 0 || !(rule.gain >= 0 && rule.gain <= 1) ||
           !(abs(rule.jaw) <= 3.141593) {
            return Diagnostic { "invalid cue, gain or jaw angle",row,col };
        }
        var index: i64 = -1;
        if rule.target.len != 0 {
            for name,i in targets {
                if rule.target[..] == name {
                    if index >= 0 { return Diagnostic { "ambiguous morph target",row,col }; }
                    index = i;
                }
            }
            if index < 0 { return Diagnostic { "unknown morph target",row,col }; }
            if !used[index] { controlled.push(index); used[index] = true; }
        }
        for &prior,i in rules[..r] {
            if prior.cue == rule.cue && ((index >= 0 && resolved[i] == index) ||
                                         (prior.jaw != 0 && rule.jaw != 0)) {
                return Diagnostic { "duplicate morph or jaw control for cue",row,col };
            }
        }
        resolved.push(index);
    }
    for &cue in track.cues {
        var segment = Segment { cue.start,cue.end,cue.strength,0,channels.len,0 };
        var matched = false;
        for &rule,i in rules {
            if cue.name != rule.cue { continue; }
            matched = true;
            if rule.jaw != 0 { segment.jaw = rule.jaw; }
            if resolved[i] >= 0 { channels.push(Channel { resolved[i],rule.gain }); }
        }
        if !matched && cue.required { return Diagnostic { "unmapped required cue",cue.line,cue.column }; }
        segment.count = channels.len-segment.first;
        segments.push(segment);
    }
    out.segments.clear();
    out.channels.clear();
    out.controlled.clear();
    out.segments.append(segments);
    out.channels.append(channels);
    out.controlled.append(controlled);
    out.width = targets.len;
    Diagnostic {}
}

// Return the jaw angle in radians. Replace only the named mouth controls.
// Overlapping shoulders of the smooth envelopes share one unit of weight.
fn sample(weights: f32[:], line: const Performance&, time: f32,
          timing: Timing = Timing {}) -> f32, const u8[:] {
    let t = time+timing.lead;
    if weights.len != line.width || !is_finite(t) || timing.transition < 0 ||
       !is_finite(timing.transition) || timing.release < 0 || !is_finite(timing.release) {
        return 0.0,"invalid dialogue timing or morph weight count";
    }
    for i in line.controlled { weights[i] = 0.0; }
    var lo = 0;
    var hi = line.segments.len;
    while lo < hi {
        let mid = lo + (hi-lo)/2;
        if t-line.segments[mid].end >= timing.release { lo = mid+1; } else { hi = mid; }
    }
    var jaw: f32 = 0;
    var total: f32 = 0;
    for &segment in line.segments[lo..] {
        var envelope: f32 = 1;
        if t < segment.start {
            let gap = segment.start-t;
            if gap >= timing.transition { break; }
            envelope = ease(1.0-gap/timing.transition,Ease.Smooth);
        } else if t >= segment.end {
            envelope = ease(1.0-(t-segment.end)/timing.release,Ease.Smooth);
        }
        let amount = envelope*segment.strength;
        total += envelope;
        jaw += amount*segment.jaw;
        for c in line.channels[segment.first..segment.first+segment.count] {
            weights[c.index] += amount*c.gain;
        }
    }
    let scale = 1.0/max(1.0,total);
    for i in line.controlled { weights[i] *= scale; }
    return jaw*scale,"";
}

fn drive(skeleton: rig::Skeleton&, joint: i32, axis: float3, weights: f32[:],
         line: const Performance&, time: f32, timing: Timing = Timing {}) -> const u8[:] {
    if joint < 0 || joint >= skeleton.joints.len || !mesh_positive(length_sq(axis)) {
        return "invalid jaw joint or axis";
    }
    let angle,err = sample(weights,line,time,timing);
    if err.len > 0 { return err; }
    skeleton.joints[joint].delta.rotation = spin(normalize(axis),angle);
    rig::evaluate(skeleton);
    ""
}
