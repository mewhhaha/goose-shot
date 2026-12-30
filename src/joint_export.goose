// The body list uses the same root names supplied to bind_body.
// Engine-specific joint metadata travels beside the ordinary glTF.
namespace rigid;
import .ragdoll;
import .body_binding;
import json;
import os;

fn frame_json(out: u8[>..]&, p: float3, q: floatq) {
    out.append("{\"offset\":");
    vector_json(out,p);
    format(out,",\"rotation\":[",q.x,",",q.y,",",q.z,",",q.w,"]}");
}

fn save_joints(path: const u8[:], bodies: const Body[:], names: const u8[:][:],
               joints: const Joint[:], bindings: const Binding[:] = [], skeleton_size: i64 = 0) -> const u8[:] {
    var test = State {};
    let cfg = Config {};
    if !reset(test,bodies,cfg,joints) { return "invalid bodies or joint"; }
    if names.len != bodies.len || names.len == 0 { return "name every exported body"; }
    if skeleton_size < 0 || skeleton_size > 2147483647 || !mapped(bindings,bodies,skeleton_size) {
        return "invalid skeleton binding";
    }
    var out: u8[>..] = [];
    out.append("{\"version\":1,\"bodies\":[");
    for name,i in names {
        if name.len == 0 { return "empty body name"; }
        for previous in names[..i] { if previous == name { return "duplicate body name"; } }
        if i > 0 { out.push(','); }
        json::format_string(out,name);
    }
    format(out,"],\"skeleton_size\":",skeleton_size,",\"bindings\":[");
    for pair,i in bindings {
        if i > 0 { out.push(','); }
        format(out,"{\"body\":",pair.body,",\"joint\":",pair.joint,",\"local\":");
        frame_json(out,pair.local.translation,pair.local.rotation);
        out.push('}');
    }
    out.append("],\"joints\":[");
    for &j,i in joints {
        if i > 0 { out.push(','); }
        let kind = match j.kind { Ball => "ball", Hinge => "hinge", Fixed => "fixed" };
        format(out,"{\"kind\":\"",kind,"\",\"a\":",j.a,",\"b\":",j.b,",\"local_a\":");
        frame_json(out,j.local_a.offset,j.local_a.frame);
        out.append(",\"local_b\":");
        frame_json(out,j.local_b.offset,j.local_b.frame);
        format(out,",\"lower\":",j.lower,",\"upper\":",j.upper,",\"damping\":",j.damping,",\"collide\":");
        json::format_bool(out,j.collide);
        out.push('}');
    }
    out.append("]}\n");
    if !write_file_atomic(path,out) { return "could not save joint metadata"; }
    ""
}
