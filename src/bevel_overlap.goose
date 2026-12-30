// Local edge reversals catch narrow panels. A spatial pass also rejects a
// new fillet extending through a separate nearby wall of a concave asset.
namespace bevel;
import .bevel_edges;
import .accel;

fn separated(a: double3[3], b: double3[3], axis: double3, size: f64) -> bool {
    let len = length(axis);
    if len == 0 { return false; }
    let tolerance = 1e-10*size*len;
    let u = dot(a[1],axis);
    let v0 = dot(a[2],axis);
    let lo = min(0.0,min(u,v0));
    let hi = max(0.0,max(u,v0));
    let x = dot(b[0],axis);
    let y = dot(b[1],axis);
    let z = dot(b[2],axis);
    let left = min(x,min(y,z));
    let right = max(x,max(y,z));
    if hi-lo <= tolerance && right-left <= tolerance { return abs(lo-left) > tolerance; }
    return hi <= left+tolerance || right <= lo+tolerance;
}

// Triangle separating axes, including in-plane axes for coplanar faces.
// Work relative to the first point, so large translations do not influence
// the tolerance. Neighboring faces meet intentionally on shared vertices.
fn collision(m: const Mesh&, first: int3, second: int3) -> bool {
    let p = shell::wide(m.positions[first.x]);
    let a = [double3_0,shell::wide(m.positions[first.y])-p,shell::wide(m.positions[first.z])-p];
    let b = [shell::wide(m.positions[second.x])-p,shell::wide(m.positions[second.y])-p,
             shell::wide(m.positions[second.z])-p];
    for x in a { for y in b { if x == y { return false; } } }
    let u = [a[1],a[2]-a[1],-a[2]];
    let v0 = [b[1]-b[0],b[2]-b[1],b[0]-b[2]];
    let n = cross(u[0],u[1]);
    let k = cross(v0[0],v0[1]);
    let size = max(max(length(u[0]),length(u[1])),max(length(v0[0]),length(v0[1])));
    if separated(a,b,n,size) || separated(a,b,k,size) { return false; }
    for i in 3 {
        if separated(a,b,cross(u[i],n),size) || separated(a,b,cross(v0[i],k),size) { return false; }
        for j in 3 { if separated(a,b,cross(u[i],v0[j]),size) { return false; } }
    }
    return true;
}

fn intersects(m: const Mesh&, r: Report&, first: i64) -> bool {
    var w = World {};
    for p in m.positions { w.vertices.push(Vertex { p,float3_0,float2_0 }); }
    for f in m.faces { w.facets.push(Facet { f,0,0,float3_0 }); }
    var tree = Tree {};
    build_tree(tree,w);
    for i in first..m.faces.len {
        let f = m.faces[i];
        let a = m.positions[f.x];
        let b = m.positions[f.y];
        let c = m.positions[f.z];
        let lo = min3(a,min3(b,c));
        let hi = max3(a,max3(b,c));
        var index: i32 = 0;
        while index < tree.nodes.len {
            let node .= tree.nodes[index];
            if node.hi.x < lo.x || node.hi.y < lo.y || node.hi.z < lo.z ||
               node.lo.x > hi.x || node.lo.y > hi.y || node.lo.z > hi.z {
                index = node.skip;
                continue;
            }
            index++;
            if node.skip != index { continue; }
            let start = node.range>>3;
            let end = leaf_end(node.range,tree.nodes[..],index,tree.triangles.len);
            for &tri in tree.triangles[start..end] {
                if tri.id >= i || !collision(m,f,m.faces[tri.id]) { continue; }
                r.failed_edge = r.faces[i].edge;
                r.conflict = r.faces[tri.id].edge;
                r.failed_face = r.faces[tri.id].source;
                return true;
            }
        }
    }
    return false;
}
