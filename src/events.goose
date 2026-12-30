// Gameplay notifications use integer ticks on the same timeline as a clip.
// The player owns the previous tick. Reading a pose has no side effects.
namespace events;
import json;
import os;

struct Marker {
    tick: i64,
    name: u8[..96],
    end: i64 = -1,
    payload: u8[..256] = [],
}

struct Range {
    first: i64,
    last: i64,
    ticks_per_second: i64,
    looping: bool = false,
}

enum Kind { End, Point, Begin }
struct Signal { tick: i64, marker: i64, kind: Kind, cycle: i64 = 0 }
root struct Clip {
    name: u8[>..] = [],
    source: Range = Range { 0,0,0 },
    duration: i64 = 0,
    markers: Marker[>..] = [],
    edges: Signal[>..] = [],
}

// Reject malformed UTF-8 before exporting strings as JSON.
fn valid_text(text: const u8[:]) -> bool {
    var i = 0;
    while i < text.len {
        let c = text[i];
        i++;
        if c < 128 { continue; }
        if c < 194 || c > 244 { return false; }
        let count = if c < 224 { 1 } else if c < 240 { 2 } else { 3 };
        if i+count > text.len { return false; }
        let b = text[i];
        if (c == 224 && b < 160) || (c == 237 && b > 159) ||
           (c == 240 && b < 144) || (c == 244 && b > 143) { return false; }
        for j in count {
            if text[i+j] < 128 || text[i+j] > 191 { return false; }
        }
        i += count;
    }
    true
}

fn priority(kind: Kind) -> i64 { match kind { End => 0, Point => 1, Begin => 2 } }

fn bake(clip: Clip&, name: const u8[:], source: const Marker[:], range: Range) -> const u8[:] {
    // Limit integers to exact JSON numbers for engines with double parsers.
    if name.len == 0 || !valid_text(name) || range.first < 0 ||
       range.last <= range.first || range.last > 9007199254740991 ||
       range.ticks_per_second < 1 || range.ticks_per_second > 9007199254740991 {
        return "expected a named clip with increasing ticks and a positive rate";
    }
    for &m in source {
        if m.name.len == 0 || !valid_text(m.name[..]) || !valid_text(m.payload[..]) ||
           m.tick < 0 || (m.end != -1 && m.end <= m.tick) {
            return "invalid event name, payload or interval";
        }
    }
    clip.name.clear();
    clip.name.append(name);
    clip.source = range;
    clip.duration = range.last-range.first;
    clip.markers.clear();
    clip.edges.clear();
    for m in source {
        var local = m;
        let index = clip.markers.len;
        if m.end == -1 {
            if m.tick < range.first || m.tick > range.last ||
               (range.looping && m.tick == range.last) { continue; }
            local.tick -= range.first;
            clip.edges.push(Signal { local.tick,index,Kind.Point });
        } else {
            if m.tick >= range.last || m.end <= range.first { continue; }
            local.tick = max(m.tick,range.first)-range.first;
            local.end = min(m.end,range.last)-range.first;
            clip.edges.push(Signal { local.tick,index,Kind.Begin });
            clip.edges.push(Signal { local.end,index,Kind.End });
        }
        clip.markers.push(local);
    }
    stable_sort(clip.edges[..]) { a,b =>
        a.tick < b.tick || (a.tick == b.tick && priority(a.kind) < priority(b.kind))
    }
    ""
}

// Use the same time map for the animation's exported key times.
fn seconds(clip: const Clip&, source_tick: i64) -> f64 {
    ((source_tick as f64)-clip.source.first)/clip.source.ticks_per_second
}

// Side-effect-free editor query. Intervals include start and exclude end.
fn active(clip: const Clip&, marker: i64, tick: i64) -> bool {
    if marker < 0 || marker >= clip.markers.len || tick < 0 { return false; }
    let m .= clip.markers[marker];
    let local = if clip.source.looping { tick%clip.duration } else { tick };
    if m.end < 0 { local == m.tick } else { local >= m.tick && local < m.end }
}

fn first_after(clip: const Clip&, tick: i64) -> i64 {
    var lo = 0;
    var hi = clip.edges.len;
    while lo < hi {
        let mid = lo + (hi-lo)/2;
        if clip.edges[mid].tick <= tick { lo = mid+1; } else { hi = mid; }
    }
    lo
}

// Report (previous, through] in unwrapped ticks. Use -1 to include zero.
// A caller can retry an oversized query in smaller pieces without losing hits.
fn poll(out: Signal[>..]&, clip: const Clip&, previous: i64, through: i64,
        budget: i64 = 65536) -> const u8[:] {
    if clip.duration <= 0 || previous < -1 || through < previous || through < 0 ||
       through > 9007199254740991 || budget < 0 || budget > 1048576 {
        return "invalid playback range or event budget";
    }
    out.clear();
    if clip.edges.len == 0 || through == previous { return ""; }
    let looping = clip.source.looping;
    let first = if looping && previous > 0 { previous/clip.duration } else { 0 };
    let last = if looping { through/clip.duration } else { 0 };
    for cycle in first..last+1 {
        let base = cycle*clip.duration;
        let start = if cycle == first { first_after(clip,previous-base) } else { 0 };
        let end = if cycle == last { first_after(clip,through-base) } else { clip.edges.len };
        if end-start > budget-out.len {
            out.clear();
            return "event budget exceeded, poll a shorter interval";
        }
        for edge in clip.edges[start..end] {
            out.push(Signal { base+edge.tick,edge.marker,edge.kind,cycle });
        }
    }
    ""
}

fn encode(out: u8[>..]&, clip: const Clip&) -> const u8[:] {
    if clip.duration <= 0 { return "bake the event clip before export"; }
    out.clear();
    out.append("{\"version\":1,\"clip\":");
    json::format_string(out,clip.name[..]);
    format(out,",\"ticks_per_second\":",clip.source.ticks_per_second,
           ",\"source_start\":",clip.source.first,",\"duration\":",clip.duration,",\"loop\":");
    json::format_bool(out,clip.source.looping);
    out.append(",\"markers\":[");
    for &m,i in clip.markers {
        if i > 0 { out.push(','); }
        format(out,"{\"tick\":",m.tick,",\"end\":",m.end,",\"name\":");
        json::format_string(out,m.name[..]);
        out.append(",\"payload\":");
        json::format_string(out,m.payload[..]);
        out.push('}');
    }
    out.append("],\"edges\":[");
    for edge,i in clip.edges {
        if i > 0 { out.push(','); }
        let kind = match edge.kind { End => "end", Point => "point", Begin => "begin" };
        format(out,"{\"tick\":",edge.tick,",\"marker\":",edge.marker,",\"kind\":\"",kind,"\"}");
    }
    out.append("]}\n");
    ""
}

fn save(clip: const Clip&, path: const u8[:]) -> const u8[:] {
    var out: u8[>..] = [];
    let err = encode(out,clip);
    if err.len > 0 { return err; }
    if !write_file_atomic(path,out) { return "unable to write animation events"; }
    ""
}
