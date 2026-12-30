// Stable inspection labels use the nearest named node, like Cryptomatte.
// A named ancestor can own several primitives. Single-subject queries
// report that ambiguity instead of picking an arbitrary child.
namespace subject;
import .scene_nodes;
import .variants;
import .events;
import json;

root struct Index {
    owners: i64[>..] = [],
}

fn index_scene(table: Index&, s: const Scene&) -> const u8[:] {
    table.owners.clear();
    if s.nodes.len == 0 { return ""; }
    var nodes: SceneNode[>..] = [];
    let problem = asset::node_table(s,nodes);
    if problem.len > 0 { return problem; }
    var nearest: i64[>..] = [];
    table.owners.resize(s.instances.len,-1);
    for &node,i in s.nodes {
        var owner = -1;
        if node.name_len > 0 {
            if !events::valid_text(node_name(s,i)) { return "invalid UTF-8 in scene node name"; }
            owner = i;
        } else if node.parent >= 0 { owner = nearest[node.parent]; }
        nearest.push(owner);
        if node.instance_id >= 0 { table.owners[node.instance_id] = owner; }
    }
    ""
}

// One slash per named ancestor. JSON Pointer escapes preserve literal
// slashes and tildes. Use a stack so deep node trees do not recurse.
fn path_for(dst: u8[>..]&, s: const Scene&, node: i64) {
    var ancestors: i64[>..] = [];
    var current = node;
    while current >= 0 {
        if s.nodes[current].name_len > 0 { ancestors.push(current); }
        current = s.nodes[current].parent;
    }
    for i in ancestors.len {
        dst.push('/');
        let index = ancestors[ancestors.len-1-i];
        for c in node_name(s,index) {
            if c == '/' { dst.append("~1"); }
            else if c == '~' { dst.append("~0"); }
            else { dst.push(c); }
        }
    }
}

fn resolve(table: const Index&, s: const Scene&, selector: const u8[:]) -> i64 {
    var match_id = -1;
    var path: u8[>..] = [];
    if selector.len == 0 { return -1; }
    for node,i in table.owners {
        if node < 0 { continue; }
        if selector[0] == '/' {
            path.clear();
            path_for(path,s,node);
            if path[..] != selector { continue; }
        } else if node_name(s,node) != selector { continue; }
        if match_id >= 0 { return -2; }
        match_id = i;
    }
    match_id
}

fn fields(dst: u8[>..]&, table: const Index&, s: const Scene&, id: i64) {
    var owner = -1;
    if id >= 0 && id < table.owners.len { owner = table.owners[id]; }
    if owner < 0 {
        dst.append(",\"object_name\":null,\"object_path\":null");
    } else {
        dst.append(",\"object_name\":");
        json::format_string(dst,node_name(s,owner));
        var path: u8[>..] = [];
        path_for(path,s,owner);
        dst.append(",\"object_path\":");
        json::format_string(dst,path);
    }
    dst.append(",\"material_name\":");
    if id < 0 || id >= s.instances.len { dst.append("null"); return; }
    let label = material_name(s,s.instances[id].material);
    if label.len == 0 { dst.append("null"); }
    else { json::format_string(dst,label); }
}
