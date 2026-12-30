// glTF 2.0 defines flat shading when a primitive has no NORMAL accessor.
// Finish the posed mesh before splitting any corners. Joint, morph and UV
// streams can then use their original indices throughout deformation.
namespace asset;
import .asset_common;

struct FlatSplit { source: i32, normal: float3 }

fn triangle_normal(a: float3, b: float3, c: float3) -> float3 {
    // All finite float32 inputs, including very small authored units, fit
    // through the edge differences, cross and squared length in float64.
    let p = double3 { a.x,a.y,a.z };
    let q = double3 { b.x,b.y,b.z };
    let r = double3 { c.x,c.y,c.z };
    let n = cross(q-p,r-p);
    let d = length_sq(n);
    if d == 0.0 { return float3_0; }
    let u = n/sqrt(d);
    return v(u.x as f32,u.y as f32,u.z as f32);
}

// Mesh ranges are appended in vertex order. Grow the arrays once, then
// move each affected range backwards into its final slot with room at the
// end for that mesh's extra corners. Instances keep the same mesh IDs.
fn insert_splits(s: Scene&, splits: const FlatSplit[:]) {
    let count = s.positions.len + splits.len;
    s.positions.resize(count,float3_0);
    s.normals.resize(count,float3_0);
    s.uvs.resize(count,float2_0);
    if s.uvs1.len > 0 { s.uvs1.resize(count,float2_0); }
    if s.colors.len > 0 { s.colors.resize(count,float4_1); }
    var left = splits.len;
    for i in s.meshes.len {
        if left == 0 { break; }
        let r .= s.meshes[s.meshes.len-1-i];
        let old = r.first_vertex;
        let size = r.vertex_count;
        let end = left;
        while left > 0 && splits[left-1].source >= old { left--; }
        let start = old+left;
        if left > 0 {
            s.positions[start..start+size].move_from(s.positions[old..old+size]);
            s.normals[start..start+size].move_from(s.normals[old..old+size]);
            s.uvs[start..start+size].move_from(s.uvs[old..old+size]);
            if s.uvs1.len > 0 { s.uvs1[start..start+size].move_from(s.uvs1[old..old+size]); }
            if s.colors.len > 0 { s.colors[start..start+size].move_from(s.colors[old..old+size]); }
        }
        for item, k in splits[left..end] {
            let dst = start+size+k;
            let src = item.source+left;
            s.positions[dst] = s.positions[src];
            s.uvs[dst] = s.uvs[src];
            if s.uvs1.len > 0 { s.uvs1[dst] = s.uvs1[src]; }
            if s.colors.len > 0 { s.colors[dst] = s.colors[src]; }
            s.normals[dst] = item.normal;
        }
        r.first_vertex = start;
        r.vertex_count += end-left;
    }
}

fn finish_flat_normals(s: Scene&) -> const u8[:] {
    var splits: FlatSplit[>..] = [];
    // Cap added vertex data at 512 MiB and keep face indices representable.
    let stride = (if s.uvs1.len > 0 { 40 } else { 32 }) + (if s.colors.len > 0 { 16 } else { 0 });
    let limit = min(536870912/stride,2147483647-s.positions.len);
    for r in s.meshes {
        let faces = s.faces[r.first_face..r.first_face+r.face_count];
        let offset = splits.len as i32;
        // Supplied normals were normalized during import. A missing stream
        // is entirely zero, including any unused first vertex.
        if s.normals[r.first_vertex] == float3_0 {
            let end = r.first_vertex+r.vertex_count;
            for &f in faces {
                let n = triangle_normal(s.positions[f.x],s.positions[f.y],s.positions[f.z]);
                if n == float3_0 { continue; } // Degenerate strip connectors.
                var ids = [f.x,f.y,f.z];
                for &id in ids {
                    if s.normals[id] == float3_0 { s.normals[id] = n; }
                    else if s.normals[id] != n {
                        if splits.len >= limit { return "glTF flat normals exceed the vertex limit"; }
                        splits.push(FlatSplit { id,n });
                        id = (end+splits.len-1-offset) as i32;
                    }
                }
                f = int3 { ids[0],ids[1],ids[2] };
            }
            // Unreferenced vertices still need unit normals for re-export.
            for &n in s.normals[r.first_vertex..end] {
                if n == float3_0 { n = v(0,1,0); }
            }
        }
        if offset > 0 {
            for &f in faces { f = int3 { f.x+offset,f.y+offset,f.z+offset }; }
        }
    }
    if splits.len > 0 { insert_splits(s,splits); }
    return "";
}
