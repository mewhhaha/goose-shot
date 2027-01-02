// Nodes own local poses. Rendering still traverses the compact, flat
// instance array, so adding a socket never changes an object's pick ID.
import .asset_common;
import json;

fn add_node(s: Scene&, parent: i64, local: Transform, name: const u8[:] = "",
            instance_id: i64 = -1, extras: const u8[:] = "") -> i64 {
    let index = s.nodes.len;
    s.nodes.push(SceneNode { parent, instance_id, local, s.node_text.len, name.len, extras.len, -1 });
    s.node_text.append(name);
    s.node_text.append(extras);
    return index;
}

fn node_name(s: const Scene&, index: i64) -> const u8[:] {
    let n .= s.nodes[index];
    s.node_text[n.start..n.start+n.name_len]
}

fn node_extras(s: const Scene&, index: i64) -> const u8[:] {
    let n .= s.nodes[index];
    let begin = n.start+n.name_len;
    s.node_text[begin..begin+n.extras_len]
}

// Return -1 for a missing or ambiguous name. Restrict a lookup to the
// children of a particular node by passing its index (-1 for scene roots).
fn find_node(s: const Scene&, name: const u8[:], parent: i64 = -2) -> i64 {
    var found = -1;
    for &n,i in s.nodes {
        if (parent == -2 || n.parent == parent) && node_name(s,i) == name {
            if found >= 0 { return -1; }
            found = i;
        }
    }
    return found;
}

// Produce the exact glTF order, appending unbound flat instances as roots.
// Parent-before-child ordering both excludes cycles and bounds traversal.
fn asset::node_table(s: const Scene&, nodes: SceneNode[>..]&) -> const u8[:] {
    var bound: bool[>..] = [];
    bound.resize(s.instances.len,false);
    var has_bodies = false;
    for &n,i in s.nodes {
        if n.parent < -1 || n.parent >= i { return "invalid node parent or cycle"; }
        if n.start < 0 || n.start > s.node_text.len || n.name_len < 0 ||
           n.name_len > s.node_text.len-n.start || n.extras_len < 0 ||
           n.extras_len > s.node_text.len-n.start-n.name_len { return "invalid node text range"; }
        var physics = false;
        if n.extras_len != 0 {
            var reader = json::reader(node_extras(s,i));
            if json::peek(reader) == '{' {
                json::each_member(reader) { key =>
                    if key == "goose_body" { physics = true; }
                    json::skip(reader);
                }
            } else { json::skip(reader); }
            if !json::finish(reader) { return "invalid node extras JSON"; }
        }
        if !valid_transform(n.local) { return "invalid local transform"; }
        if n.instance_id < -1 || n.instance_id >= s.instances.len ||
           n.source_mesh < -1 || n.source_mesh >= s.meshes.len { return "invalid node mesh binding"; }
        if n.source_tangent != -1 && (n.source_tangent < 0 || n.source_tangent >= s.tangent_streams.len ||
           s.tangent_streams[n.source_tangent].mesh != n.source_mesh) { return "invalid node tangent binding"; }
        if n.instance_id >= 0 {
            if bound[n.instance_id] { return "duplicate node instance binding"; }
            bound[n.instance_id] = true;
        }
        if physics && (n.parent >= 0 || n.local.scale != float3_1 || n.instance_id >= 0) {
            return "physics body needs an unscaled meshless root";
        }
        nodes.push(n);
        nodes[i].physics_root = physics;
        has_bodies = has_bodies || physics;
    }
    // A user may detach a visual after binding. Propagate visibility
    // upward so imports with a multi-primitive mesh also count as bound.
    if has_bodies {
        var visual: bool[>..] = [];
        visual.resize(nodes.len,false);
        for j in nodes.len {
            let i = nodes.len-1-j;
            let node .= nodes[i];
            if node.physics_root && !visual[i] { return "physics body needs a bound visual"; }
            if node.parent >= 0 && (visual[i] || node.instance_id >= 0) { visual[node.parent] = true; }
        }
    }
    for &item,i in s.instances {
        if !bound[i] { nodes.push(SceneNode { instance_id: i, local: item.transform }); }
    }
    return "";
}
