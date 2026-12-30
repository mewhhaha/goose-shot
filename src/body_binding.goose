// One game body owns one collider and a group of visual parts. The
// supported physics roots never inherit scale or shear from an ancestor.
namespace rigid;
import .rigid;
import .scene_nodes;

fn vector_json(out: u8[>..]&, p: float3) {
    format(out,"[",p.x,",",p.y,",",p.z,"]");
}

// The supplied pose is the current body frame. The transforms on visual
// instances are local to it. An offset moves only the collision shape.
fn bind_body(s: Scene&, name: const u8[:], body: const Body&, pose: Transform,
             visuals: const i64[:], offset: float3 = float3_0) -> const u8[:] {
    if name.len == 0 || visuals.len == 0 { return "body needs a name and at least one visual"; }
    if !asset::valid_transform(pose) || pose.scale != float3_1 || !finite3(offset) {
        return "body needs a rigid pose and finite collider offset";
    }
    if !asset::finite(body.mass) || body.mass < 0 || !valid_surface(body.friction,body.restitution) ||
       !finite3(body.velocity) || !finite3(body.angular_velocity) {
        return "invalid body mass, velocity or surface";
    }
    var data: u8[>..] = [];
    data.append("{\"goose_body\":{\"version\":1,\"shape\":");
    match body.shape {
        Sphere b => {
            if !positive(b.radius) { return "invalid collider radius"; }
            format(data,"\"sphere\",\"radius\":",b.radius);
        },
        Box b => {
            if !positive(b.half.x) || !positive(b.half.y) || !positive(b.half.z) {
                return "invalid collider box half extents";
            }
            data.append("\"box\",\"half\":");
            vector_json(data,b.half);
        },
    }
    format(data,",\"mass\":",body.mass,",\"friction\":",body.friction,
           ",\"restitution\":",body.restitution,",\"offset\":");
    vector_json(data,offset);
    data.append(",\"velocity\":");
    vector_json(data,body.velocity);
    data.append(",\"angular_velocity\":");
    vector_json(data,body.angular_velocity);
    data.append("}}");
    for id,i in visuals {
        if id < 0 || id >= s.instances.len { return "body visual index out of bounds"; }
        if !asset::valid_transform(s.instances[id].transform) { return "invalid body visual transform"; }
        for earlier in visuals[..i] { if earlier == id { return "duplicate body visual"; } }
        for &node in s.nodes { if node.instance_id == id { return "body visual already bound"; } }
    }
    let root = add_node(s,-1,pose,name,-1,data);
    for id,i in visuals {
        let part = str("Visual",i);
        add_node(s,root,s.instances[id].transform,part,id);
    }
    return "";
}
