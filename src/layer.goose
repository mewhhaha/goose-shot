// Geometric checks shared by layers following an animated surface.
namespace layer;
import .mesh;
import .accel;
import dictionary;

struct Corner { point: float3, normal: float3 }

fn hash(c: Corner) -> u64 {
    let parts = [c.point,c.normal];
    ::hash(bytes_of(parts[..]))
}

fn groups(out: i32[>..]&, source: const Mesh&) {
    var ids = dictionary<Corner,i32> {};
    out.clear();
    for p,i in source.positions {
        let n = source.normals[i];
        // Add zero to canonicalize negative zeros before byte hashing.
        let key = Corner { p+float3_0,n+float3_0 };
        out.push(ids.get_or_insert(key,i as i32));
    }
}

// Average area-weighted normals at smooth UV splits. A hard edge has two
// authored normals, so its faces retain their independent shading groups.
fn normals(out: Mesh&, ids: const i32[:]) {
    var sums: float3[>..] = [];
    sums.resize(ids.len,float3_0);
    for f in out.faces {
        let p = out.positions[f.x];
        let n = cross(out.positions[f.y]-p,out.positions[f.z]-p);
        sums[ids[f.x]] += n;
        sums[ids[f.y]] += n;
        sums[ids[f.z]] += n;
    }
    for &n,i in out.normals { n = mesh_unit(sums[ids[i]],n); }
}

fn folded(base: const float3[:], moved: const float3[:], face: int3) -> bool {
    let a = base[face.y]-base[face.x];
    let b = base[face.z]-base[face.x];
    let c = moved[face.y]-moved[face.x];
    let d = moved[face.z]-moved[face.x];
    !mesh_positive(dot(cross(a,b),cross(c,d))) || dot(a,c) <= 0 ||
    dot(b,d) <= 0 || dot(b-a,d-c) <= 0
}

fn build(tree: Tree&, points: const float3[:], faces: const int3[:]) {
    var world = World {};
    for p in points { world.vertices.push(Vertex { p,float3_0,float2_0 }); }
    for f in faces { world.facets.push(Facet { f,0,0,float3_0 }); }
    build_tree(tree,world);
}

// A normal column crossing a more distant fold needs a thinner layer.
// Exclude the two endpoints where a column meets its own triangles.
fn crossing(tree: const Tree&, from: const float3[:], to: const float3[:]) -> i64, i64 {
    for p,i in from {
        let d = to[i]-p;
        let size = length(d);
        if size <= 0.000004 { continue; }
        let hit = trace(tree,p,d/size,size-0.000002,-1,true,0.000002);
        if hit.id >= 0 { return i,hit.id; }
    }
    return -1,-1;
}
