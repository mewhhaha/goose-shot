namespace cage;
import .cage;

// A loop is a directed point chain. A ring is an ordered set of
// parallel rails, with every pair pointing toward the same side.
root struct Selection {
    edges: Pair[>..] = [],
    closed: bool = false,
}

root struct Remap {
    points: i64[>..] = [], // old to new, -1 for removed points
    faces: i64[>..] = [],  // both halves map to the joined face
}

fn flip(p: Pair) -> Pair { Pair { p.b,p.a } }

fn oriented(m: const Model&, p: Pair) -> i64 {
    let i = find(m,p);
    if i < 0 { return -1; }
    let e = m.edges[i];
    if e.a == p.a { e.first } else { e.second }
}

fn across(m: const Model&, p: Pair, id: i64) -> i64 {
    let e = m.edges[id];
    let border = e.second < 0;
    var c = m.heads[p.b];
    var other = -1;
    var degree = 0;
    while c >= 0 {
        let h = m.half[c];
        degree++;
        if border {
            if h.edge != id && h.twin < 0 { return m.corners[h.next].vertex; }
            let prev = m.half[h.prev];
            if prev.edge != id && prev.twin < 0 { return m.corners[h.prev].vertex; }
        } else {
            if h.twin < 0 || m.faces[h.face].count != 4 { return -1; }
            let opposite = m.half[h.twin].face;
            let a = m.half[e.first].face;
            let b = m.half[e.second].face;
            if h.face != a && h.face != b && opposite != a && opposite != b {
                other = m.corners[h.next].vertex;
            }
        }
        c = h.sibling;
    }
    return if degree == 4 { other } else { -1 };
}

fn loop_side(dst: Selection&, m: const Model&, first: Pair) -> bool {
    var p = first;
    var seen: bool[>..] = [];
    seen.resize(m.points.len,false);
    loop {
        let id = find(m,p);
        if id < 0 || seen[p.a] { return false; }
        seen[p.a] = true;
        dst.edges.push(p);
        if p.b == first.a { dst.closed = true; return true; }
        let other = across(m,p,id);
        if other < 0 { return true; }
        p = Pair { p.b,other };
    }
}

// Boundary seeds follow the boundary. An interior loop stops at poles,
// boundaries and incident non-quads rather than choosing an arbitrary fork.
fn select_loop(dst: Selection&, m: const Model&, seed: Pair) -> const u8[:] {
    var forward = Selection {};
    var backward = Selection {};
    if !loop_side(forward,m,seed) { return "missing or self-crossing edge loop"; }
    if !forward.closed && !loop_side(backward,m,flip(seed)) { return "invalid edge loop"; }
    dst.edges.clear();
    dst.closed = forward.closed;
    for i in 1..backward.edges.len { dst.edges.push(flip(backward.edges[backward.edges.len-i])); }
    dst.edges.append(forward.edges);
    return "";
}

fn ring_side(dst: Selection&, m: const Model&, seed: Pair, first: i64) -> bool {
    var c = first;
    var p = seed;
    var seen: bool[>..] = [];
    seen.resize(m.edges.len,false);
    while c >= 0 {
        let h = m.half[c];
        if m.faces[h.face].count != 4 { break; }
        if seen[h.edge] { return false; }
        seen[h.edge] = true;
        let opposite = m.half[h.next].next;
        let back = m.half[opposite];
        let q = Pair { m.corners[back.next].vertex,m.corners[opposite].vertex };
        p = if m.corners[c].vertex == p.a { q } else { flip(q) };
        if p == seed { dst.closed = true; break; }
        if p == flip(seed) { return false; }
        dst.edges.push(p);
        c = back.twin;
    }
    return true;
}

fn select_ring(dst: Selection&, m: const Model&, seed: Pair) -> const u8[:] {
    let id = find(m,seed);
    if id < 0 { return "missing ring edge"; }
    let e = m.edges[id];
    var forward = Selection {};
    var backward = Selection {};
    if !ring_side(forward,m,seed,e.first) ||
       (!forward.closed && !ring_side(backward,m,seed,e.second)) {
        return "ring reverses or crosses itself";
    }
    dst.edges.clear();
    dst.closed = forward.closed;
    for i in backward.edges.len { dst.edges.push(backward.edges[backward.edges.len-1-i]); }
    dst.edges.push(seed);
    dst.edges.append(forward.edges);
    return "";
}

fn mix_corner(a: Corner, b: Corner, v0: i64, t: f32) -> Corner {
    let n = lerp(a.normal,b.normal,t);
    Corner { v0,lerp(a.uv,b.uv,t),mesh_unit(n,float3_0),lerp(a.uv1,b.uv1,t),lerp(a.color,b.color,t) }
}

fn between(m: const Model&, c: i64, ids: const i64[:], rail: const Pair[:], t: f32) -> Corner {
    let h = m.half[c];
    let a = m.corners[c];
    let b = m.corners[h.next];
    if rail[h.edge].a == a.vertex { return mix_corner(a,b,ids[h.edge],t); }
    return mix_corner(b,a,ids[h.edge],t);
}

// Split all rails once. Each old polygon keeps its index and corner
// order on one side. The other halves follow the old faces.
fn cut(m: Model&, dst: Selection&, seed: Pair, t: f32) -> const u8[:] {
    if !(t > 0 && t < 1) { return "cut fraction must be strictly inside the edge"; }
    var ring = Selection {};
    let err = select_ring(ring,m,seed);
    if err != "" { return err; }
    if ring.edges.len < 2 { return "cut needs at least one quad"; }
    var next = Model { has_uv1: m.has_uv1,has_colors:m.has_colors };
    var tails = Model {};
    next.points.append(m.points);
    var ids: i64[>..] = [];
    var rails: Pair[>..] = [];
    ids.resize(m.edges.len,-1);
    rails.resize(m.edges.len,Pair { -1,-1 });
    for link in ring.edges {
        let id = find(m,link);
        if ids[id] >= 0 { return "cut crosses itself"; }
        ids[id] = point(next,lerp(m.points[link.a],m.points[link.b],t));
        rails[id] = link;
    }
    for f in m.faces {
        var k = -1;
        var count = 0;
        for j in f.count {
            if ids[m.half[f.first+j].edge] >= 0 {
                if k < 0 { k = j; }
                count++;
            }
        }
        let row = m.corners[f.first..f.first+f.count];
        if count == 0 { face(next,row,f.material); continue; }
        if f.count != 4 || count != 2 || k > 1 || ids[m.half[f.first+k+2].edge] < 0 {
            return "ring cut meets a non-quad or crosses a face twice";
        }
        let ab = between(m,f.first+k,ids,rails,t);
        let cd = between(m,f.first+k+2,ids,rails,t);
        var original: Corner[4] = [Corner { 0 };4];
        for c,i in row { original[i] = c; }
        original[k+1] = ab;
        original[k+2] = cd;
        face(next,original,f.material);
        face(tails,[ab,row[k+1],row[k+2],cd],f.material);
    }
    for f in tails.faces { face(next,tails.corners[f.first..f.first+4],f.material); }
    let checked = seal(next);
    if checked != "" { return checked; }
    // Orient the output so sliding to t evaluates exactly the same rails.
    let start = m.points.len;
    let left = oriented(next,Pair { start,start+1 });
    if left < 0 { return "invalid cut winding"; }
    let reverse = next.corners[next.half[left].prev].vertex != ring.edges[0].a;
    let n = ring.edges.len;
    let steps = if ring.closed { n } else { n-1 };
    dst.edges.clear();
    dst.closed = ring.closed;
    for j in steps {
        let i = if reverse { steps-1-j } else { j };
        let p = Pair { start+i,start+(i+1)%n };
        dst.edges.push(if reverse { flip(p) } else { p });
    }
    copy(m,next);
    return "";
}

root struct Band {
    rails: Pair[>..] = [],
    role: i64[>..] = [], // outgoing half-edge on the loop per touched face
}

fn rail(b: Band&, v0: i64, a: i64, c: i64) -> bool {
    let pair = Pair { a,c };
    if b.rails[v0].a >= 0 && b.rails[v0] != pair { return false; }
    b.rails[v0] = pair;
    return a != c;
}

// Check the complete one-ring before changing any position or face.
fn band(b: Band&, m: const Model&, s: const Selection&) -> bool {
    if !m.ready || s.edges.len == 0 || s.closed != (s.edges[0].a == s.edges[s.edges.len-1].b) {
        return false;
    }
    b.rails.resize(m.points.len,Pair { -1,-1 });
    b.role.resize(m.faces.len,-1);
    for p,i in s.edges {
        if i > 0 && s.edges[i-1].b != p.a { return false; }
        let c = oriented(m,p);
        if c < 0 || m.half[c].twin < 0 { return false; }
        let l = m.half[c];
        let r = m.half[l.twin];
        if m.faces[l.face].count != 4 || m.faces[r.face].count != 4 ||
           b.role[l.face] >= 0 || b.role[r.face] >= 0 { return false; }
        b.role[l.face] = c;
        b.role[r.face] = l.twin;
        if !rail(b,p.a,m.corners[l.prev].vertex,m.corners[m.half[r.next].next].vertex) ||
           !rail(b,p.b,m.corners[m.half[l.next].next].vertex,m.corners[r.prev].vertex) { return false; }
    }
    for c,i in m.corners {
        if b.rails[c.vertex].a >= 0 && b.role[m.half[i].face] < 0 { return false; }
    }
    for p in b.rails {
        if p.a >= 0 && (b.rails[p.a].a >= 0 || b.rails[p.b].a >= 0) { return false; }
    }
    return true;
}

fn slide(m: Model&, s: const Selection&, t: f32) -> const u8[:] {
    if !(t > 0 && t < 1) { return "slide fraction must be strictly inside the rails"; }
    var b = Band {};
    if !band(b,m,s) { return "slide needs a complete regular quad loop"; }
    var next = Model {};
    copy(next,m);
    for p,i in b.rails {
        if p.a >= 0 { next.points[i] = lerp(m.points[p.a],m.points[p.b],t); }
    }
    for p in s.edges {
        let id = oriented(m,p);
        let l = m.half[id];
        let r = m.half[l.twin];
        // Preserve deliberately split attributes across an existing crease.
        if m.corners[id] == m.corners[r.next] {
            let a = mix_corner(m.corners[l.prev],m.corners[m.half[r.next].next],p.a,t);
            next.corners[id] = a;
            next.corners[r.next] = a;
        }
        if m.corners[l.next] == m.corners[l.twin] {
            let c = mix_corner(m.corners[m.half[l.next].next],m.corners[r.prev],p.b,t);
            next.corners[l.next] = c;
            next.corners[l.twin] = c;
        }
    }
    return commit(m,next);
}

// Keep the earlier face's corner order. Compact points and faces, and
// return maps for callers with other selections.
fn dissolve(m: Model&, s: const Selection&, remap: Remap&) -> const u8[:] {
    var b = Band {};
    if !band(b,m,s) { return "dissolve needs a complete regular quad loop"; }
    var next = Model { has_uv1: m.has_uv1,has_colors:m.has_colors };
    var changes = Remap {};
    for v0,i in m.points {
        changes.points.push(if b.rails[i].a >= 0 { -1 } else { point(next,v0) });
    }
    let drop = "dissolve would erase a material, normal or UV seam";
    for f,i in m.faces {
        let id = b.role[i];
        var replace0 = -1;
        var replace1 = -1;
        if id >= 0 {
            let h = m.half[id];
            let back = m.half[h.twin];
            if f.material != m.faces[back.face].material || m.corners[id] != m.corners[back.next]
                || m.corners[h.next] != m.corners[h.twin] { return drop; }
            if back.face < i {
                changes.faces.push(changes.faces[back.face]);
                continue;
            }
            replace0 = m.half[back.next].next;
            replace1 = back.prev;
        }
        changes.faces.push(next.faces.len);
        next.faces.push(Face { next.corners.len,f.count,f.material });
        for j in f.first..f.first+f.count {
            var c = m.corners[j];
            if j == id { c = m.corners[replace0]; }
            else if id >= 0 && j == m.half[id].next { c = m.corners[replace1]; }
            c.vertex = changes.points[c.vertex];
            next.corners.push(c);
        }
    }
    let err = commit(m,next);
    if err != "" { return err; }
    remap.points.clear();
    remap.faces.clear();
    remap.points.append(changes.points);
    remap.faces.append(changes.faces);
    return "";
}

fn boundary(out: i64[>..]&, m: const Model&, s: const Selection&, reverse: bool) -> bool {
    let n = s.edges.len;
    if !s.closed || n < 3 { return false; }
    var seen: bool[>..] = [];
    seen.resize(m.points.len,false);
    for p,i in s.edges {
        let id = find(m,p);
        if id < 0 || m.edges[id].second >= 0 || seen[p.a] || p.b != s.edges[(i+1)%n].a { return false; }
        seen[p.a] = true;
    }
    let backward = (oriented(m,s.edges[0]) < 0) != reverse;
    for i in n { out.push(s.edges[if backward { (n-i)%n } else { i }].a); }
    return true;
}

// Orient cuffs against each other. Anchor both at their selected starts
// and offset the second, wrapping negative and positive twists.
fn bridge(m: Model&, added: i64[>..]&, a: const Selection&, b: const Selection&,
          twist: i64 = 0, material: i64 = -1) -> const u8[:] {
    var side0: i64[>..] = [];
    var side1: i64[>..] = [];
    let n = a.edges.len;
    if !m.ready || material < -1 || n != b.edges.len || !boundary(side0,m,a,false)
        || !boundary(side1,m,b,true) { return "expected two compatible open boundary loops"; }
    var next = Model {};
    copy(next,m);
    let offset = (twist%n+n)%n;
    for i in n {
        let j = (i+offset)%n;
        let x = oriented(m,Pair { side0[i],side0[(i+1)%n] });
        let y = oriented(m,Pair { side1[(j+1)%n],side1[j] });
        if x < 0 || y < 0 { return "invalid cuff orientation"; }
        let slot = if material < 0 { m.faces[m.half[x].face].material } else { material };
        face(next,[m.corners[m.half[x].next],m.corners[x],m.corners[m.half[y].next],m.corners[y]],slot);
    }
    let first = m.faces.len;
    let err = commit(m,next);
    if err != "" { return err; }
    added.clear();
    for i in first..m.faces.len { added.push(i); }
    return "";
}
