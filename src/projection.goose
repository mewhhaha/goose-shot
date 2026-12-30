// Nearest compatible surface hit along a signed segment. The spatial index
// is shared with rendering. Double precision protects thin triangles and
// hits on shared edges, including zero-distance hits on coincident meshes.
namespace projection;
import .accel;
import .mesh_parts;
import .mesh;

struct Contact {
    face: i32 = -1,
    distance: f64 = 0,
    position: float3 = float3_0,
    normal: float3 = float3_0,
    bary: double3 = double3_0,
}

inline fn wide(p: float3) -> double3 { double3 { p.x,p.y,p.z } }
inline fn narrow(p: double3) -> float3 { v(p.x as f32,p.y as f32,p.z as f32) }

fn build(w: World&, tree: Tree&, source: const Mesh&, xf: Transform) -> const u8[:] {
    let issue = asset::check_mesh(source,asset::whole_mesh(source));
    if issue != "" { return issue; }
    if !asset::valid_transform(xf) || source.faces.len > 1<<29 {
        return "invalid projection transform or source size";
    }
    w.vertices.clear();
    w.facets.clear();
    w.colors.clear();
    w.uvs1.clear();
    let rotation = normalize(xf.rotation);
    let flip = ((xf.scale.x < 0) != (xf.scale.y < 0)) != (xf.scale.z < 0);
    for p,i in source.positions {
        let q = rotate(rotation,p*xf.scale)+xf.translation;
        let n = rotate(rotation,source.normals[i]/xf.scale);
        if !mesh_finite(q) || !mesh_finite(n) || !is_finite(length_sq(q)) { return "invalid projection source"; }
        w.vertices.push(Vertex { q,mesh_unit(n,float3_0),source.uvs[i] });
    }
    for f,i in source.faces {
        let a = wide(w.vertices[f.x].p);
        let b = wide(w.vertices[f.y].p);
        let c = wide(w.vertices[f.z].p);
        let n = cross(b-a,c-a);
        if length_sq(n) == 0 { continue; }
        let normal = narrow(normalize(n));
        w.facets.push(Facet { f,0,i as i32,if flip { -normal } else { normal } });
    }
    if w.facets.len == 0 { return "projection source has no usable faces"; }
    build_tree(tree,w);
    return "";
}

inline fn slab(p: f64, n: f64, a: f64, b: f64, lo: f64&, hi: f64&) -> bool {
    if n == 0 { return p >= a && p <= b; }
    let x = (a-p)/n;
    let y = (b-p)/n;
    if min(x,y) > lo { lo = min(x,y); }
    if max(x,y) < hi { hi = max(x,y); }
    return lo <= hi;
}

fn cast(w: const World&, tree: const Tree&, p: double3, normal: float3,
        inward: f64, outward: f64, min_cos: f32 = 0) -> Contact {
    var hit = Contact {};
    let dir = normalize(wide(normal));
    // Each directional bound needs its own tolerance. Otherwise a long
    // outward ray also accepts hits behind a zero inward limit.
    let rounding = 1e-14*min(1.0,max(inward,outward));
    let back = inward*(1+1e-10)+rounding;
    let front = outward*(1+1e-10)+rounding;
    var limit = max(back,front);
    var i: i32 = 0;
    while i < tree.nodes.len {
        let node .= tree.nodes[i];
        var lo = -min(limit+rounding,back);
        var hi = min(limit+rounding,front);
        if !slab(p.x,dir.x,node.lo.x,node.hi.x,lo,hi) ||
           !slab(p.y,dir.y,node.lo.y,node.hi.y,lo,hi) ||
           !slab(p.z,dir.z,node.lo.z,node.hi.z,lo,hi) {
            i = node.skip;
            continue;
        }
        i++;
        if node.skip != i { continue; }
        let first = node.range>>3;
        let end = leaf_end(node.range,tree.nodes[..],i,tree.triangles.len);
        for &tri in tree.triangles[first..end] {
            let face .= w.facets[tri.id];
            if dot(face.normal,normal) <= min_cos { continue; }
            let a .= w.vertices[face.idx.x];
            let b .= w.vertices[face.idx.y];
            let c .= w.vertices[face.idx.z];
            let ab = wide(b.p)-wide(a.p);
            let ac = wide(c.p)-wide(a.p);
            let d = cross(dir,ac);
            let denom = dot(ab,d);
            if denom == 0 { continue; }
            let offset = p-wide(a.p);
            let u = dot(offset,d)/denom;
            if u < -1e-10 || u > 1+1e-10 { continue; }
            let q = cross(offset,ab);
            let v0 = dot(dir,q)/denom;
            if v0 < -1e-10 || u+v0 > 1+1e-10 { continue; }
            let t = dot(ac,q)/denom;
            if t < -back || t > front || abs(t) > limit { continue; }
            if hit.face >= 0 && abs(t) >= limit && (abs(t) > limit || face.object >= hit.face) { continue; }
            let w0 = 1-u-v0;
            let source = a.n*(w0 as f32)+b.n*(u as f32)+c.n*(v0 as f32);
            let n = mesh_unit(source,face.normal);
            if dot(n,normal) <= min_cos { continue; }
            hit = Contact { face.object,t,narrow(p+dir*t),n,double3 { w0,u,v0 } };
            limit = abs(t);
        }
    }
    return hit;
}
