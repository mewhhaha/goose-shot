namespace asset;
import .asset_common;

// Reuse the same normal, reflection and singular-blend handling for
// editable characters whose influence streams are already decoded.
fn pose_geometry<Blend>(s: Scene&, range: MeshRange, supplied: bool) -> const u8[:] {
    var generate = false;
    var reflected: bool[>..] = [];
    for i in range.vertex_count {
        let blend, ok = Blend(i);
        if !ok { return "invalid glTF joint index, repeated influence or skin weight"; }
        let k = range.first_vertex+i;
        let a = to3x3(blend);
        let det = determinant(a);
        let p = mul(a,s.positions[k]) + xyz(blend[3]);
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
            let n = mul(transpose(inverse(a)),s.normals[k]);
            let len2 = length_sq(n);
            if finite(len2) && len2 > 0.0 { normal = n/sqrt(len2); }
        }
        if normal == float3_0 { generate = true; }
        s.normals[k] = normal;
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
    return "";
}
