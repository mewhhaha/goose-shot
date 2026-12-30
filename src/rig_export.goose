import .interchange;
import .rig;

fn asset::joint_transform(p: rig::Pose) -> Transform {
    Transform { translation: p.translation, rotation: p.rotation }
}

// Supply a complete weight array per set, concatenated in JOINTS_n order.
// Each frame supplies one bind-relative delta per joint. The default pose
// remains the bind pose even if the animation starts somewhere else.
fn save_rig_sets(path: const u8[:], mesh: const Mesh&, material: Material,
                 skeleton: const rig::Skeleton&, sets: const rig::Weights[:],
                 names: const u8[:][:], times: const f32[:] = [],
                 deltas: const rig::Pose[:] = [], require_exact: bool = false,
                 actions: const ActionRange[:] = [], shapes: const MorphTarget[:] = []) -> const u8[:] {
    let glb = file_format::has_suffix(path,".glb");
    if !glb && !file_format::has_suffix(path,".gltf") { return "expected a .glb or .gltf rig file"; }
    let count = skeleton.joints.len;
    if count == 0 || count > 65536 { return "glTF rig needs 1 to 65536 joints"; }
    if names.len != count { return "need one name per rig joint"; }
    if times.len > 536870912/(40*(count+2)) || deltas.len != times.len*count {
        return "need one rig delta per joint per key within 512 MiB";
    }
    var s = Scene {};
    instance(s,add_mesh(s,mesh),Transform {},material);
    let issue = asset::check_scene(s);
    if issue.len != 0 { return issue; }
    add_node(s,-1,Transform {},"Armature");
    var inverse: float4x4[>..] = [];
    var world: rig::Pose[>..] = [];
    for &j,i in skeleton.joints {
        if j.parent < -1 || j.parent >= i { return "invalid rig parent or cycle"; }
        if names[i].len == 0 { return "empty joint name"; }
        if !events::valid_text(names[i]) { return "invalid UTF-8 joint name"; }
        let local = asset::joint_transform(j.bind);
        let back = asset::joint_transform(j.inverse_bind);
        if !asset::valid_transform(local) || !asset::valid_transform(back) { return "invalid bind transform"; }
        let rest = if j.parent < 0 { j.bind } else { rig::combine(world[j.parent],j.bind) };
        let check = rig::combine(rest,j.inverse_bind);
        // Compare lengths in double precision even for finite float32
        // translations whose squares exceed the float32 range.
        if !asset::finite(check.translation) ||
           length(rig::pin_vector(check.translation)) > 0.0001*(1+length(rig::pin_vector(rest.translation)))
           || abs(check.rotation.w) < 0.999999 {
            return "inverse bind does not match joint rest pose";
        }
        world.push(rest);
        inverse.push(asset::matrix(back));
        add_node(s,(j.parent as i64)+1,local,names[i]);
    }
    add_node(s,-1,Transform {},"BindMesh",0);
    var poses: Transform[>..] = [];
    var targets: asset::TransformTarget[>..] = [];
    if times.len > 0 {
        for frame in times.len {
            poses.push(Transform {});
            for &j,i in skeleton.joints {
                let d = deltas[frame*count+i];
                if !asset::valid_transform(asset::joint_transform(d)) { return "invalid rig delta"; }
                poses.push(asset::joint_transform(rig::combine(j.bind,d)));
            }
            poses.push(Transform {});
        }
        let err = asset::transform_targets(s,times,poses,targets,false,actions.len > 0);
        if err.len > 0 { return err; }
    }
    var out: u8[>..] = [];
    let skin = asset::SkinData { inverse[..],sets,mesh.positions.len,require_exact };
    let clip = asset::TransformClip { times,poses[..],targets[..] };
    var ranges: ActionRange[>..] = [];
    for action in actions {
        if action.root < 0 || action.root >= count || skeleton.joints[action.root].parent != -1 {
            return "rig action needs a root joint index";
        }
        var range = action;
        range.root += 1; // Armature node precedes the palette.
        ranges.push(range);
    }
    let problem = asset::write_document(out,s,glb,clip,skin,ranges,[],asset::Shapes { mesh: 0,targets: shapes });
    if problem.len > 0 { return problem; }
    if !write_file_atomic(path,out) { return "unable to write rig file"; }
    return "";
}

// Export a bind mesh and optional joint animation. A second complete set
// permits eight influences. Use save_rig_sets for up to sixteen.
fn save_rig(path: const u8[:], mesh: const Mesh&, material: Material,
            skeleton: const rig::Skeleton&, weights: const rig::Weights[:],
            names: const u8[:][:], times: const f32[:] = [], deltas: const rig::Pose[:] = [],
            second: const rig::Weights[:] = [], require_exact: bool = false,
            actions: const ActionRange[:] = [], shapes: const MorphTarget[:] = []) -> const u8[:] {
    if weights.len != mesh.positions.len || (second.len > 0 && second.len != weights.len) {
        return "need a complete weight set for every bind vertex";
    }
    if second.len == 0 {
        return save_rig_sets(path,mesh,material,skeleton,weights,names,times,deltas,require_exact,actions,shapes);
    }
    var sets: rig::Weights[>..] = [];
    sets.append(weights);
    sets.append(second);
    return save_rig_sets(path,mesh,material,skeleton,sets,names,times,deltas,require_exact,actions,shapes);
}
