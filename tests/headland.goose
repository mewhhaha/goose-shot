import shot from "../src";
import headland from "../library";

fn main() {
    var s = Scene {};
    let id = Transform {};
    assert(headland::cairn(s,"",id) == -1);
    assert(headland::cairn(s,"Hill",id,headland::Cairn { stones:7 }) == -1);
    assert(headland::rosette(s,"Plant",id,headland::Rosette { spread:0 }) == -1);
    assert(headland::lantern(s,"Glow",id,headland::Lantern { posts:1 }) == -1);
    assert(headland::lantern(s,"Glow",id,headland::Lantern {},0) == -1);
    assert(s.nodes.len == 0 && s.meshes.len == 0 && s.materials.len == 0 && s.instances.len == 0);

    // Reusing a seed under a different transform reproduces the local
    // geometry even when another generator runs between the two calls.
    let pier = add_node(s,-1,at(v(3,0,0)),"Pier");
    let a = headland::rosette(s,"Near",id,headland::Rosette {},pier);
    let lamp = headland::lantern(s,"Light",at(v(0,0,2)));
    let b = headland::rosette(s,"Far",at(v(0,0,4)),headland::Rosette {},pier);
    assert(a >= 0 && b >= 0 && lamp >= 0 && evaluate_nodes(s) == "");
    assert(find_node(s,"Globe",lamp) >= 0 && find_node(s,"Skirt") == -1);
    let first = s.instances[s.nodes[find_node(s,"Skirt",a)].instance_id];
    let last = s.instances[s.nodes[find_node(s,"Skirt",b)].instance_id];
    assert(first.transform.translation == v(3,0,0) && last.transform.translation == v(3,0,4));
    let x = s.meshes[first.mesh];
    let y = s.meshes[last.mesh];
    assert(x.vertex_count > 0 && x.vertex_count == y.vertex_count);
    for k in x.vertex_count {
        assert(s.positions[x.first_vertex+k] == s.positions[y.first_vertex+k]);
        assert(s.colors[x.first_vertex+k] == s.colors[y.first_vertex+k]);
    }
}
