namespace retopo;
import .retopo_guides;
import .weights;
import dictionary;

struct Report {
    boundary_edges: i64 = 0,
    openings: i64 = 0,
    nonmanifold_edges: i64 = 0,
    inconsistent_edges: i64 = 0,
    samples: i64 = 0,
    max_vertex: f64 = 0,
    max_deviation: f64 = 0,
    rms_deviation: f64 = 0,
    locked: i64 = 0,
    failed_point: i64 = -1,
}

struct Relax {
    iterations: i64 = 4,
    strength: f32 = 0.4,
    keep_boundaries: bool = true,
    limits: Limits = Limits {},
}

struct Move { point: i64, delta: float3 }
struct Incidence { count: i64 = 0, balance: i64 = 0 }

// Count faulty edges even for a rejected, unsealed cage.
fn audit(r: Report&, m: const cage::Model&) -> const u8[:] {
    var table = dictionary<cage::Pair,i64> {};
    var entries: Incidence[>..] = [];
    for f in m.faces {
        if f.first < 0 || f.count < 3 || f.count > m.corners.len-f.first { return "invalid cage polygon"; }
        for j in f.count {
            let a = m.corners[f.first+j].vertex;
            let b = m.corners[f.first+(j+1)%f.count].vertex;
            let i = get_or_insert(table,cage::Pair { min(a,b),max(a,b) },entries.len);
            if i == entries.len { entries.push(Incidence {}); }
            entries[i].count++;
            entries[i].balance += if a < b { 1 } else { -1 };
        }
    }
    for e in entries {
        if e.count > 2 { r.nonmanifold_edges++; }
        if e.count == 2 && e.balance != 0 { r.inconsistent_edges++; }
        if e.count == 1 { r.boundary_edges++; }
    }
    if r.nonmanifold_edges > 0 || r.inconsistent_edges > 0 { return "faulty retopology edges"; }
    if !m.ready { return "seal the cage before measuring"; }
    var next: i64[>..] = [];
    next.resize(m.points.len,-1);
    for e in m.edges { if e.second < 0 { next[e.a] = e.b; } }
    for i in next.len {
        if next[i] < 0 { continue; }
        r.openings++;
        var point = i;
        while point >= 0 && next[point] >= 0 {
            let end = next[point];
            next[point] = -1;
            point = end;
        }
    }
    return "";
}

fn check_sample(r: Report&, src: const Mesh&, w: const World&, tree: const Tree&, p: double3) {
    let hit = weights::nearest(src,tree,w.facets[..],1,p);
    r.max_deviation = max(r.max_deviation,sqrt(hit.squared));
    r.rms_deviation += hit.squared;
    r.samples++;
}

// Sample a one-sided distance to the reference, including the interiors
// of the rendered triangles. Holes deliberately have no samples.
fn measure(r: Report&, m: const cage::Model&, w: const World&, tree: const Tree&) -> const u8[:] {
    r = Report {};
    let issue = audit(r,m);
    if issue != "" { return issue; }
    if tree.nodes.len == 0 || tree.triangles.len != w.facets.len { return "missing retopology reference"; }
    var src = Mesh {};
    for vtx in w.vertices { src.positions.push(vtx.p); }
    for f,i in w.facets {
        if f.object != i { return "reference needs retopo::reference"; }
        src.faces.push(f.idx);
    }
    for p,i in m.points {
        if m.heads[i] >= 0 { check_sample(r,src,w,tree,projection::wide(p)); }
    }
    r.max_vertex = r.max_deviation;
    for e in m.edges {
        let p = (projection::wide(m.points[e.a])+projection::wide(m.points[e.b]))*0.5;
        check_sample(r,src,w,tree,p);
    }
    for t in m.triangles {
        let a = projection::wide(m.points[m.corners[t.x].vertex]);
        let b = projection::wide(m.points[m.corners[t.y].vertex]);
        let c = projection::wide(m.points[m.corners[t.z].vertex]);
        check_sample(r,src,w,tree,(a+b+c)/3);
    }
    r.rms_deviation = sqrt(r.rms_deviation/r.samples);
    return "";
}

fn triangle_area(m: const cage::Model&, t: int3) -> double3 {
    let a = projection::wide(m.points[m.corners[t.x].vertex]);
    let b = projection::wide(m.points[m.corners[t.y].vertex]);
    let c = projection::wide(m.points[m.corners[t.z].vertex]);
    cross(b-a,c-a)
}

fn validate(next: cage::Model&, original: const cage::Model&) -> const u8[:] {
    let issue = cage::seal(next);
    if issue != "" { return issue; }
    for f,i in next.areas {
        if dot(f,original.areas[i]) <= 0 { return "retopology edit flips a face"; }
    }
    for t in next.triangles {
        if dot(triangle_area(next,t),original.areas[next.half[t.x].face]) <= 0 {
            return "retopology edit flips a triangle";
        }
    }
    return "";
}

fn pose(dst: cage::Model&, src: const cage::Model&, moves: const Move[:]) -> const u8[:] {
    if !src.ready { return "seal the cage before posing"; }
    var next = cage::Model {};
    cage::copy(next,src);
    var seen: bool[>..] = [];
    seen.resize(src.points.len,false);
    for move in moves {
        if move.point < 0 || move.point >= seen.len || seen[move.point] || !mesh_finite(move.delta) {
            return "invalid or repeated pose point";
        }
        seen[move.point] = true;
        next.points[move.point] += move.delta;
    }
    let issue = validate(next,src);
    if issue != "" { return issue; }
    // A concave pose can choose a different diagonal during seal(). Game
    // morphs keep the rest indices, so check the original triangles too.
    for t in src.triangles {
        if dot(triangle_area(next,t),triangle_area(src,t)) <= 0 {
            return "retopology pose flips a rest triangle";
        }
    }
    next.triangles.clear();
    next.triangles.append(src.triangles);
    cage::copy(dst,next);
    return "";
}

// Simultaneous one-ring smoothing in the local tangent plane. Each step
// projects back to the source before the following iteration can read it.
fn relax(m: cage::Model&, r: Report&, w: const World&, tree: const Tree&,
         cfg: Relax = Relax {}, locks: const cage::Pair[:] = [], pinned: const i64[:] = []) -> const u8[:] {
    r = Report {};
    if !m.ready || !valid(cfg.limits) || cfg.iterations < 1 || cfg.iterations > 256 ||
       !(cfg.strength > 0 && cfg.strength <= 1) { return "invalid relaxation settings or cage"; }
    var fixed: bool[>..] = [];
    fixed.resize(m.points.len,false);
    for id in pinned {
        if id < 0 || id >= fixed.len { return "invalid locked point"; }
        fixed[id] = true;
    }
    for pair in locks {
        if cage::find(m,pair) < 0 { return "invalid locked edge"; }
        fixed[pair.a] = true;
        fixed[pair.b] = true;
    }
    var degree: i64[>..] = [];
    degree.resize(m.points.len,0);
    for e in m.edges {
        degree[e.a]++;
        degree[e.b]++;
        if e.second < 0 && cfg.keep_boundaries { fixed[e.a] = true; fixed[e.b] = true; }
    }
    var current = cage::Model {};
    cage::copy(current,m);
    var next = cage::Model {};
    cage::copy(next,m);
    var normals: double3[>..] = [];
    var sums: double3[>..] = [];
    for iteration in cfg.iterations {
        normals.clear();
        sums.clear();
        normals.resize(current.points.len,double3_0);
        sums.resize(current.points.len,double3_0);
        for c,i in current.corners { normals[c.vertex] += current.areas[current.half[i].face]; }
        for e in current.edges {
            sums[e.a] += projection::wide(current.points[e.b]);
            sums[e.b] += projection::wide(current.points[e.a]);
        }
        for p,i in current.points {
            if fixed[i] || degree[i] == 0 { continue; }
            if normals[i] == double3_0 { r.failed_point = i; return "invalid relaxation normal"; }
            let n = normalize(normals[i]);
            let delta = sums[i]/degree[i]-projection::wide(p);
            let q = projection::wide(p)+(delta-n*dot(n,delta))*cfg.strength;
            let anchor = Anchor { projection::narrow(q),projection::narrow(n) };
            let pin,err = snap(w,tree,anchor,cfg.limits);
            if err != "" { r.failed_point = i; return err; }
            next.points[i] = pin.p;
        }
        let issue = validate(next,current);
        if issue != "" { return issue; }
        cage::copy(current,next);
    }
    let final_check = validate(current,m);
    if final_check != "" { return final_check; }
    let error = measure(r,current,w,tree);
    if error != "" { return error; }
    for value in fixed { if value { r.locked++; } }
    cage::copy(m,current);
    return "";
}
