// Region operations on the editable polygon cage. Model and selection
// outputs are committed only after the candidate passes validation.
namespace cage;
import .cage_loops;

fn region(out: i64[>..]&, m: const Model&, seed: i64, angle_deg: f32 = 180,
          same_material: bool = true) -> const u8[:] {
    if !m.ready || seed < 0 || seed >= m.faces.len || !(angle_deg >= 0 && angle_deg <= 180) {
        return "expected a sealed cage, face index and angle in 0..180";
    }
    let limit = trig::cos(angle_deg*0.017453293);
    var seen: bool[>..] = [];
    seen.resize(m.faces.len,false);
    out.clear();
    seen[seed] = true;
    out.push(seed);
    var i = 0;
    while i < out.len {
        let id = out[i];
        let f = m.faces[id];
        let n = asset::obj_unit(m.areas[id]);
        for j in f.first..f.first+f.count {
            let neighbor = m.half[j].twin;
            if neighbor < 0 { continue; }
            let other = m.half[neighbor].face;
            if seen[other] || (same_material && f.material != m.faces[other].material) { continue; }
            if dot(n,asset::obj_unit(m.areas[other])) < limit-0.000001 { continue; }
            seen[other] = true;
            out.push(other);
        }
        i++;
    }
    return "";
}

struct Pull {
    distance: f32 = 0,
    direction: float3 = float3_0, // zero follows selected vertex normals
    inset: f32 = 0,               // inward miter distance in model units
    wall_material: i64 = -1,
}

root struct Extrusion {
    caps: i64[>..] = [],         // stable source face IDs
    walls: i64[>..] = [],        // new face IDs
    points: i64[>..] = [],       // old point -> cap point, -1 if outside
}

root struct Rim {
    chosen: bool[>..] = [],
    incoming: i64[>..] = [],     // boundary corner entering each point
    outgoing: i64[>..] = [],
    areas: double3[>..] = [],
    used: bool[>..] = [],
}

fn boundary_of(r: Rim&, m: const Model&, selection: const i64[:]) -> const u8[:] {
    if !m.ready || selection.len == 0 { return "expected a nonempty face region"; }
    r.chosen.resize(m.faces.len,false);
    for id in selection {
        if id < 0 || id >= m.faces.len || r.chosen[id] { return "missing or repeated selected face"; }
        r.chosen[id] = true;
    }
    r.incoming.resize(m.points.len,-1);
    r.outgoing.resize(m.points.len,-1);
    r.areas.resize(m.points.len,double3_0);
    r.used.resize(m.points.len,false);
    var visited: bool[>..] = [];
    visited.resize(m.faces.len,false);
    var queue: i64[>..] = [selection[0]];
    visited[selection[0]] = true;
    var border = 0;
    var index = 0;
    while index < queue.len {
        let id = queue[index];
        let face = m.faces[id];
        for c in face.first..face.first+face.count {
            let a = m.corners[c].vertex;
            let h = m.half[c];
            r.areas[a] += m.areas[id];
            r.used[a] = true;
            if h.twin >= 0 && r.chosen[m.half[h.twin].face] {
                let other = m.half[h.twin].face;
                if !visited[other] { visited[other] = true; queue.push(other); }
                continue;
            }
            let b = m.corners[h.next].vertex;
            if r.outgoing[a] >= 0 || r.incoming[b] >= 0 { return "pinched region boundary"; }
            r.outgoing[a] = c;
            r.incoming[b] = c;
            border++;
        }
        index++;
    }
    if queue.len != selection.len { return "select one connected region"; }
    if border == 0 { return "selected region has no border"; }
    return "";
}

fn caps(next: Model&, map: Extrusion&, m: const Model&, r: const Rim&, p: Pull) -> const u8[:] {
    let direction = mesh_unit(p.direction,float3_0);
    if p.direction != float3_0 && direction == float3_0 { return "invalid extrusion direction"; }
    map.points.resize(m.points.len,-1);
    for pos,i in m.points {
        if !r.used[i] { continue; }
        if r.areas[i] == double3_0 { return "ambiguous cap normal"; }
        let n = asset::obj_unit(r.areas[i]);
        var delta = (if p.direction == float3_0 { n } else { direction })*p.distance;
        let c = r.outgoing[i];
        if c >= 0 && p.inset > 0 {
            let prev = m.points[m.corners[r.incoming[i]].vertex];
            let after = m.points[m.corners[m.half[c].next].vertex];
            let a = mesh_unit(cross(n,pos-prev),float3_0);
            let b = mesh_unit(cross(n,after-pos),float3_0);
            let denom = 1+dot(a,b);
            if a == float3_0 || b == float3_0 || denom < 0.000001 { return "singular inset corner"; }
            delta += (a+b)*(p.inset/denom);
        }
        if c < 0 {
            map.points[i] = i;
            next.points[i] = pos+delta;
        } else {
            map.points[i] = point(next,pos+delta);
        }
    }
    for f,i in m.faces {
        if !r.chosen[i] { continue; }
        for j in f.first..f.first+f.count {
            let a = m.corners[j].vertex;
            let b = m.corners[m.half[j].next].vertex;
            let new_edge = next.points[map.points[b]]-next.points[map.points[a]];
            if dot(new_edge,m.points[b]-m.points[a]) <= 0 { return "extrusion would reverse a cap edge"; }
            next.corners[j].vertex = map.points[a];
        }
    }
    return "";
}

fn wall(id: i64, u: f32, t: f32, uv1: bool, color: float4) -> Corner {
    let uv = float2 { u,t };
    Corner { id,uv,float3_0,if uv1 { uv } else { float2_0 },color }
}

// One UV strip per boundary cycle. Its seam starts at the smallest ID.
fn walls(next: Model&, map: Extrusion&, m: const Model&, r: const Rim&, p: Pull) {
    var seen: bool[>..] = [];
    seen.resize(m.points.len,false);
    for edge,start in r.outgoing {
        if edge < 0 || seen[start] { continue; }
        var a = start;
        var perimeter: f64 = 0;
        loop {
            let b = m.corners[m.half[r.outgoing[a]].next].vertex;
            perimeter += length(m.points[b]-m.points[a]);
            a = b;
            if a == start { break; }
        }
        var along: f64 = 0;
        loop {
            seen[a] = true;
            let h = m.half[r.outgoing[a]];
            let b = m.corners[h.next].vertex;
            let u = (along/perimeter) as f32;
            along += length(m.points[b]-m.points[a]);
            let v0 = (along/perimeter) as f32;
            let uv1 = m.has_uv1;
            let slot = if p.wall_material >= 0 { p.wall_material } else { m.faces[h.face].material };
            let ca = m.corners[r.outgoing[a]].color;
            let cb = m.corners[h.next].color;
            let id = face(next,[wall(a,u,1,uv1,ca),wall(b,v0,1,uv1,cb),
                               wall(map.points[b],v0,0,uv1,cb),wall(map.points[a],u,0,uv1,ca)],slot);
            map.walls.push(id);
            a = b;
            if a == start { break; }
        }
    }
}

fn extrude(m: Model&, out: Extrusion&, selection: const i64[:], p: Pull) -> const u8[:] {
    if !is_finite(p.distance) || !mesh_finite(p.direction) || !is_finite(p.inset) || p.inset < 0
        || p.wall_material < -1 || (p.distance == 0 && p.inset == 0) { return "invalid pull or inset"; }
    var rim = Rim {};
    let connected = boundary_of(rim,m,selection);
    if connected != "" { return connected; }
    var next = Model {};
    copy(next,m);
    var map = Extrusion {};
    map.caps.append(selection);
    let error = caps(next,map,m,rim,p);
    if error != "" { return error; }
    walls(next,map,m,rim,p);
    let err = seal(next);
    if err != "" { return err; }
    for i in selection {
        if dot(m.areas[i],next.areas[i]) <= 0 { return "extrusion would invert the cap"; }
    }
    copy(m,next);
    out.caps.clear();
    out.walls.clear();
    out.points.clear();
    out.caps.append(map.caps);
    out.walls.append(map.walls);
    out.points.append(map.points);
    return "";
}

enum Falloff { Smooth, Linear, Sharp, Sphere, Constant }

struct Brush {
    radius: f32 = 0,
    falloff: Falloff = Falloff.Smooth,
    connected: bool = true,
    pivot: float3 = float3_0,
    move: float3 = float3_0,
    axis: float3 = float3 { 0,1,0 },
    angle: f32 = 0, // radians
    scale: float3 = float3_1,
}

struct Reach { point: i64, distance: f32 }

// A binary min-heap for the bounded multi-source shortest-path search.
fn offer(queue: Reach[>..]&, item: Reach) {
    var i = queue.len;
    queue.push(item);
    while i > 0 {
        let parent = (i-1)/2;
        if queue[parent].distance <= item.distance { break; }
        queue[i] = queue[parent];
        i = parent;
    }
    queue[i] = item;
}

fn pop_nearest(queue: Reach[>..]&) -> Reach {
    let result = queue[0];
    let last = queue[queue.len-1];
    queue.pop();
    if queue.len == 0 { return result; }
    var i = 0;
    while 2*i+1 < queue.len {
        var child = 2*i+1;
        if child+1 < queue.len && queue[child+1].distance < queue[child].distance { child++; }
        if queue[child].distance >= last.distance { break; }
        queue[i] = queue[child];
        i = child;
    }
    queue[i] = last;
    return result;
}

fn weight(x: f32, curve: Falloff) -> f32 {
    if x <= 0 { return 0; }
    match curve {
        Smooth => x*x*(3-2*x),
        Linear => x,
        Sharp => x*x,
        Sphere => sqrt(x*(2-x)),
        Constant => 1,
    }
}

fn influence(out: f32[>..]&, m: const Model&, selection: const i64[:], p: Brush) -> const u8[:] {
    if !m.ready || selection.len == 0 || !(p.radius >= 0 && is_finite(p.radius)) {
        return "invalid brush radius or point selection";
    }
    for id in selection {
        if id < 0 || id >= m.points.len { return "invalid brush point"; }
    }
    out.clear();
    out.resize(m.points.len,p.radius);
    if p.radius == 0 {
        for id in selection { out[id] = 1; }
        return "";
    }
    if p.connected {
        var queue: Reach[>..] = [];
        for id in selection {
            if out[id] > 0 { out[id] = 0; offer(queue,Reach { id,0 }); }
        }
        while queue.len > 0 {
            let item = pop_nearest(queue);
            let v0 = item.point;
            if item.distance != out[v0] { continue; }
            var c = m.heads[v0];
            while c >= 0 {
                let h = m.half[c];
                // An incoming boundary edge lacks an outgoing twin.
                for corner in [h.next,h.prev] {
                    if corner == h.prev && m.half[corner].twin >= 0 { continue; }
                    let to = m.corners[corner].vertex;
                    let d = item.distance+length(m.points[v0]-m.points[to]);
                    if d < out[to] { out[to] = d; offer(queue,Reach { to,d }); }
                }
                c = h.sibling;
            }
        }
    } else {
        for point0,i in m.points {
            for id in selection { out[i] = min(out[i],length(point0-m.points[id])); }
        }
    }
    for &d in out { d = weight(1-d/p.radius,p.falloff); }
    return "";
}

fn proportional(m: Model&, selection: const i64[:], p: Brush) -> const u8[:] {
    let axis = mesh_unit(p.axis,float3_0);
    if !mesh_finite(p.move) || !mesh_finite(p.axis) || !mesh_finite(p.pivot) || !mesh_finite(p.scale)
        || !(p.scale.x > 0 && p.scale.y > 0 && p.scale.z > 0 && abs(p.angle) <= 6.283186)
        || (p.angle != 0 && axis == float3_0) { return "invalid proportional transform"; }
    var weights: f32[>..] = [];
    let err = influence(weights,m,selection,p);
    if err != "" { return err; }
    var next = Model {};
    copy(next,m);
    for w,i in weights {
        if w <= 0 { continue; }
        // Keep a small positive scale at full strength. Subtracting one
        // from it first can round a valid thin feature down to zero.
        let scale = float3_1*(1-w)+p.scale*w;
        let q = if p.angle == 0 { floatq_identity } else { spin(axis,w*p.angle) };
        var pos = m.points[i];
        if scale != float3_1 || p.angle != 0 {
            pos = p.pivot+rotate(q,(pos-p.pivot)*scale);
        }
        next.points[i] = pos+p.move*w;
        var c = m.heads[i];
        while c >= 0 {
            let n = m.corners[c].normal;
            if n != float3_0 {
                let inv = double3 { n.x,n.y,n.z }/double3 { scale.x,scale.y,scale.z };
                next.corners[c].normal = rotate(q,asset::obj_unit(inv));
            }
            c = m.half[c].sibling;
        }
    }
    return commit(m,next);
}

struct Mirror {
    origin: float3 = float3_0,
    normal: float3 = float3 { 1,0,0 },
    weld: bool = true,
    tolerance: f32 = 0.00001,
}

fn mirror(m: Model&, out: Remap&, plane: Mirror = Mirror {}) -> const u8[:] {
    let n = mesh_unit(plane.normal,float3_0);
    if !m.ready || !mesh_finite(plane.origin) || n == float3_0 ||
       !(plane.tolerance >= 0 && is_finite(plane.tolerance)) { return "invalid mirror plane or cage"; }
    var next = Model {};
    copy(next,m);
    var map = Remap {};
    var positive = false;
    var negative = false;
    for p,i in m.points {
        let d = dot(p-plane.origin,n);
        if plane.weld && abs(d) <= plane.tolerance {
            next.points[i] = p-n*d;
            map.points.push(i);
        } else {
            positive = positive || d > 0;
            negative = negative || d < 0;
            map.points.push(point(next,p-n*(2*d)));
        }
    }
    if plane.weld && positive && negative { return "welding requires a cage on one side of the plane"; }
    for f in m.faces {
        var shared = true;
        map.faces.push(next.faces.len);
        next.faces.push(Face { next.corners.len,f.count,f.material });
        for i in f.count {
            var c = m.corners[f.first+f.count-1-i];
            let id = map.points[c.vertex];
            shared = shared && id == c.vertex;
            c.vertex = id;
            c.normal -= n*(2*dot(n,c.normal));
            next.corners.push(c);
        }
        if shared { return "remove the center face before welding the mirror"; }
    }
    let err = commit(m,next);
    if err != "" { return err; }
    out.points.clear();
    out.faces.clear();
    out.points.append(map.points);
    out.faces.append(map.faces);
    return "";
}
