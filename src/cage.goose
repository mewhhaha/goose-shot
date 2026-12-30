// Polygon cage. A logical point owns a position and each face corner owns
// its shading data. A half-edge starts at the corresponding corner.
namespace cage;
import .mesh;
import .asset_obj;
import .textures;
import dictionary;

struct Pair { a: i64, b: i64 }
struct Face { first: i64, count: i64, material: i64 = 0 }
struct Corner {
    vertex: i64,
    uv: float2 = float2_0,
    normal: float3 = float3_0, // zero derives a smooth vertex normal
    uv1: float2 = float2_0,
    color: float4 = float4_1,
}
struct Half {
    face: i64, prev: i64, next: i64, edge: i64,
    sibling: i64,              // next outgoing corner at this point
    twin: i64 = -1,            // opposite corner along this edge
}
struct Edge { a: i64, b: i64, first: i64, second: i64 = -1 }

root struct Model {
    points: float3[>..] = [],
    faces: Face[>..] = [],
    corners: Corner[>..] = [],
    has_uv1: bool = false,
    has_colors: bool = false,
    // Derived adjacency and tessellation. Rebuild with seal after an
    // author changes the public arrays. Edits do this automatically.
    ready: bool = false,
    heads: i64[>..] = [],
    half: Half[>..] = [],
    edges: Edge[>..] = [],
    areas: double3[>..] = [],
    triangles: int3[>..] = [], // indices into corners only
}

root struct RenderMap {
    vertices: i64[>..] = [],   // render vertex -> logical point
    faces: i64[>..] = [],      // render triangle -> polygon
    materials: i64[>..] = [],  // one material slot per triangle
}

fn hash(e: Pair) -> u64 { hash_combine(::hash(e.a),::hash(e.b)) }

fn hash(c: Corner) -> u64 {
    var h = ::hash(c.vertex);
    for f in [c.uv.x,c.uv.y,c.normal.x,c.normal.y,c.normal.z,c.uv1.x,c.uv1.y,c.color.x,c.color.y,c.color.z,c.color.w] {
        h = hash_combine(h,::hash(f));
    }
    return h;
}

fn point(m: Model&, p: float3) -> i64 {
    m.ready = false;
    m.points.push(p);
    return m.points.len-1;
}

fn face(m: Model&, corners: const Corner[:], material: i64 = 0) -> i64 {
    m.ready = false;
    m.faces.push(Face { m.corners.len,corners.len,material });
    m.corners.append(corners);
    return m.faces.len-1;
}

fn quad(m: Model&, a: i64, b: i64, c: i64, d: i64, material: i64 = 0) -> i64 {
    face(m,[Corner { a },Corner { b },Corner { c },Corner { d }],material)
}

fn copy(dst: Model&, src: const Model&) {
    dst.points.clear();
    dst.faces.clear();
    dst.corners.clear();
    dst.heads.clear();
    dst.half.clear();
    dst.edges.clear();
    dst.areas.clear();
    dst.triangles.clear();
    dst.has_uv1 = src.has_uv1;
    dst.has_colors = src.has_colors;
    dst.ready = src.ready;
    dst.points.append(src.points);
    dst.faces.append(src.faces);
    dst.corners.append(src.corners);
    if src.ready {
        dst.heads.append(src.heads);
        dst.half.append(src.half);
        dst.edges.append(src.edges);
        dst.areas.append(src.areas);
        dst.triangles.append(src.triangles);
    }
}

// Check each vertex has exactly one connected fan. Start an open fan
// at its unique outgoing boundary and traverse incoming twins.
fn disconnected_vertex(m: const Model&) -> i64 {
    for head,i in m.heads {
        if head < 0 { continue; }
        var c = head;
        var count = 0;
        var start = -1;
        while c >= 0 {
            count++;
            if m.half[c].twin < 0 {
                if start >= 0 { return i; }
                start = c;
            }
            c = m.half[c].sibling;
        }
        if start < 0 { start = head; }
        c = start;
        loop {
            count--;
            c = m.half[m.half[c].prev].twin;
            if c < 0 || c == start { break; }
            if count <= 0 { return i; }
        }
        if count != 0 { return i; }
    }
    return -1;
}

fn fans(m: const Model&) -> bool { disconnected_vertex(m) < 0 }

fn seal(m: Model&) -> const u8[:] {
    m.ready = false;
    if m.faces.len == 0 || m.corners.len > 2147483647 { return "expected an indexed polygon cage"; }
    for p in m.points { if !mesh_finite(p) { return "non-finite logical point"; } }
    m.edges.clear();
    m.half.clear();
    m.heads.clear();
    m.heads.resize(m.points.len,-1);
    m.areas.clear();
    m.triangles.clear();
    var seen: i64[>..] = [];
    seen.resize(m.points.len,-1);
    var index = dictionary<Pair,i64> {};
    var poly = Scene {};
    var ids: i32[>..] = [];
    for f,i in m.faces {
        if f.first != m.half.len || f.count < 3 || f.count > m.corners.len-f.first || f.material < 0 {
            return "invalid cage polygon range or material";
        }
        ids.clear();
        for j in f.count {
            let at = f.first+j;
            let c = m.corners[at];
            let a = c.vertex;
            if a < 0 || a >= m.points.len || seen[a] == i || !texture::finite2(c.uv)
                || !texture::finite2(c.uv1) || !mesh_finite(c.normal) || !valid_color(c.color) {
                return "invalid or repeated polygon corner";
            }
            seen[a] = i;
            let next = f.first+(j+1)%f.count;
            let prev = f.first+(j+f.count-1)%f.count;
            let b = m.corners[next].vertex;
            if b < 0 || b >= m.points.len || m.points[a] == m.points[b] { return "collapsed cage edge"; }
            let key = Pair { min(a,b),max(a,b) };
            let edge = index.get_or_insert(key,m.edges.len);
            var h = Half { i,prev,next,edge,m.heads[a] };
            if edge == m.edges.len {
                m.edges.push(Edge { a,b,at });
            } else {
                let e .= m.edges[edge];
                if e.second >= 0 { return "nonmanifold cage edge"; }
                if e.a == a { return "inconsistent edge winding"; }
                e.second = at;
                h.twin = e.first;
                m.half[e.first].twin = at;
            }
            m.half.push(h);
            m.heads[a] = at;
            ids.push(at as i32);
            poly.positions.push(m.points[a]);
        }
        let area = asset::obj_area(poly,ids);
        if area == double3_0 || !asset::polygon(poly,ids,area) { return "collapsed or invalid cage polygon"; }
        m.areas.push(area);
    }
    if m.half.len != m.corners.len { return "unowned cage corners"; }
    if !fans(m) { return "nonmanifold vertex fan"; }
    m.triangles.append(poly.faces);
    m.ready = true;
    return "";
}

fn commit(m: Model&, next: Model&) -> const u8[:] {
    let err = seal(next);
    if err == "" { copy(m,next); }
    return err;
}

// Selections use endpoints rather than the transient adjacency index.
fn find(m: const Model&, pair: Pair) -> i64 {
    if !m.ready || pair.a < 0 || pair.a >= m.points.len { return -1; }
    var c = m.heads[pair.a];
    while c >= 0 {
        let h = m.half[c];
        if m.corners[h.next].vertex == pair.b { return h.edge; }
        if m.corners[h.prev].vertex == pair.b { return m.half[h.prev].edge; }
        c = h.sibling;
    }
    return -1;
}

fn triangulate(dst: Mesh&, map: RenderMap&, m: const Model&, flat: bool = false) -> const u8[:] {
    if !m.ready { return "seal the cage before triangulation"; }
    dst.positions.clear();
    dst.normals.clear();
    dst.uvs.clear();
    dst.uvs1.clear();
    dst.colors.clear();
    dst.faces.clear();
    map.vertices.clear();
    map.materials.clear();
    map.faces.clear();
    var sums: double3[>..] = [];
    sums.resize(m.points.len,double3_0);
    for c,i in m.corners { sums[c.vertex] += m.areas[m.half[i].face]; }
    var split = dictionary<Corner,i64> {};
    var ids: i32[>..] = [];
    for src,i in m.corners {
        var c = src;
        let v0 = c.vertex;
        if !m.has_colors { c.color = float4_1; }
        if c.normal == float3_0 {
            let area = if flat || sums[v0] == double3_0 { m.areas[m.half[i].face] } else { sums[v0] };
            c.normal = asset::obj_unit(area);
        } else {
            c.normal = asset::obj_unit(double3 { c.normal.x,c.normal.y,c.normal.z });
        }
        let idx = split.get_or_insert(c,dst.positions.len);
        if idx == dst.positions.len {
            dst.positions.push(m.points[v0]);
            dst.uvs.push(c.uv);
            if m.has_uv1 { dst.uvs1.push(c.uv1); }
            if m.has_colors { dst.colors.push(c.color); }
            dst.normals.push(c.normal);
            map.vertices.push(v0);
        }
        ids.push(idx as i32);
    }
    for t in m.triangles {
        dst.faces.push(int3 { ids[t.x],ids[t.y],ids[t.z] });
        let f = m.half[t.x].face;
        map.faces.push(f);
        map.materials.push(m.faces[f].material);
    }
    return "";
}

// Geometry-only OBJ import. Keep v, vt and vn indices independent and
// retain polygon order. Each distinct usemtl receives a local numeric slot.
fn from_obj(m: Model&, data: const u8[:]) -> const u8[:] {
    var next = Model {};
    var uv: float2[>..] = [];
    var normals: float3[>..] = [];
    var row: Corner[>..] = [];
    var names: Pair[>..] = [];
    var slot = 0;
    var cursor = 0;
    while cursor < data.len {
        let begin = cursor;
        while cursor < data.len && data[cursor] != '\n' && data[cursor] != '\r' { cursor++; }
        let line = data[begin..cursor];
        cursor++;
        var at = 0;
        let tag = asset::token(line,at);
        if tag == "v" || tag == "vt" || tag == "vn" {
            let x,ox = parse_flt(asset::token(line,at));
            let y,oy = parse_flt(asset::token(line,at));
            if !ox || !oy || !asset::fits_float(x) || !asset::fits_float(y) { return "invalid OBJ coordinates"; }
            if tag == "vt" {
                uv.push(float2 { x as f32,(1-y) as f32 });
            } else {
                let z,oz = parse_flt(asset::token(line,at));
                if !oz || !asset::fits_float(z) { return "invalid OBJ vertex"; }
                if tag == "v" { point(next,v(x as f32,y as f32,z as f32)); }
                else { normals.push(v(x as f32,y as f32,z as f32)); }
            }
        } else if tag == "usemtl" {
            // Material names may contain spaces. Reading only the first
            // word can silently remove a seam between distinct slots.
            while at < line.len && is_space(line[at]) { at++; }
            let first = at;
            while at < line.len && line[at] != '#' { at++; }
            while at > first && is_space(line[at-1]) { at--; }
            let name = line[first..at];
            if name.len == 0 { return "expected OBJ material name"; }
            slot = -1;
            for r,i in names { if data[r.a..r.b] == name { slot = i+1; break; } }
            if slot == -1 {
                names.push(Pair { begin+first,begin+at });
                slot = names.len;
            }
        } else if tag == "f" {
            row.clear();
            loop {
                let field = asset::token(line,at);
                if field.len == 0 { break; }
                let obj,ok = asset::obj_corner(field,next.points.len,uv.len,normals.len);
                if !ok { return "invalid OBJ polygon indices"; }
                let tex = if obj.uv >= 0 { uv[obj.uv] } else { float2_0 };
                let normal = if obj.n >= 0 { normals[obj.n] } else { float3_0 };
                row.push(Corner { obj.p,tex,normal });
            }
            face(next,row,slot);
        }
    }
    return commit(m,next);
}

struct Section { center: float3, radius: f32 }

// Append a Y-up open tube. Use the same point on both sides of the
// longitudinal UV seam. Each section occupies a consecutive row of IDs.
fn tube(m: Model&, sections: const Section[:], sides: i64 = 12, material: i64 = 0) -> const u8[:] {
    if sections.len < 2 || sides < 3 || sides > 65536 || sections.len > 16777216/sides || material < 0 {
        return "invalid cage tube dimensions";
    }
    for p,i in sections {
        if !mesh_finite(p.center) || !mesh_positive(p.radius) || (i > 0 && p.center.y <= sections[i-1].center.y) {
            return "tube sections need positive radii and increasing Y";
        }
    }
    var next = Model {};
    copy(next,m);
    let first = next.points.len;
    for section,row in sections {
        for i in sides {
            let angle: f32 = 6.2831853*i/sides;
            point(next,section.center+v(trig::cos(angle),0,trig::sin(angle))*section.radius);
        }
        if row == 0 { continue; }
        let base = first+(row-1)*sides;
        let y0: f32 = 1.0-(row-1)/(sections.len-1.0);
        let y1: f32 = 1.0-row/(sections.len-1.0);
        for i in sides {
            let a = base+i;
            let b = base+(i+1)%sides;
            let u0: f32 = (i as f32)/sides;
            let u1: f32 = (i+1)/(sides as f32);
            face(next,[Corner { a,float2 { u0,y0 } },Corner { a+sides,float2 { u0,y1 } },
                       Corner { b+sides,float2 { u1,y1 } },Corner { b,float2 { u1,y0 } }],material);
        }
    }
    return commit(m,next);
}
