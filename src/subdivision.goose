// Uniform Catmull-Clark on a sealed control cage. Derived UVs and authored
// normals are face-varying, independent of logical vertex neighborhoods.
namespace subdivision;
import .cage;

enum Boundary { Smooth, Pinned }

struct Crease {
    edge: cage::Pair,
    sharpness: f32, // one unit consumed by each step
}

struct Settings {
    level: i64 = 1,
    boundary: Boundary = Boundary.Smooth,
    max_points: i64 = 1000000,
    max_faces: i64 = 1000000,
    max_triangles: i64 = 2000000,
    max_bytes: i64 = 268435456,
}

struct Cost {
    points: i64 = 0, edges: i64 = 0, faces: i64 = 0,
    corners: i64 = 0, triangles: i64 = 0, bytes: i64 = 0,
}

root struct Result {
    parents: i64[>..] = [],      // output face -> original face
    remaining: Crease[>..] = [], // residual sharpness on output edges
    cost: Cost = Cost {},
}

// The persistent cage payload includes adjacency, double precision face
// area vectors and render triangles. Temporary storage and padding of
// the backing arrays beyond their logical lengths are excluded.
fn estimate(src: const cage::Model&, level: i64) -> Cost,bool {
    if !src.ready || level < 0 || level > 32 { return Cost {},false; }
    var n = Cost { src.points.len,src.edges.len,src.faces.len,src.corners.len,src.triangles.len };
    for step in level {
        if n.corners > 536870911 || n.points > 2147483647-n.edges-n.faces { return Cost {},false; }
        n.points += n.edges+n.faces;
        n.edges = 2*n.edges+n.corners;
        n.faces = n.corners;
        n.triangles = 2*n.faces;
        n.corners = 4*n.faces;
    }
    let corner = bytes_of(src.corners).len/src.corners.len;
    n.bytes = n.points*20+n.edges*32+n.faces*48+n.corners*(corner+48)+n.triangles*12;
    return n,true;
}

fn fits(n: Cost, p: Settings) -> bool {
    return n.points > 0 && n.points <= p.max_points && n.faces <= p.max_faces
        && n.triangles <= p.max_triangles && n.bytes <= p.max_bytes;
}

fn blend(a: cage::Corner, b: cage::Corner, id: i64) -> cage::Corner {
    let n = if a.normal == float3_0 || b.normal == float3_0 { float3_0 }
            else { mesh_unit(a.normal+b.normal,float3_0) };
    return cage::Corner { id,(a.uv+b.uv)*0.5,n,(a.uv1+b.uv1)*0.5,(a.color+b.color)*0.5 };
}

fn position(p: double3) -> float3 { v(p.x as f32,p.y as f32,p.z as f32) }
fn wide(p: float3) -> double3 { double3 { p.x,p.y,p.z } }

fn center(m: const cage::Model&, f: cage::Face, id: i64) -> cage::Corner,float3 {
    var uv = float2_0;
    var uv1 = float2_0;
    var color = float4_0;
    var normal = float3_0;
    var authored = true;
    var point = double3_0;
    for c in m.corners[f.first..f.first+f.count] {
        point += wide(m.points[c.vertex]);
        uv += c.uv;
        uv1 += c.uv1;
        color += c.color;
        authored = authored && c.normal != float3_0;
        normal += c.normal;
    }
    let count: f32 = f.count;
    let n = if authored { mesh_unit(normal,float3_0) } else { float3_0 };
    return cage::Corner { id,uv/count,n,uv1/count,color/count },position(point/(f.count as f64));
}

struct Sharp { id: i64 = -1, w: f32 = 0 }

fn track(top: Sharp[:], id: i64, w: f32) {
    var entry = Sharp { id,w };
    for &item in top {
        if entry.w > item.w {
            let swap = item;
            item = entry;
            entry = swap;
        }
    }
}

// Smooth, crease and corner weights sum to one. A single sharp edge is
// a dart. Two stiff edges give a cubic crease. A third pins the point.
fn vertex(m: const cage::Model&, face_points: const float3[:], sharp: const f32[:],
          id: i64, boundary: Boundary) -> float3 {
    let p = wide(m.points[id]);
    var faces = double3_0;
    var midpoints = double3_0;
    var count = 0;
    var c = m.heads[id];
    var border = false;
    var top: Sharp[3] = [Sharp {};3];
    while c >= 0 {
        let h = m.half[c];
        let b = m.corners[h.next].vertex;
        faces += wide(face_points[h.face]);
        midpoints += (p+wide(m.points[b]))*0.5;
        count++;
        if h.twin < 0 { border = true; }
        track(top,b,if h.twin < 0 { 1 } else { min(1.0,sharp[h.edge]) });
        if m.half[h.prev].twin < 0 {
            border = true;
            track(top,m.corners[h.prev].vertex,1);
        }
        c = h.sibling;
    }
    if count == 0 || (border && boundary == Boundary.Pinned) || top[2].w == 1 { return m.points[id]; }
    let n: f64 = count;
    let smooth = ((faces+midpoints*2)/n+p*(n-3))/n;
    if top[1].w == 0 { return position(smooth); }
    let crease = (p*6+wide(m.points[top[0].id])+wide(m.points[top[1].id]))*0.125;
    let w: f64 = top[1].w;
    let pin: f64 = top[2].w;
    return position(smooth*(1-w)+crease*(w-pin)+p*pin);
}

fn weights(out: f32[>..]&, m: const cage::Model&, edges: const Crease[:]) -> bool {
    out.resize(m.edges.len,-1);
    for c in edges {
        let id = cage::find(m,c.edge);
        if id < 0 || out[id] >= 0 || !(c.sharpness >= 0 && c.sharpness <= 1000000) { return false; }
        out[id] = c.sharpness;
    }
    for &x in out { if x < 0 { x = 0; } }
    return true;
}

// Reconstruct automatic normals per connected smooth fan at fully sharp
// final edges. Preserve every explicitly authored corner normal.
fn split_normals(m: cage::Model&, edges: const Crease[:]) {
    if edges.len == 0 { return; }
    var barrier: bool[>..] = [];
    var marked: bool[>..] = [];
    var seen: bool[>..] = [];
    barrier.resize(m.edges.len,false);
    marked.resize(m.points.len,false);
    seen.resize(m.corners.len,false);
    for e in edges {
        barrier[cage::find(m,e.edge)] = true;
        marked[e.edge.a] = true;
        marked[e.edge.b] = true;
    }
    var fan: i64[>..] = [];
    for c,start in m.corners {
        if !marked[c.vertex] || seen[start] { continue; }
        fan.clear();
        fan.push(start);
        seen[start] = true;
        var i = 0;
        var sum = double3_0;
        while i < fan.len {
            let id = fan[i];
            let h = m.half[id];
            sum += m.areas[h.face];
            for j in [id,h.prev] {
                let edge = m.half[j];
                if edge.twin < 0 || barrier[edge.edge] { continue; }
                let other = if j == id { m.half[edge.twin].next } else { edge.twin };
                if !seen[other] { seen[other] = true; fan.push(other); }
            }
            i++;
        }
        let n = asset::obj_unit(sum);
        for id in fan { if m.corners[id].normal == float3_0 { m.corners[id].normal = n; } }
    }
}

fn refine(next: cage::Model&, out: Result&, m: const cage::Model&, parents: const i64[:],
          creases: const Crease[:], boundary: Boundary, final: bool) -> const u8[:] {
    var sharp: f32[>..] = [];
    if !weights(sharp,m,creases) { return "missing, repeated or invalid crease"; }
    let edge_start = m.points.len;
    let face_start = edge_start+m.edges.len;
    next.ready = false;
    next.has_uv1 = m.has_uv1;
    next.has_colors = m.has_colors;
    next.points.clear();
    next.faces.clear();
    next.corners.clear();
    next.points.resize(face_start+m.faces.len,float3_0);
    out.parents.clear();
    out.remaining.clear();
    var centers: cage::Corner[>..] = [];
    for f,i in m.faces {
        let c,point = center(m,f,face_start+i);
        centers.push(c);
        next.points[face_start+i] = point;
    }
    var hard: Crease[>..] = [];
    for e,i in m.edges {
        let mid = (wide(m.points[e.a])+wide(m.points[e.b]))*0.5;
        let id = edge_start+i;
        var edge = mid;
        if e.second >= 0 {
            let left = wide(next.points[face_start+m.half[e.first].face]);
            let right = wide(next.points[face_start+m.half[e.second].face]);
            let w: f64 = min(1.0,sharp[i]);
            edge = (mid*2+left+right)*(0.25*(1-w))+mid*w;
        }
        next.points[id] = position(edge);
        for endpoint in [e.a,e.b] {
            let key = cage::Pair { endpoint,id };
            if sharp[i] > 1 { out.remaining.push(Crease { key,sharp[i]-1 }); }
            if final && sharp[i] >= 1 { hard.push(Crease { key,sharp[i] }); }
        }
    }
    for i in m.points.len {
        next.points[i] = vertex(m,next.points[face_start..],sharp,i,boundary);
    }
    for c,i in m.corners {
        let h = m.half[i];
        let a = blend(c,m.corners[h.next],edge_start+h.edge);
        let b = blend(c,m.corners[h.prev],edge_start+m.half[h.prev].edge);
        cage::face(next,[c,a,centers[h.face],b],m.faces[h.face].material);
        out.parents.push(if parents.len > 0 { parents[h.face] } else { h.face });
    }
    let err = cage::seal(next);
    if err != "" { return err; }
    split_normals(next,hard);
    return "";
}

fn publish(out: Result&, src: const Result&, cost: Cost) {
    out.cost = cost;
    out.parents.clear();
    out.parents.append(src.parents);
    out.remaining.clear();
    out.remaining.append(src.remaining);
}

// Do the complete cost check before allocating even the first level.
// Alternate intermediate buffers. The source cage is never modified.
fn evaluate(dst: cage::Model&, out: Result&, src: const cage::Model&,
            p: Settings = Settings {}, creases: const Crease[:] = []) -> const u8[:] {
    let cost,ok = estimate(src,p.level);
    if !ok { return "unsealed control cage, invalid level or index overflow"; }
    if !fits(cost,p) { return "subdivision exceeds point, face, triangle or payload budget"; }
    if p.level == 0 {
        var sharp: f32[>..] = [];
        if !weights(sharp,src,creases) { return "missing, repeated or invalid crease"; }
        cage::copy(dst,src);
        out.cost = cost;
        out.parents.clear();
        for i in src.faces.len { out.parents.push(i); }
        out.remaining.clear();
        for edge in creases {
            if edge.sharpness > 0 { out.remaining.push(edge); }
        }
        return "";
    }
    var even = cage::Model {};
    var odd = cage::Model {};
    var a = Result {};
    var b = Result {};
    let start = refine(odd,b,src,[],creases,p.boundary,p.level == 1);
    if start != "" { return start; }
    for level in 2..p.level+1 {
        var error: const u8[:] = "";
        if level%2 == 0 {
            error = refine(even,a,odd,b.parents,b.remaining,p.boundary,level == p.level);
        } else {
            error = refine(odd,b,even,a.parents,a.remaining,p.boundary,level == p.level);
        }
        if error != "" { return error; }
    }
    if p.level%2 == 0 {
        cage::copy(dst,even);
        publish(out,a,cost);
    } else {
        cage::copy(dst,odd);
        publish(out,b,cost);
    }
    return "";
}
