// Wrap hand-authored landmarks and guide strips onto an immutable reference.
namespace retopo;
import .projection;
import .cage_loops;

struct Limits {
    inward: f32 = 0.25,
    outward: f32 = 0.25,
    min_cos: f32 = 0.35,
}

struct Anchor { p: float3, normal: float3 }
struct Pin { p: float3, normal: float3, face: i32, bary: double3 }

root struct Guide {
    samples: Pin[>..] = [],
    closed: bool = false,
}

root struct Band {
    points: i64[>..] = [], // (rows+1) by count, includes both rails
    faces: i64[>..] = [],
    rows: i64 = 0,
    count: i64 = 0,
    closed: bool = false,
}

fn reference(w: World&, tree: Tree&, source: const Mesh&) -> const u8[:] {
    let issue = projection::build(w,tree,source,Transform {});
    if issue != "" || w.facets.len != source.faces.len {
        // A failed rebuild can leave the old BVH pointing into new facets.
        w.facets.clear();
        build_tree(tree,w);
        if issue != "" { return issue; }
        return "retopology needs a nondegenerate source";
    }
    return "";
}

fn valid(cfg: Limits) -> bool {
    cfg.min_cos >= 0 && cfg.min_cos < 1 && cfg.inward >= 0 && cfg.outward >= 0
        && is_finite(cfg.inward) && is_finite(cfg.outward) && max(cfg.inward,cfg.outward) > 0
}

// Respect the first wall on either side. An incompatible nearest hit is
// an error even if a more distant, better-facing surface lies behind it.
fn snap(w: const World&, tree: const Tree&, anchor: Anchor, cfg: Limits = Limits {}) -> Pin,const u8[:] {
    let empty = Pin { float3_0,float3_0,-1,double3_0 };
    if tree.nodes.len == 0 || tree.triangles.len != w.facets.len {
        return empty,"missing retopology reference";
    }
    if !valid(cfg) || !mesh_finite(anchor.p) || !mesh_positive(length_sq(anchor.normal)) {
        return empty,"invalid surface anchor or projection limits";
    }
    let n = normalize(anchor.normal);
    let hit = projection::cast(w,tree,projection::wide(anchor.p),n,cfg.inward,cfg.outward,-2);
    if hit.face < 0 { return empty,"no surface within projection distance"; }
    if hit.face >= w.facets.len || w.facets[hit.face].object != hit.face {
        return empty,"reference surface needs retopo::reference";
    }
    if dot(w.facets[hit.face].normal,n) <= cfg.min_cos || dot(hit.normal,n) <= cfg.min_cos {
        return empty,"nearest surface is a back wall or exceeds the normal limit";
    }
    return Pin { hit.position,hit.normal,hit.face,hit.bary },"";
}

fn between(w: const World&, tree: const Tree&, a: Pin, b: Pin, t: f32, cfg: Limits) -> Pin,const u8[:] {
    if t == 0 { return a,""; }
    if t == 1 { return b,""; }
    return snap(w,tree,Anchor { lerp(a.p,b.p,t),lerp(a.normal,b.normal,t) },cfg);
}

// Resample by arc length over the snapped polyline. A closed path omits
// the duplicate endpoint so its count is also the number of segments.
fn draw(dst: Guide&, w: const World&, tree: const Tree&, path: const Anchor[:], count: i64,
        closed: bool = false, cfg: Limits = Limits {}) -> const u8[:] {
    let least = if closed { 3 } else { 2 };
    if path.len < least || count < least || count > 1000000 { return "invalid guide or sample count"; }
    var control: Pin[>..] = [];
    var arc: f64[>..] = [];
    for anchor in path {
        let p,err = snap(w,tree,anchor,cfg);
        if err != "" { return err; }
        control.push(p);
    }
    if closed { control.push(control[0]); }
    arc.push(0);
    for i in 1..control.len {
        let gap = length(projection::wide(control[i].p)-projection::wide(control[i-1].p));
        if gap == 0 { return "repeated consecutive guide landmark"; }
        arc.push(arc[i-1]+gap);
    }
    let total = arc[arc.len-1];
    let steps = if closed { count } else { count-1 };
    var samples: Pin[>..] = [];
    var j: i64 = 1;
    for i in count {
        let d = if i == steps { total } else { total*i/steps };
        while j+1 < arc.len && arc[j] < d { j++; }
        let t = ((d-arc[j-1])/(arc[j]-arc[j-1])) as f32;
        let p,err = between(w,tree,control[j-1],control[j],t,cfg);
        if err != "" { return err; }
        if (i > 0 && p.p == samples[i-1].p) || (closed && i+1 == count && p.p == samples[0].p) {
            return "guide samples coincide after projection, reduce count or move closer to the origin";
        }
        samples.push(p);
    }
    dst.samples.clear();
    dst.samples.append(samples);
    dst.closed = closed;
    return "";
}

fn check_rail(m: const cage::Model&, w: const World&, g: const Guide&, ids: const i64[:]) -> bool {
    for pin in g.samples {
        let q = pin.bary;
        if pin.face < 0 || pin.face >= w.facets.len || !mesh_finite(pin.p) ||
           !(q.x >= -1e-9 && q.y >= -1e-9 && q.z >= -1e-9 && abs(q.x+q.y+q.z-1) < 1e-8) ||
           !(abs(length_sq(pin.normal)-1) < 0.0001) { return false; }
        let f = w.facets[pin.face];
        if dot(f.normal,pin.normal) <= 0 { return false; }
        let a = projection::wide(w.vertices[f.idx.x].p);
        let b = projection::wide(w.vertices[f.idx.y].p);
        let c = projection::wide(w.vertices[f.idx.z].p);
        // Compare at the precision of the stored pin. A translation must
        // not increase how far a stale guide may drift from its triangle.
        let scale = max(length(b-a),max(length(c-a),length(c-b)));
        let position = projection::narrow(a*q.x+b*q.y+c*q.z);
        if length(projection::wide(pin.p)-projection::wide(position)) > 1e-6*scale { return false; }
    }
    if ids.len == 0 { return true; }
    if ids.len != g.samples.len { return false; }
    for id,i in ids {
        if id < 0 || id >= m.points.len || m.points[id] != g.samples[i].p { return false; }
    }
    return true;
}

fn side(a: Pin,b: Pin,c: Pin) -> f64 {
    let p = projection::wide(a.p);
    let cross0 = cross(projection::wide(b.p)-p,projection::wide(c.p)-p);
    return dot(cross0,projection::wide(a.normal+b.normal+c.normal));
}

fn corner(id: i64, i: i64, n: i64, row: i64, rows: i64) -> cage::Corner {
    cage::Corner { id,float2 { (i as f32)/n,1-(row as f32)/rows } }
}

// Reuse only explicitly supplied rail IDs. No proximity-based weld, even
// between nearly touching eyelids. A bad strip leaves both outputs intact.
fn strip(m: cage::Model&, out: Band&, w: const World&, tree: const Tree&,
         a: const Guide&, b: const Guide&, rows: i64, cfg: Limits = Limits {},
         first: const i64[:] = [], last: const i64[:] = [], material: i64 = 0) -> const u8[:] {
    let count = a.samples.len;
    if !valid(cfg) || count != b.samples.len || a.closed != b.closed || rows < 1 || rows > 1000000 ||
       count < (if a.closed { 3 } else { 2 }) || count > 1000000/(rows+1) || material < 0 {
        return "expected matching rails and positive strip resolution";
    }
    if !check_rail(m,w,a,first) || !check_rail(m,w,b,last) { return "shared strip vertex does not match guide"; }
    var next = cage::Model {};
    cage::copy(next,m);
    var samples: Pin[>..] = [];
    var ids: i64[>..] = [];
    var faces: i64[>..] = [];
    for j in rows+1 {
        for i in count {
            let pin,issue = between(w,tree,a.samples[i],b.samples[i],(j as f32)/rows,cfg);
            if issue != "" { return issue; }
            samples.push(pin);
            if j == 0 && first.len > 0 { ids.push(first[i]); }
            else if j == rows && last.len > 0 { ids.push(last[i]); }
            else { ids.push(cage::point(next,pin.p)); }
        }
    }
    let n = if a.closed { count } else { count-1 };
    var forward = true;
    for j in rows {
        for i in n {
            let u = j*count+i;
            let v0 = j*count+(i+1)%count;
            let x = u+count;
            let y = v0+count;
            let d = side(samples[u],samples[v0],samples[x]);
            if i == 0 && j == 0 { forward = d > 0; }
            let e = side(samples[x],samples[v0],samples[y]);
            // Either diagonal can be selected when a cage is tessellated.
            let f = side(samples[u],samples[v0],samples[y]);
            let h = side(samples[u],samples[y],samples[x]);
            if d == 0 || e == 0 || f == 0 || h == 0 || (d > 0) != forward || (e > 0) != forward ||
               (f > 0) != forward || (h > 0) != forward {
                return "strip flips relative to reference normals, align guide order";
            }
            let tl = corner(ids[u],i,n,j,rows);
            let tr = corner(ids[v0],i+1,n,j,rows);
            let bl = corner(ids[x],i,n,j+1,rows);
            let br = corner(ids[y],i+1,n,j+1,rows);
            let face = if forward { cage::face(next,[tl,tr,br,bl],material) }
                       else { cage::face(next,[tl,bl,br,tr],material) };
            faces.push(face);
        }
    }
    let err = cage::commit(m,next);
    if err != "" { return err; }
    out.points.clear();
    out.points.append(ids);
    out.faces.clear();
    out.faces.append(faces);
    out.count = count;
    out.rows = rows;
    out.closed = a.closed;
    return "";
}
