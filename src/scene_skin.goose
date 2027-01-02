// Named, weighted surfaces in a scene of ordinary nodes and rigid props.
namespace rig;
import .rig;
import .scene_nodes;
import .asset_pose;
import .events;

// Shared by the dedicated rig writer and scene attachments.
fn append_bind(j: const Joint&, world: Pose[>..]&, inverse: float4x4[>..]&) -> const u8[:] {
    let local = Transform { j.bind.translation,j.bind.rotation };
    let back = Transform { j.inverse_bind.translation,j.inverse_bind.rotation };
    if !asset::valid_transform(local) || !asset::valid_transform(back) { return "invalid bind transform"; }
    let rest = if j.parent < 0 { j.bind } else { combine(world[j.parent],j.bind) };
    let check = combine(rest,j.inverse_bind);
    // Compare lengths in double precision even for finite float32
    // translations whose squares exceed the float32 range.
    if !asset::finite(check.translation) ||
       length(pin_vector(check.translation)) > 0.0001*(1+length(pin_vector(rest.translation)))
       || abs(check.rotation.w) < 0.999999 {
        return "inverse bind does not match joint rest pose";
    }
    world.push(rest);
    inverse.push(inverse_bind_matrix(back));
    ""
}

// The rig computed this translation with the stored rotation.
// Keep that exact pair when serializing the inverse bind matrix.
fn inverse_bind_matrix(back: Transform) -> float4x4 {
    compose(back.translation,back.rotation,back.scale)
}

fn skin_matrices(s: const Scene&, first: i64, inverse: const float4x4[:],
                 matrices: float4x4[>..]&) -> const u8[:] {
    if !asset::check_range(first,inverse.len,s.nodes.len) { return "missing logical skin joint nodes"; }
    var world: float4x4[>..] = [];
    for back,i in inverse {
        let n .= s.nodes[first+i];
        if n.parent != -1 && (n.parent < first || n.parent >= first+i) {
            return "invalid skin joint parent";
        }
        let local = asset::matrix(n.local);
        let m = if n.parent < 0 { local } else { mul(world[n.parent-first],local) };
        world.push(m);
        matrices.push(mul(m,back));
    }
    ""
}

// Export and draw the very same normalized float weights. The importer
// divides the blended matrix by the sum to account for rounding.
inline fn bind_vertex(w: const Weights&, count: i64, result: Weights&) -> const u8[:] {
    var sum: f64 = 0;
    for link in w.links {
        if !asset::finite(link.weight) || link.weight < 0 { return "invalid skin weight"; }
        if link.weight == 0 { continue; }
        if link.joint < 0 || link.joint >= count { return "invalid skin joint index"; }
        for earlier in result.links {
            if earlier.joint == link.joint { return "duplicate nonzero skin joint"; }
        }
        result.links.push(link);
        sum += link.weight;
    }
    if sum == 0 { return "skin vertex has no positive influence"; }
    for &link in result.links {
        link.weight = (link.weight/sum) as f32;
        if link.weight == 0 { return "skin weight underflows after normalization"; }
    }
    ""
}

// Accumulate each column in link order without materializing a scaled
// 4x4 matrix per influence. Divide once after the final link.
inline fn weighted_column(a: float4, b: const float4&, w: f32) -> float4 {
    float4 { a.x+b.x*w, a.y+b.y*w, a.z+b.z*w, a.w+b.w*w }
}

inline fn blended(w: const Weights&, matrices: const float4x4[:]) -> float4x4, bool {
    var x = float4_0;
    var y = float4_0;
    var z = float4_0;
    var t = float4_0;
    var total: f32 = 0;
    for link in w.links {
        if link.joint < 0 || link.joint >= matrices.len || !(link.weight > 0 && link.weight <= 1) {
            return [x,y,z,t],false;
        }
        let m .= matrices[link.joint];
        x = weighted_column(x,m[0],link.weight);
        y = weighted_column(y,m[1],link.weight);
        z = weighted_column(z,m[2],link.weight);
        t = weighted_column(t,m[3],link.weight);
        total += link.weight;
    }
    if total == 0 { return [x,y,z,t],false; }
    return [x/total,y/total,z/total,t/total],true;
}

// Attach a model-space rest mesh to existing logical joint nodes. Supply
// them in skeleton order starting at first_joint, with bind * delta locals.
// A failed attachment leaves the scene untouched.
fn attach(s: Scene&, actor: const Skeleton&, rest: const Mesh&, weights: const Weights[:],
          material_id: i32, name: const u8[:], first_joint: i64 = 0) -> const u8[:] {
    if material_id < 0 || material_id >= s.materials.len { return "invalid skin material"; }
    if name.len == 0 || !events::valid_text(name) { return "skin needs a valid UTF-8 name"; }
    let count = actor.joints.len;
    if count == 0 || count > 65536 { return "glTF rig needs 1 to 65536 joints"; }
    if !asset::check_range(first_joint,count,s.nodes.len) { return "missing logical skin joint nodes"; }
    if weights.len != rest.positions.len { return "need one skin weight set per bind vertex"; }
    var world: Pose[>..] = [];
    var inverse: float4x4[>..] = [];
    for &j,i in actor.joints {
        if j.parent < -1 || j.parent >= i { return "invalid rig parent or cycle"; }
        let error = append_bind(j,world,inverse);
        if error != "" { return error; }
        let n .= s.nodes[first_joint+i];
        let parent = if j.parent < 0 { -1 } else { first_joint+j.parent };
        if n.parent != parent || !asset::check_range(n.start,n.name_len,s.node_text.len) ||
           !events::valid_text(node_name(s,first_joint+i)) { return "skin needs named nodes in skeleton order"; }
        if !asset::valid_transform(Transform { j.delta.translation,j.delta.rotation }) { return "invalid rig delta"; }
        let pose = combine(j.bind,j.delta);
        if n.local != (Transform { pose.translation,pose.rotation }) { return "skin joint node does not match rig pose"; }
    }
    var palette = s.palettes.len;
    for p,i in s.palettes {
        if first_joint >= p.first_joint+p.count || p.first_joint >= first_joint+count { continue; }
        if first_joint != p.first_joint || count != p.count ||
           !asset::check_range(p.first_inverse,p.count,s.inverse_binds.len) ||
           inverse[..] != s.inverse_binds[p.first_inverse..p.first_inverse+p.count] {
            return "skin joint ranges overlap or disagree on bind pose";
        }
        palette = i;
    }
    var matrices: float4x4[>..] = [];
    let problem = skin_matrices(s,first_joint,inverse,matrices);
    if problem != "" { return problem; }
    var posed = Scene {};
    add_mesh(posed,rest);
    let r = posed.meshes[0];
    let invalid = asset::check_mesh(posed,r);
    if invalid != "" { return invalid; }
    var vertices: BindVertex[>..] = [];
    vertices.resize(weights.len,BindVertex { float3_0,float3_0,Weights {} });
    for &w,i in weights {
        var normalized = Weights {};
        let issue = bind_vertex(w,count,normalized);
        if issue != "" { return issue; }
        let n = asset::unit_normal(rest.normals[i]);
        posed.normals[i] = n;
        vertices[i] = BindVertex { rest.positions[i],n,normalized };
    }
    let failure = asset::pose_geometry(posed,r,true) { i => blended(vertices[i].weights,matrices) };
    if failure != "" { return failure; }

    if palette == s.palettes.len {
        s.palettes.push(Palette { first_joint,s.inverse_binds.len,count });
        s.inverse_binds.append(inverse);
    }
    // The posed streams already include normal and winding corrections.
    let mesh = append_mesh_streams(s,posed);
    let node = add_node(s,-1,Transform {},name,s.instances.len);
    instance(s,mesh,Transform {},material_id);
    s.attachments.push(Attachment { node,mesh,palette,s.bind_vertices.len,s.bind_faces.len });
    s.bind_vertices.append(vertices);
    s.bind_faces.append(rest.faces);
    ""
}
