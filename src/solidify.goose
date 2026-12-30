// Give a triangle sheet thickness without splitting its geometry at UV seams.
import .mesh_parts;
import .trig;
import dictionary;

struct shell::Position { p: float3 }
fn shell::hash(k: shell::Position) -> u64 {
    hash_combine(hash_combine(::hash(k.p.x), ::hash(k.p.y)), ::hash(k.p.z))
}

struct shell::Point {
    sum: double3 = double3_0,
    first: i32 = -1,
    count: i32 = 0,
    next: i32 = -1, // directed boundary loop, if any
}

struct shell::Corner { vertex: i32, twin: i32 = -1 }

fn shell::wide(p: float3) -> double3 { double3 { p.x,p.y,p.z } }

fn shell::normal(n: double3) -> float3 {
    let len = length(n);
    if len == 0.0 { return float3_0; }
    v((n.x/len) as f32, (n.y/len) as f32, (n.z/len) as f32)
}

// Canonical indices are used only for topology and displacements. Each
// original index keeps its own UV and shading normal on both surfaces.
fn shell::topology(m: const Mesh&, ids: i32[>..]&, points: shell::Point[:]) -> const u8[:] {
    var positions = dictionary<shell::Position,i32> {};
    for p,i in m.positions {
        ids.push(get_or_insert(positions,shell::Position { p },i as i32));
    }
    var corners: shell::Corner[>..] = [];
    var edges = dictionary<i64,i32> {};
    for f in m.faces {
        let group = [ids[f.x],ids[f.y],ids[f.z]];
        let a = wide(m.positions[f.x]);
        let b = wide(m.positions[f.y]);
        let c = wide(m.positions[f.z]);
        let vectors = [b-a,c-b,a-c];
        let normal = cross(b-a,c-a);
        let area = length(normal);
        if area == 0.0 { return "solidify found a degenerate triangle"; }
        // Corner angles keep a planar quad's contribution independent of
        // its diagonal, especially on open cylinders and folded sheets.
        for u,k in group {
            let w = group[(k+1)%3];
            let angle = trig::atan2(area,-dot(vectors[k],vectors[(k+2)%3]));
            let point .= points[u];
            point.sum += normal * (angle/area);
            let here = corners.len as i32;
            point.first = here;
            point.count++;
            let key = ((min(u,w) as i64) << 32) | max(u,w);
            let other = get_or_insert(edges,key,here);
            corners.push(shell::Corner { vertex: u });
            if other == here { continue; }
            if corners[other].twin >= 0 { return "solidify found a non-manifold edge"; }
            if corners[other].vertex != w { return "solidify needs consistent face winding"; }
            corners[other].twin = here;
            corners[here].twin = other;
        }
    }
    for corner,i in corners {
        if corner.twin >= 0 { continue; }
        let point .= points[corner.vertex];
        if point.next >= 0 { return "solidify found a branching boundary"; }
        point.first = i as i32;
        point.next = corners[if i%3 == 2 { i-2 } else { i+1 }].vertex;
    }
    // Rotate around each point by crossing the preceding edge. A single
    // manifold fan reaches every incident corner exactly once, including
    // at a boundary where the walk runs from one open edge to the other.
    for &p in points {
        if p.first < 0 { continue; }
        var corner = p.first;
        var count = 0;
        loop {
            count++;
            let prev = if corner%3 == 0 { corner+2 } else { corner-1 };
            corner = corners[prev].twin;
            if corner < 0 || corner == p.first { break; }
        }
        if count != p.count { return "solidify found a non-manifold vertex"; }
    }
    ""
}

// Match the renderer's cutoff so no wall or face disappears at bake time.
fn shell::valid(n: float3) -> bool {
    let area2 = length_sq(n);
    area2 > 1.0e-30 && is_finite(area2)
}

// Give the rim its own normals and one UV strip per boundary loop. The
// loop follows the front face winding, so each wall reverses its top edge.
fn shell::walls(out: Mesh&, source: const float3[:], points: shell::Point[:]) -> bool {
    let n = source.len;
    for start in n {
        if points[start].next < 0 { continue; }
        var total: f64 = 0.0;
        var i = start;
        loop {
            let j = points[i].next;
            total += length(wide(source[j])-wide(source[i]));
            i = j;
            if i == start { break; }
        }
        var distance: f64 = 0.0;
        loop {
            let j = points[i].next;
            points[i].next = -1;
            let left = (distance/total) as f32;
            distance += length(wide(source[j])-wide(source[i]));
            let right = (distance/total) as f32;
            let a = out.positions[i];
            let b = out.positions[i+n];
            let c = out.positions[j];
            let d = out.positions[j+n];
            let left_face = cross(b-a,c-a);
            let right_face = cross(b-c,d-c);
            if !valid(left_face) || !valid(right_face) { return false; }
            let u = normalize(left_face);
            let w = normalize(right_face);
            if dot(u,w) <= 0.0 { return false; }
            let at = out.positions.len as i32;
            out.positions.append([a,b,c,d]);
            out.normals.append([u,u,w,w]);
            out.uvs.append([float2 { left,0 },float2 { left,1 },float2 { right,0 },float2 { right,1 }]);
            if out.uvs1.len > 0 { out.uvs1.resize(out.positions.len,float2_0); }
            if out.colors.len > 0 {
                // Pick the actual two corners of this edge, including color seams.
                let corner = points[i].first;
                let face = out.faces[corner/3];
                let idx = [face.x,face.y,face.z];
                let l = out.colors[idx[corner%3]];
                let r = out.colors[idx[(corner+1)%3]];
                out.colors.append([l,l,r,r]);
            }
            out.faces.push(int3 { at,at+1,at+2 });
            out.faces.push(int3 { at+2,at+1,at+3 });
            i = j;
            if i == start { break; }
        }
    }
    true
}

fn shell::area(p: const float3[:], f: int3) -> float3 {
    cross(p[f.y]-p[f.x],p[f.z]-p[f.x])
}

// Thicken an open mesh, closing its boundary loops with textured walls.
// Offset -1 keeps the original front, +1 keeps the original back.
// Returns an empty string on success. An error leaves the mesh unchanged.
fn solidify(m: Mesh&, thickness: f32, offset: f32 = 0.0) -> const u8[:] {
    if !is_finite(thickness) || thickness <= 0.0 || !(offset >= -1.0 && offset <= 1.0) {
        return "solidify needs positive thickness and an offset in [-1,1]";
    }
    let issue = asset::check_mesh(m,asset::whole_mesh(m));
    if issue.len != 0 { return issue; }
    let n = m.positions.len;
    if 2*n > 2147483647 || 3*m.faces.len > 2147483647 { return "solidify mesh too large"; }
    var points: shell::Point[>..] = [];
    points.resize(n,shell::Point {});
    var ids: i32[>..] = [];
    let problem = shell::topology(m,ids,points);
    if problem.len != 0 { return problem; }
    var count = 2*n;
    for &p in points { if p.next >= 0 { count += 4; } }
    if count > 2147483647 { return "solidify mesh too large"; }

    var out = Mesh {};
    let front = (1.0+offset)*0.5*thickness;
    let back = (offset-1.0)*0.5*thickness;
    out.positions.resize(2*n,float3_0);
    out.normals.resize(2*n,float3_0);
    for id,i in ids {
        let axis = shell::normal(points[id].sum);
        let a = m.positions[id] + axis*front;
        let b = m.positions[id] + axis*back;
        // Imported primitives can share a vertex buffer with unused slots.
        if !asset::finite(a) || !asset::finite(b) || (a == b && points[id].count > 0) {
            return "solidify cannot separate the two surfaces at this scale";
        }
        let normal = if m.normals[i] == float3_0 { axis }
                     else { shell::normal(shell::wide(m.normals[i])) };
        out.positions[i] = a;
        out.positions[i+n] = b;
        out.normals[i] = normal;
        out.normals[i+n] = -normal;
    }
    out.uvs.append(m.uvs);
    out.uvs.append(m.uvs);
    out.uvs1.append(m.uvs1);
    out.uvs1.append(m.uvs1);
    out.colors.append(m.colors);
    out.colors.append(m.colors);
    out.faces.append(m.faces);
    let base = n as i32;
    for f in m.faces {
        let inner = int3 { f.x+base,f.y+base,f.z+base };
        let normal = shell::area(m.positions,f);
        let top = shell::area(out.positions,f);
        let bottom = shell::area(out.positions,inner);
        if !shell::valid(normal) || !shell::valid(top) || !shell::valid(bottom) ||
           dot(normal,top) <= 0.0 || dot(normal,bottom) <= 0.0 {
            return "solidify would collapse or invert a face";
        }
        for i in [f.x,f.y,f.z] {
            if !(dot(normal,out.positions[i]-out.positions[i+base]) > 0.0) {
                return "solidify found a fold with no common offset direction";
            }
        }
        out.faces.push(int3 { inner.x,inner.z,inner.y });
    }
    if !shell::walls(out,m.positions,points) { return "solidify would fold a boundary wall"; }
    asset::copy_part(m,out,asset::whole_mesh(out));
    ""
}
