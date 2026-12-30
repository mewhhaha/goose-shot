import .asset_tracks;
import .asset_tangents;

let EMPTY_CURVE: f32[0] = [];

enum Interpolation { Step, Linear, CubicSpline }

// Each flat value array holds one XYZ or XYZW tuple per key. A cubic
// channel adds two matching arrays of component derivatives per second.
struct CurveTrack {
    node: i64,
    path: const u8[:],
    times: const f32[:],
    values: const f32[:],
    mode: Interpolation = Interpolation.Linear,
    incoming: const f32[:] = EMPTY_CURVE[..],
    outgoing: const f32[:] = EMPTY_CURVE[..],
}

fn asset::check_curve(c: const CurveTrack&, width: i64) -> const u8[:] {
    let count = c.times.len;
    if count == 0 || (c.mode == Interpolation.CubicSpline && count < 2) {
        return "missing curve keys";
    }
    for t,i in c.times {
        if !finite(t) || t < 0 || (i > 0 && t <= c.times[i-1]) { return "curve times must increase in finite nonnegative seconds"; }
    }
    if c.values.len != count*width { return "curve value count disagrees with key times"; }
    let tangents = if c.mode == Interpolation.CubicSpline { c.values.len } else { 0 };
    if c.incoming.len != tangents || c.outgoing.len != tangents { return "wrong curve tangent count"; }
    for x in c.values { if !finite(x) { return "non-finite curve value"; } }
    for x in c.incoming { if !finite(x) { return "non-finite incoming tangent"; } }
    for x in c.outgoing { if !finite(x) { return "non-finite outgoing tangent"; } }
    if c.path == "rotation" {
        for k in count {
            let j = 4*k;
            let q = float4 { c.values[j],c.values[j+1],c.values[j+2],c.values[j+3] };
            if abs(length_sq(q)-1) > 0.0001 { return "rotation keys must be unit quaternions"; }
        }
    }
    return "";
}

fn asset::check_curves(s: const Scene&, curves: const CurveTrack[:],
                       morph_mesh: i32 = -1, lanes: i64 = 0) -> const u8[:], i64 {
    var nodes: SceneNode[>..] = [];
    let err = node_table(s,nodes);
    if err.len > 0 { return err,-1; }
    // One bit per TRS component keeps duplicate checks linear for a
    // large scene with several independently keyed channels per node.
    var seen: u8[>..] = [];
    seen.resize(nodes.len,0);
    for &c,i in curves {
        if c.node < 0 || c.node >= nodes.len { return "curve node out of range",i; }
        if c.path == "weights" {
            if lanes < 1 || nodes[c.node].instance_id < 0 ||
               export_instance(s,nodes[c.node]).mesh != morph_mesh {
                return "weight track needs a node with matching morph targets",i;
            }
        } else if c.path != "translation" && c.path != "scale" && c.path != "rotation" {
            return "unsupported transform curve path",i;
        }
        if c.path == "scale" && nodes[c.node].physics_root { return "physics body cannot animate scale",i; }
        let bit: u8 = if c.path == "weights" { 8 } else if c.path == "translation" { 1 } else if c.path == "rotation" { 2 } else { 4 };
        if (seen[c.node] & bit) != 0 { return "duplicate curve target",i; }
        seen[c.node] |= bit;
        let problem = check_curve(c,if c.path == "weights" { lanes } else if c.path == "rotation" { 4 } else { 3 });
        if problem.len > 0 { return problem,i; }
    }
    return "",-1;
}

// A time view and a result view each add one accessor. Cubic output
// interleaves incoming, value and outgoing tuples, including both ends.
fn asset::curve_sampler(text: u8[>..]&, bin: u8[>..]&, views: u8[>..]&, acc: u8[>..]&,
                        c: const CurveTrack&, view: i64&, input: i64, width: i64,
                        scalar: bool = false) -> bool {
    let count = c.times.len;
    let cubic = c.mode == Interpolation.CubicSpline;
    let tuples = count * (if cubic { 3 } else { 1 });
    let bytes = 4*width*tuples;
    if bin.len + bytes + 4*count > 1500000000 { return false; }
    let mode = match c.mode { Step => "STEP", Linear => "LINEAR", CubicSpline => "CUBICSPLINE" };
    format(text,"{\"input\":",input,",\"output\":",input+1,",\"interpolation\":\"",mode,"\"}");
    format(views,",{\"buffer\":0,\"byteOffset\":",bin.len,",\"byteLength\":",4*count,"}");
    format(acc,",{\"bufferView\":",view,",\"componentType\":5126,\"count\":",count,
           ",\"type\":\"SCALAR\",\"min\":[",c.times[0],"],\"max\":[",c.times[count-1],"]}");
    bin.append(bytes_of(c.times));
    view++;
    format(views,",{\"buffer\":0,\"byteOffset\":",bin.len,",\"byteLength\":",bytes,"}");
    let kind = if scalar { "SCALAR" } else if width == 3 { "VEC3" } else { "VEC4" };
    format(acc,",{\"bufferView\":",view,",\"componentType\":5126,\"count\":",
           if scalar { tuples*width } else { tuples },",\"type\":\"",kind,"\"}");
    view++;
    if !cubic { bin.append(bytes_of(c.values)); }
    else {
        for k in count {
            let a = k*width;
            bin.append(bytes_of(c.incoming[a..a+width]));
            bin.append(bytes_of(c.values[a..a+width]));
            bin.append(bytes_of(c.outgoing[a..a+width]));
        }
    }
    return true;
}

fn asset::write_curves(text: u8[>..]&, bin: u8[>..]&, views: u8[>..]&, acc: u8[>..]&,
                       curves: const CurveTrack[:], name: const u8[:], meshes: i64, view: i64&,
                       lanes: i64 = 0) -> bool {
    text.append(",\"animations\":[{\"name\":");
    json::format_string(text,name);
    text.append(",\"samplers\":[");
    for &c,i in curves {
        if i != 0 { text.push(','); }
        let width = if c.path == "weights" { lanes } else if c.path == "rotation" { 4 } else { 3 };
        if !curve_sampler(text,bin,views,acc,c,view,view+2*meshes,width,c.path == "weights") { return false; }
    }
    text.append("],\"channels\":[");
    for &c,i in curves {
        if i != 0 { text.push(','); }
        format(text,"{\"sampler\":",i,",\"target\":{\"node\":",c.node,",\"path\":\"",c.path,"\"}}");
    }
    text.append("]}]");
    return true;
}
