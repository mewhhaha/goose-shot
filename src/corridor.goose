// Open splines in world XZ. Elevation changes linearly along each sampled
// segment, keeping downstream reaches monotone. One route can edit many tiles.
namespace corridor;
import .terrain;

enum Kind { Road, Stream }

struct Knot {
    position: float3,       // crown elevation or waterline
    width: f32,             // full width at the edge
    bank: f32 = 0.04,       // road crossfall or bank rise/run outside stream
    margin: f32 = 0.7,      // feather distance outside the edge
    depth: f32 = 0.35,      // stream centre depth
    bridge: bool = false,   // leave the outgoing road segment ungraded
}

struct Station {
    knot: Knot,
    tangent: float2, // unit heading in world XZ
    along: f32,
    segment: i64,
}

struct Bounds {
    lo: float2, hi: float2, first: i64, end: i64, skip: i64,
}

root struct Route {
    kind: Kind = Kind.Road,
    steps: i64 = 0,
    clearance: f32 = 0,
    stations: Station[>..] = [],
    bounds: Bounds[>..] = [],
}

struct Sample {
    edge: f32 = 0,    // signed distance from the edge, negative inside
    along: f32 = 0,
    width: f32 = 0,
    tangent: float2 = float2_0,
    level: f32 = 0,
    target: f32 = 0,
    blend: f32 = 0,
    exclusion: f32 = 0,
    bridge: bool = false,
    segment: i64 = -1,
}

inline fn xz(p: float3) -> float2 { float2 { p.x,p.z } }

fn profile(a: Knot, b: Knot, t: f32) -> Knot {
    Knot { lerp(a.position,b.position,t),lerp(a.width,b.width,t),lerp(a.bank,b.bank,t),
           lerp(a.margin,b.margin,t),lerp(a.depth,b.depth,t),a.bridge }
}

fn edge(s: Station, side: f32) -> float3 {
    let v0 = s.tangent;
    return s.knot.position + v(-v0.y,0,v0.x)*(side*0.5*s.knot.width);
}

fn valid(k: Knot, kind: Kind) -> bool {
    return max(abs(k.position.x),max(abs(k.position.y),abs(k.position.z))) <= 1e8
        && mesh_finite(k.position) && k.width > 0 && k.width <= 1e6
        && k.margin >= 0 && k.margin <= 1e6 && k.bank >= 0 && k.bank <= 100
        && k.depth >= 0 && k.depth <= 1e6
        && (kind != Kind.Stream || (k.depth > 0 && !k.bridge));
}

// A stackless hierarchy over consecutive centreline chords. Leaf traversal
// remains in spline order, including for queries on the join of two chords.
recursive fn hierarchy(r: Route&, first: i64, end: i64) {
    let id = r.bounds.len;
    var lo = xz(r.stations[first].knot.position);
    var hi = lo;
    r.bounds.push(Bounds { lo,hi,first,end,0 });
    if end-first > 8 {
        let mid = (first+end)/2;
        hierarchy(r,first,mid);
        let right = r.bounds.len;
        hierarchy(r,mid,end);
        let a = r.bounds[id+1];
        let b = r.bounds[right];
        lo = float2 { min(a.lo.x,b.lo.x),min(a.lo.y,b.lo.y) };
        hi = float2 { max(a.hi.x,b.hi.x),max(a.hi.y,b.hi.y) };
    } else {
        for j in first+1..end+1 {
            let pt = xz(r.stations[j].knot.position);
            lo = float2 { min(lo.x,pt.x),min(lo.y,pt.y) };
            hi = float2 { max(hi.x,pt.x),max(hi.y,pt.y) };
        }
    }
    r.bounds[id] = Bounds { lo,hi,first,end,r.bounds.len };
}

// Return the offending control segment (zero based), or -1 on success.
// Reject an inverted cross-section before replacing a usable route.
fn build(dst: Route&, knots: const Knot[:], kind: Kind = Kind.Road,
         steps: i64 = 8, clearance: f32 = 0) -> i64,const u8[:] {
    if knots.len < 2 || steps < 1 || steps > 128 || (knots.len-1)*steps > 65536
        || !(clearance >= 0 && clearance <= 1e6) { return 0,"invalid path size or clearance"; }
    var points: float3[>..] = [];
    let last = knots.len-1;
    for k,i in knots {
        if !valid(k,kind) || (i == last && k.bridge) { return min(i,last-1),"invalid path control"; }
        if i > 0 {
            if xz(k.position) == xz(knots[i-1].position) { return i-1,"zero length path segment"; }
            if kind == Kind.Stream && k.position.y > knots[i-1].position.y {
                return i-1,"stream runs uphill";
            }
        }
        points.push(k.position);
    }
    let curve = spline(points,steps,false);
    var stops: Station[>..] = [];
    var along: f32 = 0;
    for pt,i in curve {
        let seg = min(i/steps,last-1);
        let t: f32 = (i-seg*steps)/(steps as f32);
        var k = profile(knots[seg],knots[seg+1],t);
        if i == curve.len-1 { k = knots[last]; }
        k.position.x = pt.x;
        k.position.z = pt.z;
        var tangent = float2_0;
        if i > 0 {
            let delta = xz(pt)-xz(curve[i-1]);
            let dist = length(delta);
            if !mesh_positive(dist) || along+dist <= along { return (i-1)/steps,"collapsed path sample"; }
            tangent = delta/dist;
            along += dist;
        }
        if i+1 < curve.len {
            let delta = xz(curve[i+1])-xz(pt);
            if !mesh_positive(length_sq(delta)) { return seg,"collapsed path sample"; }
            tangent += normalize(delta);
        }
        if length_sq(tangent) < 1e-8 { return seg,"reversing path tangent"; }
        let s = Station { k,normalize(tangent),along,seg };
        if i > 0 {
            let prev = stops[i-1];
            let a = edge(prev,-1);
            let b = edge(prev,1);
            let c = edge(s,-1);
            let d = edge(s,1);
            if cross(b-a,c-a).y <= 0 || cross(b-c,d-c).y <= 0 {
                return prev.segment,"path too wide for bend";
            }
        }
        stops.push(s);
    }
    dst.kind = kind;
    dst.steps = steps;
    dst.clearance = clearance;
    dst.stations.clear();
    dst.stations.append(stops);
    dst.bounds.clear();
    hierarchy(dst,0,stops.len-1);
    return -1,"";
}

fn feather(distance: f32, margin: f32) -> f32 {
    if distance <= 0 { return 1; }
    if distance >= margin { return 0; }
    let t = distance/margin;
    return clamp(1-t*t*(3-2*t),0.0,1.0);
}

fn query(r: const Route&, pt: float2) -> Sample,bool {
    if r.bounds.len == 0 || !(abs(pt.x) <= 1e16 && abs(pt.y) <= 1e16) { return Sample {},false; }
    var best: f32 = 1e35;
    var hit = 0;
    var u: f32 = 0;
    var id = 0;
    while id < r.bounds.len {
        let b = r.bounds[id];
        let delta = pt - float2 { clamp(pt.x,b.lo.x,b.hi.x),clamp(pt.y,b.lo.y,b.hi.y) };
        if length_sq(delta) > best { id = b.skip; continue; }
        id += 1;
        if b.end-b.first > 8 { continue; }
        for j in b.first..b.end {
            let a = xz(r.stations[j].knot.position);
            let chord = xz(r.stations[j+1].knot.position)-a;
            let t = clamp(dot(pt-a,chord)/length_sq(chord),0.0,1.0);
            let d = length_sq(pt-(a+chord*t));
            if d < best {
                best = d;
                hit = j;
                u = t;
            }
        }
    }
    let a = r.stations[hit];
    let b = r.stations[hit+1];
    let k = profile(a.knot,b.knot,u);
    let tangent = normalize(lerp(a.tangent,b.tangent,u));
    let distance = sqrt(best);
    let outside = distance-k.width*0.5;
    let along = lerp(a.along,b.along,u);
    let bridge = k.bridge || (u == 1 && b.knot.bridge);
    let exclusion = feather(outside-r.clearance,k.margin);
    let blend: f32 = if bridge { 0 } else { feather(outside,k.margin) };
    var target = k.position.y-k.bank*min(distance,k.width*0.5);
    if r.kind == Kind.Stream {
        let t = min(1.0,2*distance/k.width);
        target = k.position.y-k.depth*(1-t*t)+k.bank*max(0.0,outside);
    }
    return Sample { outside,along,k.width,tangent,k.position.y,target,blend,exclusion,bridge,a.segment },true;
}

// Replace the placement map for the entire grid. Outside the shoulder the
// input height is never written, preserving the original bit pattern.
fn carve(f: terrain::Field&, map: Sample[>..]&, r: const Route&,
         max_bytes: i64 = 536870912) -> const u8[:] {
    if r.bounds.len == 0 || !terrain::valid(f) { return "expected a path and terrain"; }
    let g = f.grid;
    if f.heights.len*48 > max_bytes { return "path samples exceed byte budget"; }
    let lo,hi,ok = terrain::height_range(f);
    if !ok || !(abs(g.origin.x) <= 1e16 && abs(g.origin.z) <= 1e16 &&
        abs(terrain::coordinate(g.origin.x,g.spacing.x,g.columns-1)) <= 1e16 &&
        abs(terrain::coordinate(g.origin.z,g.spacing.y,g.rows-1)) <= 1e16) {
        return "invalid terrain for path";
    }
    map.clear();
    for row in g.rows {
        let z = terrain::coordinate(g.origin.z,g.spacing.y,row);
        for col in g.columns {
            let x = terrain::coordinate(g.origin.x,g.spacing.x,col);
            let s,found = query(r,float2 { x,z });
            assert(found);
            if s.blend > 0 {
                let i = row*g.columns+col;
                let start: f64 = f.heights[i];
                f.heights[i] = (start*(1.0-s.blend)+(s.target as f64)*s.blend) as f32;
            }
            map.push(s);
        }
    }
    return "";
}

// Append the water surface or a bridge deck. Control segment range is
// half-open. V grows downstream in repeats per world distance.
fn ribbon(m: Mesh&, r: const Route&, repeat_length: f32 = 1,
          first: i64 = 0, end: i64 = -1) -> const u8[:] {
    if r.steps == 0 || !mesh_positive(repeat_length) { return "invalid path or repeat length"; }
    if m.positions.len != m.normals.len || m.positions.len != m.uvs.len
        || m.positions.len+2*r.stations.len > 2147483647 { return "invalid ribbon destination"; }
    let total = (r.stations.len-1)/r.steps;
    let stop = if end == -1 { total } else { end };
    if first < 0 || first >= stop || stop > total || !is_finite(r.stations[stop*r.steps].along/repeat_length) {
        return "invalid ribbon range";
    }
    let start = first*r.steps;
    for i in start..stop*r.steps+1 {
        let s = r.stations[i];
        let base = m.positions.len;
        let a = max(i-1,0);
        let b = min(i+1,r.stations.len-1);
        // Normalize the rise and run together. Squaring a steep grade
        // can overflow even when all control coordinates are finite.
        let rise = r.stations[b].knot.position.y-r.stations[a].knot.position.y;
        let run = r.stations[b].along-r.stations[a].along;
        let scale = max(abs(rise),run);
        let n = normalize(v(-rise*s.tangent.x,run,-rise*s.tangent.y)/scale);
        for j in 2 {
            m.positions.push(edge(s,2*j-1));
            m.normals.push(n);
            m.uvs.push(float2 { j,s.along/repeat_length });
            if m.uvs1.len > 0 { m.uvs1.push(float2_0); }
            if m.colors.len > 0 { m.colors.push(float4_1); }
        }
        if i > start { mesh_strip(m,base-2,base,1); }
    }
    return "";
}
