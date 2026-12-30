// Planar sectors of a welded triangle mesh. Internal triangulation edges
// do not constrain an offset, including across existing UV or color splits.
namespace bevel;
import .solidify;
import .cage;
import dictionary;

struct Settings {
    width: f32,
    segments: i64 = 2,
    angle: f32 = 30,
    material: i64 = -1, // optional override for new strips and corners
}

enum Kind { Panel, Strip, Corner }

struct Face {
    kind: Kind,
    source: i64,   // original triangle supplying the surface attributes
    material: i64,
    edge: cage::Pair = cage::Pair { -1,-1 },
}

root struct Report {
    selected: cage::Pair[>..] = [],
    faces: Face[>..] = [],
    failed_edge: cage::Pair = cage::Pair { -1,-1 },
    conflict: cage::Pair = cage::Pair { -1,-1 },
    failed_face: i64 = -1,
}

struct Joint {
    spokes: i64 = 0,
    selected: i64 = 0,
    edge: i64 = -1,
    boundary: bool = false,
    center: double3 = double3_0,
    normal: double3 = double3_0,
    count: i64 = 0,
}

struct Region {
    root: i64 = -1,
    last: i64 = -1,
    point: float3 = float3_0,
    arc: i64 = -1,
    reverse: bool = false,
    start: i64 = 0,
    end: i64 = 0,
}

struct Arc {
    a: float3,
    b: float3,
    control: double3,
    weight: f64,
}

root struct Plan {
    mode: u8[>..] = [], // 0 coplanar, 1 untouched, 2 selected
    joints: Joint[>..] = [],
    sectors: Region[>..] = [],
    arcs: Arc[>..] = [], // two per selected edge
    start: i64[>..] = [],
}

fn pair(e: cage::Edge) -> cage::Pair { cage::Pair { e.a,e.b } }

fn fail(r: Report&, m: const cage::Model&, edge: i64, other: i64 = -1) {
    if edge >= 0 { r.failed_edge = pair(m.edges[edge]); }
    if other >= 0 && other != edge { r.conflict = pair(m.edges[other]); }
}

fn model(m: cage::Model&, ids: i64[>..]&, src: const Mesh&, materials: const i64[:]) -> const u8[:] {
    let issue = asset::check_mesh(src,asset::whole_mesh(src));
    if issue != "" { return issue; }
    if src.faces.len > 1<<29 || src.positions.len > 2147483647 { return "bevel input exceeds index limit"; }
    if materials.len != 0 && materials.len != src.faces.len { return "expected one material per triangle"; }
    m.has_uv1 = src.uvs1.len > 0;
    m.has_colors = src.colors.len > 0;
    var welded = dictionary<shell::Position,i64> {};
    for p,i in src.positions {
        ids.push(get_or_insert(welded,shell::Position { p },i));
        cage::point(m,p);
    }
    for f,i in src.faces {
        var row: cage::Corner[..3] = [];
        for j in [f.x,f.y,f.z] {
            let light = if m.has_uv1 { src.uvs1[j] } else { float2_0 };
            let tint = if m.has_colors { src.colors[j] } else { float4_1 };
            row.push(cage::Corner { ids[j],src.uvs[j],src.normals[j],light,tint });
        }
        cage::face(m,row,if materials.len == 0 { 0 } else { materials[i] });
    }
    return cage::seal(m);
}

fn choose(p: Plan&, r: Report&, m: const cage::Model&, ids: const i64[:], cfg: Settings,
          edges: const cage::Pair[:]) -> const u8[:] {
    let degrees: f64 = cfg.angle;
    // Imported or rotated f32 positions can put equal-angle edges just
    // above and below a threshold. Allow one microradian at the boundary.
    let threshold = trig::cos(max(0.0,degrees*PI/180-1e-6));
    p.joints.resize(m.points.len,Joint {});
    p.start.resize(m.edges.len,-1);
    for e in m.edges {
        if e.second < 0 { p.mode.push(1); continue; }
        let a = normalize(m.areas[m.half[e.first].face]);
        let b = normalize(m.areas[m.half[e.second].face]);
        let cosine = dot(a,b);
        if cosine >= 1-1e-10 { p.mode.push(0); }
        else if edges.len == 0 && cosine <= threshold+1e-12 { p.mode.push(2); }
        else { p.mode.push(1); }
    }
    for key in edges {
        if key.a < 0 || key.a >= ids.len || key.b < 0 || key.b >= ids.len {
            r.failed_edge = key;
            return "invalid bevel edge endpoint";
        }
        let id = cage::find(m,cage::Pair { ids[key.a],ids[key.b] });
        if id < 0 || p.mode[id] != 1 || m.edges[id].second < 0 {
            r.failed_edge = key;
            return "bevel needs distinct noncoplanar edges between two panels";
        }
        p.mode[id] = 2;
    }
    for e,i in m.edges {
        if p.mode[i] == 0 { continue; }
        if p.mode[i] == 2 { r.selected.push(pair(e)); }
        for id in [e.a,e.b] {
            let joint .= p.joints[id];
            joint.spokes++;
            if e.second < 0 { joint.boundary = true; }
            if p.mode[i] == 2 { joint.selected++; joint.edge = i; }
        }
    }
    for j in p.joints {
        if j.selected == 0 { continue; }
        if (j.spokes > 3 && j.spokes != j.selected) ||
           (j.boundary && (j.spokes != 3 || j.selected != 1)) {
            fail(r,m,j.edge);
            return "unsupported partial bevel junction, split the selection or continue the intersecting edges";
        }
    }
    return "";
}

// A sector runs from a structural outgoing edge across all coplanar
// incident triangle corners to the next structural incoming edge.
fn sectors(p: Plan&, r: Report&, m: const cage::Model&, cfg: Settings) -> const u8[:] {
    p.sectors.resize(m.corners.len,Region {});
    for c,i in m.corners {
        let v0 = c.vertex;
        let joint = p.joints[v0];
        let out = m.half[i].edge;
        if joint.selected == 0 || p.mode[out] == 0 { continue; }
        var end = i;
        loop {
            p.sectors[end].root = i;
            let prev = m.half[m.half[end].prev];
            if p.mode[prev.edge] != 0 { break; }
            end = prev.twin;
        }
        let sector .= p.sectors[i];
        sector.last = end;
        let prev = m.half[end].prev;
        let entering = m.half[prev].edge;
        let offset_in = p.mode[entering] == 2;
        let offset_out = p.mode[out] == 2;
        sector.point = m.points[v0];
        if !offset_in && !offset_out { continue; }
        let origin = shell::wide(m.points[v0]);
        let before = shell::wide(m.points[m.corners[prev].vertex]);
        let after = shell::wide(m.points[m.corners[m.half[i].next].vertex]);
        let n = normalize(m.areas[m.half[i].face]);
        let a = normalize(cross(n,origin-before));
        let b = normalize(cross(n,after-origin));
        let d = dot(a,b);
        var delta = double3_0;
        if offset_in && offset_out && d > -1+1e-10 {
            delta = (a+b)*(cfg.width/(1+d));
        } else if abs(d) < 1-1e-10 {
            let axis = if offset_in { a-b*d } else { b-a*d };
            delta = axis*(cfg.width/(1-d*d));
            let ray = if offset_in { after-origin } else { before-origin };
            if dot(delta,ray) < 0 {
                fail(r,m,joint.edge,if offset_in { out } else { entering });
                return "bevel would extend past the adjacent edge at a reflex corner";
            }
        } else {
            fail(r,m,joint.edge,entering);
            return "singular bevel junction, continue the selection along the straight edge";
        }
        let q = origin+delta;
        if !asset::fits_float(q.x) || !asset::fits_float(q.y) || !asset::fits_float(q.z) {
            fail(r,m,joint.edge);
            return "bevel point exceeds coordinate precision";
        }
        sector.point = v(q.x as f32,q.y as f32,q.z as f32);
        // A nonzero f32 offset can still round to a substantially different
        // width on distant meshes. Check each selected setback after storage.
        let move = shell::wide(sector.point)-origin;
        let bad_in = offset_in && abs(dot(move,a)-cfg.width) > cfg.width*0.01;
        let bad_out = offset_out && abs(dot(move,b)-cfg.width) > cfg.width*0.01;
        if bad_in || bad_out {
            fail(r,m,if bad_in { entering } else { out });
            return "bevel width below coordinate precision";
        }
    }
    // When two strips meet across a third, untouched edge, their cuts
    // must coincide there. A mismatched miter would open a crack.
    for e,i in m.edges {
        if p.mode[i] != 1 || e.second < 0 { continue; }
        for c in [e.first,e.second] {
            let joint = p.joints[m.corners[c].vertex];
            if joint.selected != 2 || joint.spokes != 3 { continue; }
            let a = p.sectors[c].root;
            let b = p.sectors[m.half[m.half[c].twin].next].root;
            if length(p.sectors[a].point-p.sectors[b].point) > cfg.width*0.00005 {
                fail(r,m,joint.edge,i);
                return "unequal bevel cuts on an unselected edge";
            }
            p.sectors[b].point = p.sectors[a].point;
        }
    }
    return "";
}

// A rational quadratic traces a circular section through equal setbacks.
// Integer weights give identical endpoint samples in reverse traversal.
fn sample(arc: Arc, k: i64, steps: i64) -> float3 {
    if k == 0 { return arc.a; }
    if k == steps { return arc.b; }
    let i = steps-k;
    let mid = (2*i*k)*arc.weight;
    let sum = shell::wide(arc.a)*(i*i)+shell::wide(arc.b)*(k*k)+arc.control*mid;
    let q = sum/(i*i+k*k+mid);
    return v(q.x as f32,q.y as f32,q.z as f32);
}

fn arcs(p: Plan&, r: Report&, m: const cage::Model&, steps: i64) -> const u8[:] {
    for e,i in m.edges {
        if p.mode[i] != 2 { continue; }
        p.start[i] = p.arcs.len;
        let n = normalize(m.areas[m.half[e.first].face]);
        let t = normalize(m.areas[m.half[e.second].face]);
        let weight = sqrt(max(0.0,0.5+0.5*dot(n,t)));
        if weight < 1e-5 { fail(r,m,i); return "opposing bevel faces"; }
        let axis = normalize(shell::wide(m.points[e.b])-shell::wide(m.points[e.a]));
        for side in 2 {
            let id = if side == 0 { e.a } else { e.b };
            let start = if side == 0 { e.first } else { m.half[e.first].next };
            let end = if side == 0 { m.half[e.second].next } else { e.second };
            let a = p.sectors[p.sectors[start].root].point;
            let b = p.sectors[p.sectors[end].root].point;
            let joint .= p.joints[id];
            let origin = shell::wide(m.points[id]);
            var control = origin;
            if joint.selected >= 3 {
                let average = (shell::wide(a)+shell::wide(b))*0.5;
                control += axis*dot(average-origin,axis);
            }
            let shared = joint.selected == 2 && joint.spokes == 3;
            let arc = Arc { a,b,control,if shared { sqrt(0.5) } else { weight } };
            p.arcs.push(arc);
            if joint.selected >= 3 {
                for k in steps {
                    joint.center += (shell::wide(sample(arc,k,steps))+shell::wide(sample(arc,k+1,steps)))*0.5;
                    joint.count++;
                }
                joint.normal += n+t;
            }
        }
    }
    // A lone strip ending on a third panel replaces that panel's original
    // corner with the very same arc, including through triangulation seams.
    for &zone,i in p.sectors {
        if zone.last < 0 { continue; }
        let vertex = m.corners[i].vertex;
        let joint = p.joints[vertex];
        if joint.selected != 1 || joint.boundary { continue; }
        let incoming = m.half[m.half[zone.last].prev];
        if p.mode[incoming.edge] == 2 || p.mode[m.half[i].edge] == 2 { continue; }
        let id = joint.edge;
        zone.arc = p.start[id]+(if m.edges[id].a == vertex { 0 } else { 1 });
        let previous = p.sectors[p.sectors[incoming.twin].root].point;
        zone.reverse = previous != p.arcs[zone.arc].a;
    }
    return "";
}

fn angle(m: const cage::Model&, o: double3, index: i64) -> f64 {
    let a = shell::wide(m.points[m.corners[m.half[index].prev].vertex])-o;
    let b = shell::wide(m.points[m.corners[m.half[index].next].vertex])-o;
    return trig::atan2(length(cross(a,b)),dot(a,b));
}

// Divide a termination arc across the coplanar triangles in proportion
// to their corner angles. In particular a reflex end face may contain
// several diagonals. Moving all of those to one sample can cross a panel.
fn spread(p: Plan&, m: const cage::Model&, steps: i64) {
    for zone,i in p.sectors {
        if zone.arc < 0 { continue; }
        let o = shell::wide(m.points[m.corners[i].vertex]);
        var total: f64 = 0;
        var index = i;
        loop {
            let prev = m.half[index].prev;
            total += angle(m,o,index);
            if index == zone.last { break; }
            index = m.half[prev].twin;
        }
        var sum: f64 = 0;
        var end = steps;
        index = i;
        loop {
            let prev = m.half[index].prev;
            sum += angle(m,o,index);
            p.sectors[index].end = end;
            end = steps-(floor(steps*sum/total+0.5) as i64);
            p.sectors[index].start = end;
            if index == zone.last { break; }
            index = m.half[prev].twin;
        }
    }
}
