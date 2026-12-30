// Edit one scene mesh or assemble several pieces without changing the source.
import .asset_common;

fn asset::whole_mesh(m: const Mesh&) -> MeshRange {
    MeshRange { 0, m.positions.len, 0, m.faces.len, m.uvs1.len > 0,m.colors.len > 0 }
}

// Add a transformed copy of a part. Preserve UVs and reverse mirrored faces.
fn append_transformed(dst: Mesh&, src: const Mesh&, transform: Transform) -> const u8[:] {
    if dst.positions.len != dst.normals.len || dst.positions.len != dst.uvs.len ||
       (dst.colors.len != 0 && dst.colors.len != dst.positions.len) ||
       (dst.uvs1.len != 0 && dst.uvs1.len != dst.positions.len) {
        return "each destination vertex needs a normal and a UV";
    }
    if !asset::valid_transform(transform) { return "invalid mesh transform"; }
    let range = asset::whole_mesh(src);
    let err = asset::check_mesh(src,range);
    if err.len > 0 { return err; }
    return asset::bake(dst,src,range,asset::matrix(transform));
}

// Copy local attributes exactly, even unused vertices. Only the faces
// change from scene-wide indices to indices within the returned mesh.
fn asset::copy_part<Source>(dst: Mesh&, src: const Source&, r: MeshRange) {
    let end = r.first_vertex + r.vertex_count;
    dst.positions.clear();
    dst.normals.clear();
    dst.uvs.clear();
    dst.uvs1.clear();
    dst.colors.clear();
    dst.faces.clear();
    dst.positions.append(src.positions[r.first_vertex..end]);
    dst.normals.append(src.normals[r.first_vertex..end]);
    dst.uvs.append(src.uvs[r.first_vertex..end]);
    if r.has_uv1 { dst.uvs1.append(src.uvs1[r.first_vertex..end]); }
    if r.has_color { dst.colors.append(src.colors[r.first_vertex..end]); }
    let faces = src.faces[r.first_face..r.first_face+r.face_count];
    if r.first_vertex == 0 { dst.faces.append(faces); return; }
    let base = r.first_vertex as i32;
    for f in faces { dst.faces.push(int3 { f.x-base, f.y-base, f.z-base }); }
}

// Replace dst with an editable local mesh, optionally baking a placement.
fn extract_mesh(dst: Mesh&, s: const Scene&, mesh: i32, transform: Transform = Transform {}) -> const u8[:] {
    if mesh < 0 || mesh >= s.meshes.len { return "invalid mesh index"; }
    let range = s.meshes[mesh];
    let err = asset::check_mesh(s,range);
    if err.len > 0 { return err; }
    if transform == (Transform {}) {
        asset::copy_part(dst,s,range);
        return "";
    }
    if !asset::valid_transform(transform) { return "invalid mesh transform"; }
    // Keep the destination intact if a transformed vertex overflows.
    var part = Mesh {};
    let issue = asset::bake(part,s,range,asset::matrix(transform));
    if issue.len > 0 { return issue; }
    asset::copy_part(dst,part,asset::whole_mesh(part));
    return "";
}

// Extract one instance in world space, including its current placement.
fn extract_mesh(dst: Mesh&, s: const Scene&, item: Instance) -> const u8[:] {
    extract_mesh(dst,s,item.mesh,item.transform)
}
