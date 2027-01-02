namespace asset;
import .asset_common;

// Cofactors of the linear transform use just the XYZ parts of two columns.
inline fn skin_cross(a: const float4&, b: const float4&) -> float3 {
    float3 { a.y*b.z-a.z*b.y, a.z*b.x-a.x*b.z, a.x*b.y-a.y*b.x }
}

// Reuse the same normal, reflection and singular-blend handling for
// editable characters whose influence streams are already decoded.
fn pose_geometry<Blend>(s: Scene&, range: MeshRange, supplied: bool, first_tangent: i64 = -1) -> const u8[:] {
    var generate = false;
    var reflected: bool[>..] = [];
    for i in range.vertex_count {
        let blend, ok = Blend(i);
        if !ok { return "invalid glTF joint index, repeated influence or skin weight"; }
        let k = range.first_vertex+i;
        // Work from the four columns in place. Building a new 3x3 matrix,
        // its inverse and two transposes for every vertex is costly on Wasm.
        let x .= blend[0];
        let y .= blend[1];
        let z .= blend[2];
        let t .= blend[3];
        let r0 = skin_cross(y,z);
        let det = x.x*r0.x+x.y*r0.y+x.z*r0.z;
        let pos = s.positions[k];
        let p = float3 { x.x*pos.x+y.x*pos.y+z.x*pos.z+t.x,
                         x.y*pos.x+y.y*pos.y+z.y*pos.z+t.y,
                         x.z*pos.x+y.z*pos.y+z.z*pos.z+t.z };
        if !finite(p) || !finite(det) { return "non-finite glTF skinned vertex"; }
        s.positions[k] = p;
        if det < 0.0 {
            if reflected.len == 0 { reflected.resize(range.vertex_count,false); }
            reflected[i] = true;
        }
        if !supplied { continue; } // Flat shading uses the final triangles.
        // A weighted blend may be singular, even for rigid joints. Fill
        // missing normals from the final triangles in that case.
        var normal = float3_0;
        if det != 0.0 {
            let r1 = skin_cross(z,x);
            let r2 = skin_cross(x,y);
            // Keep inverse()'s dot(r2,z) and multiply each cofactor by
            // the reciprocal first. Reusing det can round differently.
            let inv = 1.0 / (r2.x*z.x+r2.y*z.y+r2.z*z.z);
            let src = s.normals[k];
            let n = float3 { r0.x*inv*src.x+r1.x*inv*src.y+r2.x*inv*src.z,
                             r0.y*inv*src.x+r1.y*inv*src.y+r2.y*inv*src.z,
                             r0.z*inv*src.x+r1.z*inv*src.y+r2.z*inv*src.z };
            let len2 = n.x*n.x+n.y*n.y+n.z*n.z;
            if finite(len2) && len2 > 0.0 { normal = n/sqrt(len2); }
        }
        if normal == float3_0 { generate = true; }
        s.normals[k] = normal;
        if first_tangent >= 0 {
            let j = first_tangent+i;
            let old = s.tangents[j];
            let d = mul(to3x3(blend),xyz(old));
            if !finite(length_sq(d)) { return "non-finite glTF skinned tangent"; }
            s.tangents[j] = float4 { d.x,d.y,d.z,if det < 0 { -old.w } else { old.w } };
        }
    }
    if reflected.len > 0 {
        let v0 = range.first_vertex;
        for i in range.first_face..range.first_face+range.face_count {
            let f = s.faces[i];
            if reflected[f.x-v0] && reflected[f.y-v0] && reflected[f.z-v0] {
                s.faces[i] = int3 { f.x, f.z, f.y };
            }
        }
    }
    if generate { generate_normals(s,range); }
    if first_tangent >= 0 {
        for i in range.vertex_count {
            let j = first_tangent+i;
            let t = s.tangents[j];
            s.tangents[j] = orthogonal_tangent(xyz(t),s.normals[range.first_vertex+i],t.w);
        }
    }
    return "";
}
