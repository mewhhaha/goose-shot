namespace lod;
import .lod_quadric;

fn blend(a: Sample, b: Sample, t: f32) -> Sample {
    if t == 0 { return a; }
    if t == 1 { return b; }
    let rate: f64 = t;
    let p = shell::wide(a.p)+(shell::wide(b.p)-shell::wide(a.p))*rate;
    let color = a.color*(1-t)+b.color*t;
    let tint = float4 { min(color.x,1.0),min(color.y,1.0),min(color.z,1.0),min(color.w,1.0) };
    Sample { v(p.x as f32,p.y as f32,p.z as f32),mesh_unit(lerp(a.n,b.n,t),a.n),
             a.uv*(1-t)+b.uv*t,a.uv1*(1-t)+b.uv1*t,tint }
}

// The links of a and b must intersect in just the two opposite vertices.
// A tetrahedron also has the opposite edge in both links, so reject it.
fn link(s: State&, a: i32, b: i32) -> bool {
    s.stamp++;
    var i = s.points[a].head;
    var degree_a = 0;
    var degree_b = 0;
    var common = 0;
    var edge = false;
    while i >= 0 {
        let v0 = s.corners[next(i)].vertex;
        if v0 == b { edge = true; }
        s.marks[v0] = s.stamp;
        degree_a++;
        i = s.corners[i].after;
    }
    if !edge { return false; }
    i = s.points[b].head;
    while i >= 0 {
        if s.marks[s.corners[next(i)].vertex] == s.stamp { common++; }
        degree_b++;
        i = s.corners[i].after;
    }
    common == 2 && degree_a >= 3 && degree_b >= 3 && degree_a+degree_b > 6
}

fn oriented(a: float2, b: float2, c: float2, p: float2) -> bool {
    let edge = double2 { c.x,c.y }-double2 { b.x,b.y };
    let old = double2 { a.x,a.y }-double2 { b.x,b.y };
    let changed = double2 { p.x,p.y }-double2 { b.x,b.y };
    let before = edge.x*old.y-edge.y*old.x;
    let after = edge.x*changed.y-edge.y*changed.x;
    before == 0 || before*after > 0
}

fn accepts(s: State&, cfg: Settings, a: i32, b: i32, value: Sample) -> bool {
    if !link(s,a,b) { s.rejected.topology++; return false; }
    for id in [a,b] {
        let old = s.points[id].value;
        var i = s.points[id].head;
        while i >= 0 {
            let x = s.corners[next(i)].vertex;
            let y = s.corners[prev(i)].vertex;
            if x != a && x != b && y != a && y != b {
                let left = s.points[x].value;
                let right = s.points[y].value;
                let edge = shell::wide(right.p)-shell::wide(left.p);
                let before = cross(edge,shell::wide(old.p)-shell::wide(left.p));
                let after = cross(edge,shell::wide(value.p)-shell::wide(left.p));
                if !shell::valid(cross(left.p-value.p,right.p-value.p)) ||
                   dot(after,s.original[i/3]) <= 0 || dot(before,after) <= 0 {
                    s.rejected.winding++;
                    return false;
                }
                if cfg.preserve_uv_winding && (!oriented(old.uv,left.uv,right.uv,value.uv) ||
                   !oriented(old.uv1,left.uv1,right.uv1,value.uv1)) {
                    s.rejected.uv++;
                    return false;
                }
            }
            i = s.corners[i].after;
        }
    }
    return true;
}

fn collapse(s: State&, a: i32, b: i32, value: Sample) {
    var i = s.points[b].head;
    while i >= 0 {
        let after = s.corners[i].after;
        let x = next(i);
        let y = prev(i);
        detach(s,i);
        if s.corners[x].vertex == a || s.corners[y].vertex == a {
            detach(s,x);
            detach(s,y);
            s.count--;
        } else { attach(s,i,a); }
        i = after;
    }
    s.points[b].revision++;
    s.points[a].revision++;
    s.points[a].value = value;
    s.points[a].error = combine(s.points[a].error,s.points[b].error);
    // Each new incident edge is outgoing exactly once. Old heap entries
    // are discarded by the revision check without touching unrelated costs.
    i = s.points[a].head;
    while i >= 0 {
        offer(s,a,s.corners[next(i)].vertex);
        i = s.corners[i].after;
    }
}

fn candidates(s: State&, alternatives: bool) {
    for c,i in s.corners {
        if c.vertex < 0 { continue; }
        let b = s.corners[next(i as i32)].vertex;
        if c.vertex >= b { continue; }
        if alternatives {
            for t in [0.0,0.5,1.0] { offer(s,c.vertex,b,t); }
        } else { offer(s,c.vertex,b); }
    }
}

fn reduce(s: State&, cfg: Settings, budget: i64) -> Status {
    s.rejected = Rejections {};
    var last = s.count+1;
    var alternatives = false;
    while s.count > budget {
        if s.queue.len == 0 {
            // An earlier rejected edge can become legal after an adjacent
            // contraction even when its endpoints did not move.
            // If all optimal placements flip a face, try endpoints and
            // midpoints in quadric cost order before giving up.
            if last == s.count && (alternatives || s.rejected.winding+s.rejected.uv == 0) {
                return Status.Constrained;
            }
            alternatives = last == s.count;
            candidates(s,alternatives);
            if s.queue.len == 0 { return Status.Locked; }
            last = s.count;
        }
        let c = pop(s.queue);
        if c.rev_a != s.points[c.a].revision || c.rev_b != s.points[c.b].revision { continue; }
        let value = blend(s.points[c.a].value,s.points[c.b].value,c.fraction);
        if accepts(s,cfg,c.a,c.b,value) { collapse(s,c.a,c.b,value); }
    }
    return Status.Reached;
}

fn reason(status: Status) -> const u8[:] {
    match status {
        Reached => { return "within triangle budget"; },
        Locked => { return "all remaining edges touch a boundary, seam, crease or pinned vertex"; },
        Constrained => { return "remaining collapses would change topology or flip a triangle or UV chart"; },
    }
}

fn snapshot(out: Chain&, s: const State&, m: const Mesh&, slots: const i64[:], budget: i64, status: Status) {
    let start = out.positions.len;
    let first = out.faces.len;
    let full = out.levels.len == 0;
    var map: i32[>..] = [];
    map.resize(s.points.len,-1);
    for &p,i in s.points {
        if !full && p.head < 0 { continue; }
        map[i] = out.positions.len as i32;
        out.positions.push(p.value.p);
        out.normals.push(p.value.n);
        out.uvs.push(p.value.uv);
        if m.uvs1.len > 0 { out.uvs1.push(p.value.uv1); }
        if m.colors.len > 0 { out.colors.push(p.value.color); }
    }
    for i in m.faces.len {
        let c = i*3;
        let a = s.corners[c].vertex;
        if a < 0 { continue; }
        out.faces.push(int3 { map[a],map[s.corners[c+1].vertex],map[s.corners[c+2].vertex] });
        out.source_faces.push(i as i32);
        out.materials.push(if slots.len == 0 { 0 } else { slots[i] });
    }
    let range = MeshRange { start,out.positions.len-start,first,s.count,m.uvs1.len > 0,m.colors.len > 0 };
    out.levels.push(Level { range,budget,status,s.rejected });
}

// Targets are descending upper bounds relative to the original mesh.
// Include a complete untouched copy as level zero.
fn build(out: Chain&, m: const Mesh&, targets: const Target[:], cfg: Settings = Settings {},
         materials: const i64[:] = []) -> const u8[:] {
    if targets.len == 0 || targets.len > 64 { return "expected 1 to 64 LOD targets"; }
    var budgets: i64[>..] = [];
    var previous = m.faces.len;
    for target in targets {
        let ratio = target.ratio;
        if !(ratio >= 0 && ratio < 1) || target.triangles < 0 ||
           (target.triangles > 0) == (ratio > 0) { return "choose one positive LOD triangle count or ratio"; }
        let n = if ratio > 0 { max(1,floor(ratio*m.faces.len) as i64) } else { target.triangles };
        if n >= previous { return "expected strictly decreasing LOD budgets"; }
        budgets.push(n);
        previous = n;
    }
    if m.positions.len > 2147483647/(targets.len+1) { return "LOD chain exceeds 32-bit vertex limit"; }
    var s = State {};
    let error = initialize(s,m,cfg,materials);
    if error != "" { return error; }
    out.levels.clear();
    out.slots.clear();
    var seen = dictionary<i64,bool> {};
    if materials.len == 0 { out.slots.push(0); }
    for id in materials { if seen.insert(id,true) { out.slots.push(id); } }
    out.positions.clear();
    out.normals.clear();
    out.uvs.clear();
    out.uvs1.clear();
    out.colors.clear();
    out.faces.clear();
    out.materials.clear();
    out.source_faces.clear();
    out.features = s.features;
    snapshot(out,s,m,materials,m.faces.len,Status.Reached);
    for budget in budgets {
        let status = reduce(s,cfg,budget);
        snapshot(out,s,m,materials,budget,status);
    }
    return "";
}

// Copy one entire local mesh or one compact draw for a material slot.
fn extract(dst: Mesh&, chain: const Chain&, level: i64, material: i64 = -1) -> const u8[:] {
    if level < 0 || level >= chain.levels.len || material < -1 { return "invalid LOD level or material"; }
    let range = chain.levels[level].range;
    let err = asset::check_mesh(chain,range);
    if err != "" { return err; }
    if material < 0 { asset::copy_part(dst,chain,range); return ""; }
    if chain.materials.len != chain.faces.len { return "LOD materials are out of sync"; }
    var mesh = Mesh {};
    var ids: i32[>..] = [];
    ids.resize(range.vertex_count,-1);
    let base = range.first_vertex;
    for i in range.first_face..range.first_face+range.face_count {
        if chain.materials[i] != material { continue; }
        let f = chain.faces[i];
        for id in [f.x,f.y,f.z] {
            if ids[id-base] >= 0 { continue; }
            ids[id-base] = mesh.positions.len as i32;
            mesh.positions.push(chain.positions[id]);
            mesh.normals.push(chain.normals[id]);
            mesh.uvs.push(chain.uvs[id]);
            if range.has_uv1 { mesh.uvs1.push(chain.uvs1[id]); }
            if range.has_color { mesh.colors.push(chain.colors[id]); }
        }
        mesh.faces.push(int3 { ids[f.x-base],ids[f.y-base],ids[f.z-base] });
    }
    if mesh.faces.len == 0 { return "empty LOD material slot"; }
    asset::copy_part(dst,mesh,asset::whole_mesh(mesh));
    return "";
}
