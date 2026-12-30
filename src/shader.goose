// One-time checking and lowering to a bounded, straight-line program.
// Groups are ordinary Goose functions returning the ID of their last node.
namespace shader;
import .types;

let EYE: u8 = 1;
let CLOCK: u8 = 2;
let SECOND: u8 = 4;
var message: u8[256] = [0;256];
fn issue(index: i64, problem: const u8[:], subject: const u8[:] = "operation") -> const u8[:] {
    let text = str("shader ",subject," ",index," ",problem);
    let count = min(text.len,message.len);
    message[..count].move_from(text[..count]);
    message[..count]
}

fn add(g: Graph&, n: Node) -> i32 {
    let index = g.nodes.len as i32;
    g.nodes.push(n);
    index
}

fn op(g: Graph&, kind: Op, a: i32 = -1, b: i32 = -1, c: i32 = -1) -> i32 {
    add(g,Node { kind,a,b,c })
}

fn scalar(g: Graph&, value: f32) -> i32 {
    add(g,Node { op:Op.Constant,value:float3 { value,value,value } })
}

fn color(g: Graph&, value: float3) -> i32 {
    add(g,Node { op:Op.Constant,kind:Kind.Color,value:value })
}

fn vector(g: Graph&, value: float3) -> i32 {
    add(g,Node { op:Op.Constant,kind:Kind.Vector,value:value })
}

fn input(g: Graph&, param: Parameter) -> i32 {
    let i = g.inputs.len as i32;
    g.inputs.push(param);
    add(g,Node { op:Op.Uniform,index:i })
}

fn image(g: Graph&, texture: i32, coordinates: i32) -> i32 {
    add(g,Node { op:Op.Image,a:coordinates,index:texture })
}

// Reusable, normalized two-stop ramp, including exact endpoint colors.
fn ramp(g: Graph&, factor: i32, low: i32, high: i32) -> i32 {
    let t = op(g,Op.Saturate,factor);
    op(g,Op.Mix,low,high,t)
}

fn arity(opcode: Op) -> i64 {
    match opcode {
        Mix => 3,
        Add => 2, Multiply => 2, Dot => 2, Power => 2,
        Image => 1, Unit => 1, Invert => 1, Saturate => 1,
        Sin => 1, X => 1, Y => 1, Z => 1,
        _ => 0,
    }
}

fn valid_name(name: const u8[:]) -> bool {
    if name.len == 0 { return false; }
    for c,i in name {
        if c != '_' && !(c >= 'a' && c <= 'z') && !(c >= 'A' && c <= 'Z') &&
           !(i > 0 && c >= '0' && c <= '9') { return false; }
    }
    true
}

fn finite(p: float3) -> bool { is_finite(p.x) && is_finite(p.y) && is_finite(p.z) }

fn check_inputs(params: const Parameter[:]) -> const u8[:] {
    for &p,i in params {
        if !valid_name(p.name) || !finite(p.value) { return issue(i,"invalid name or value","parameter"); }
        for &earlier in params[..i] {
            if earlier.name == p.name { return issue(i,"duplicate name","parameter"); }
        }
    }
    ""
}

// Scalar registers are splatted into three lanes. This also implements
// scalar × color and scalar × vector without an implicit color/vector cast.
fn infer(n: Node&, prior: const Node[:], params: const Parameter[:], images: i64) -> const u8[:] {
    n.flags = 0;
    var kinds: Kind[3] = [Kind.Scalar;3];
    let needed = arity(n.op);
    for id,i in [n.a,n.b,n.c] {
        if i >= needed {
            if id != -1 { return "unexpected input"; }
            continue;
        }
        if id < 0 || id >= prior.len { return "missing or cyclic input"; }
        kinds[i] = prior[id].kind;
        n.flags = n.flags | prior[id].flags;
    }
    let a = kinds[0];
    let b = kinds[1];
    let c = kinds[2];
    match n.op {
        Constant => { if !finite(n.value) { return "non-finite constant"; } },
        Uniform => {
            if n.index < 0 || n.index >= params.len { return "missing parameter"; }
            n.kind = params[n.index].kind;
        },
        UV => { n.kind = Kind.Vector; },
        UV1 => { n.kind = Kind.Vector; n.flags = SECOND; },
        Position => { n.kind = Kind.Vector; },
        Normal => { n.kind = Kind.Vector; },
        View => { n.kind = Kind.Vector; n.flags = EYE; },
        Time => { n.kind = Kind.Scalar; n.flags = CLOCK; },
        Image => {
            if n.index < 0 || n.index >= images { return "unknown texture"; }
            if a != Kind.Vector { return "image needs a vector coordinate"; }
            n.kind = Kind.Color;
        },
        Add => {
            if a != b { return "add needs two inputs of the same type"; }
            n.kind = a;
        },
        Multiply => {
            if a != b && a != Kind.Scalar && b != Kind.Scalar { return "cannot multiply a vector by a color"; }
            n.kind = if a == Kind.Scalar { b } else { a };
        },
        Dot => {
            if a != Kind.Vector || b != Kind.Vector { return "dot needs two vectors"; }
            n.kind = Kind.Scalar;
        },
        Unit => {
            if a != Kind.Vector { return "unit needs a vector"; }
            n.kind = Kind.Vector;
        },
        Invert => { n.kind = a; },
        Saturate => { n.kind = a; },
        Mix => {
            if a != b || c != Kind.Scalar { return "mix needs matching endpoints and a scalar weight"; }
            n.kind = a;
        },
        Power => {
            if a != Kind.Scalar || b != Kind.Scalar { return "power needs two scalars"; }
            n.kind = Kind.Scalar;
        },
        Sin => {
            if a != Kind.Scalar { return "sine needs a scalar"; }
            n.kind = Kind.Scalar;
        },
        X => { n.kind = Kind.Scalar; }, Y => { n.kind = Kind.Scalar; }, Z => { n.kind = Kind.Scalar; },
    }
    ""
}

fn check_outputs(o: Outputs, nodes: const Node[:]) -> const u8[:] {
    if o == (Outputs {}) { return "shader needs at least one output"; }
    if o.offset != -1 {
        if o.offset < 0 || o.offset >= nodes.len { return issue(o.offset,"unknown vertex offset"); }
        if o != (Outputs { offset:o.offset }) { return "separate vertex and surface programs"; }
        if nodes[o.offset].kind != Kind.Vector { return issue(nodes[o.offset].source,"vertex offset needs a vector"); }
        for &n in nodes {
            if n.op == Op.Normal { return issue(n.source,"Normal is unavailable for position-only deformation"); }
            if n.op == Op.View { return issue(n.source,"View is unavailable for position-only deformation"); }
            if n.op == Op.Image { return issue(n.source,"Image is unavailable for position-only deformation"); }
            if n.op == Op.UV || n.op == Op.UV1 { return issue(n.source,"UV is unavailable for position-only deformation"); }
        }
        return "";
    }
    for id,i in [o.color,o.roughness,o.metallic,o.emission] {
        if id == -1 { continue; }
        if id < 0 || id >= nodes.len { return issue(id,"unknown output"); }
        if i == 0 || i == 3 {
            if nodes[id].kind != Kind.Color { return issue(nodes[id].source,"base color and emission need color outputs"); }
        } else if nodes[id].kind != Kind.Scalar { return issue(nodes[id].source,"roughness and metallic need scalar outputs"); }
    }
    ""
}

// Fold the common UV → image × tint path into a single lookup. Keep the
// source program for introspection, validation and engine translation.
fn specialize(o: Outputs, code: const Node[:]) -> ImagePlan {
    if o.color < 0 || o.roughness >= 0 || o.metallic >= 0 || o.emission >= 0 { return ImagePlan {}; }
    var id = o.color;
    var plan = ImagePlan {};
    if code[id].op == Op.Multiply {
        var other = code[id].b;
        id = code[id].a;
        if code[other].op == Op.Image { swap(id,other); }
        let tint = code[other];
        if tint.kind != Kind.Color { return ImagePlan {}; }
        if tint.op == Op.Constant { plan.scale = tint.value; }
        else if tint.op == Op.Uniform { plan.tint = tint.index; }
        else { return ImagePlan {}; }
    }
    let tex = code[id];
    if tex.op != Op.Image || code[tex.a].op != Op.UV { return ImagePlan {}; }
    plan.image = tex.index;
    plan
}

fn compile(s: Scene&, g: const Graph&) -> i32,const u8[:] {
    if g.nodes.len > MAX_NODES || g.inputs.len > MAX_NODES { return -1,"shader exceeds 96 operations or inputs"; }
    let invalid = check_inputs(g.inputs);
    if invalid.len > 0 { return -1,invalid; }
    var order: i32[MAX_NODES] = [-1;MAX_NODES];
    var code: Node[..MAX_NODES] = [];
    var flags: u8 = 0;
    while code.len < g.nodes.len {
        let start = code.len;
        var pending: i64 = 0;
        for node,i in g.nodes {
            if order[i] >= 0 { continue; }
            var n = node;
            n.source = i as i32;
            let count = arity(n.op);
            var ready = true;
            var refs: i32[3] = [-1;3];
            for index,j in [n.a,n.b,n.c] {
                if j >= count {
                    if index != -1 { return -1,issue(i,"unexpected input"); }
                    continue;
                }
                if index < 0 || index >= g.nodes.len { return -1,issue(i,"missing input"); }
                refs[j] = order[index];
                if refs[j] < 0 { ready = false; }
            }
            if !ready { pending = i; continue; }
            n.a = refs[0]; n.b = refs[1]; n.c = refs[2];
            let err = infer(n,code,g.inputs,s.textures.len);
            if err.len > 0 { return -1,issue(i,err); }
            order[i] = code.len as i32;
            flags = flags | n.flags;
            code.push(n);
        }
        if code.len == start {
            // A blocked consumer may be downstream of a cycle. Follow
            // unresolved inputs until an actual cycle member repeats.
            var seen: bool[MAX_NODES] = [false;MAX_NODES];
            while !seen[pending] {
                seen[pending] = true;
                let n = g.nodes[pending];
                for id in [n.a,n.b,n.c] {
                    if id >= 0 && order[id] < 0 { pending = id; break; }
                }
            }
            return -1,issue(pending,"cycle in shader inputs");
        }
    }
    let o = g.outputs;
    var ids = [o.color,o.roughness,o.metallic,o.emission,o.offset];
    for &id in ids {
        if id == -1 { continue; }
        if id < 0 || id >= g.nodes.len { return -1,issue(id,"unknown output"); }
        id = order[id];
    }
    let out = Outputs { ids[0],ids[1],ids[2],ids[3],ids[4] };
    let err = check_outputs(out,code);
    if err.len > 0 { return -1,err; }
    let program = Program { s.shader_operations.len,code.len,s.shader_parameters.len,g.inputs.len,out,flags,specialize(out,code) };
    let id = s.shader_programs.len as i32;
    s.shader_operations.append(code);
    s.shader_parameters.append(g.inputs);
    s.shader_programs.push(program);
    return id,"";
}

fn check_program(s: const Scene&, p: Program) -> const u8[:] {
    if p.start < 0 || p.size < 1 || p.size > MAX_NODES || p.start > s.shader_operations.len-p.size ||
       p.inputs < 0 || p.count < 0 || p.count > MAX_NODES || p.inputs > s.shader_parameters.len-p.count {
        return "invalid shader program range";
    }
    let params = s.shader_parameters[p.inputs..p.inputs+p.count];
    let invalid = check_inputs(params);
    if invalid.len > 0 { return invalid; }
    let code = s.shader_operations[p.start..p.start+p.size];
    var flags: u8 = 0;
    for node,i in code {
        var n = node;
        let err = infer(n,code[..i],params,s.textures.len);
        if err.len > 0 { return issue(i,err); }
        if n.kind != node.kind || n.flags != node.flags { return issue(i,"inconsistent compiled type or dependencies"); }
        flags = flags | n.flags;
    }
    if flags != p.flags { return "invalid shader dependencies"; }
    let output = check_outputs(p.outputs,code);
    if output.len > 0 { return output; }
    if p.simple != specialize(p.outputs,code) { return "inconsistent shader image plan"; }
    ""
}

fn validate(s: const Scene&) -> const u8[:] {
    for p in s.shader_programs {
        let problem = check_program(s,p);
        if problem.len > 0 { return problem; }
    }
    for b in s.shader_bindings {
        if b.program < 0 || b.program >= s.shader_programs.len || b.start < 0 ||
           b.start > s.shader_values.len-s.shader_programs[b.program].count || !is_finite(b.seconds) {
            return "invalid shader binding";
        }
    }
    for v in s.shader_values { if !finite(v) { return "invalid shader parameter value"; } }
    for &m in s.materials {
        if m.shader_id < -1 || m.shader_id >= s.shader_bindings.len { return "invalid shader binding index"; }
        if m.shader_id >= 0 && s.shader_programs[s.shader_bindings[m.shader_id].program].outputs.offset >= 0 {
            return "vertex program used as surface shader";
        }
        if m.shader_id >= 0 && (m.wear_layer >= 0 || m.unlit_base) { return "shader needs an ordinary lit material"; }
    }
    ""
}

fn copy(dst: Scene&, src: const Scene&, base: i32) {
    dst.shader_programs.clear(); dst.shader_programs.append(src.shader_programs);
    dst.shader_operations.clear(); dst.shader_operations.append(src.shader_operations);
    dst.shader_parameters.clear(); dst.shader_parameters.append(src.shader_parameters);
    dst.shader_bindings.clear(); dst.shader_bindings.append(src.shader_bindings);
    dst.shader_values.clear(); dst.shader_values.append(src.shader_values);
    for &p in dst.shader_programs { if p.simple.image >= 0 { p.simple.image += base; } }
    for &node in dst.shader_operations { if node.op == Op.Image { node.index += base; } }
}

fn lookup(params: const Parameter[:], arg: const Parameter&) -> i64,const u8[:] {
    for &param,i in params {
        if param.name != arg.name { continue; }
        if param.kind != arg.kind { return -1,issue(i,"wrong type","parameter"); }
        if !finite(arg.value) { return -1,issue(i,"non-finite value","parameter"); }
        return i,"";
    }
    return -1,"unknown shader parameter";
}

fn bind(s: Scene&, instance_id: i64, program: i32, overrides: const Parameter[:] = [],
        seconds: f32 = 0) -> const u8[:] {
    if instance_id < 0 || instance_id >= s.instances.len { return "unknown shader instance"; }
    if program < 0 || program >= s.shader_programs.len { return "unknown shader program"; }
    if !is_finite(seconds) { return "invalid shader time"; }
    let item = s.instances[instance_id];
    if item.material < 0 || item.material >= s.materials.len ||
       item.mesh < 0 || item.mesh >= s.meshes.len { return "invalid shader instance"; }
    if item.original >= 0 { return "reset the active variant before binding a shader"; }
    var m = s.materials[item.material];
    if m.projection.space != triplanar::Space.UV || m.unlit_base || m.wear_layer >= 0 || m.shader_id >= 0 { return "bind a shader to an ordinary lit material"; }
    let p = s.shader_programs[program];
    if p.outputs.offset >= 0 { return "bind a surface program, not a vertex offset"; }
    if (p.flags & SECOND) != 0 && !s.meshes[item.mesh].has_uv1 { return "shader requires TEXCOORD_1"; }
    let link,err = link_program(s,program,overrides,seconds);
    if err.len > 0 { return err; }
    m.shader_id = link;
    let id = atlas::copy_material(s,item.material,m);
    s.instances[instance_id].material = id;
    ""
}

fn binding(s: const Scene&, instance_id: i64) -> i32,const u8[:] {
    if instance_id < 0 || instance_id >= s.instances.len { return -1,"unknown shader instance"; }
    let mat = s.instances[instance_id].material;
    if mat < 0 || mat >= s.materials.len { return -1,"invalid shader instance"; }
    let index = s.materials[mat].shader_id;
    if index < 0 || index >= s.shader_bindings.len { return -1,"instance has no shader"; }
    return index,"";
}

fn set(s: Scene&, instance_id: i64, arg: Parameter) -> const u8[:] {
    let index,err = binding(s,instance_id);
    if err.len > 0 { return err; }
    let b = s.shader_bindings[index];
    let p = s.shader_programs[b.program];
    let at,invalid = lookup(s.shader_parameters[p.inputs..p.inputs+p.count],arg);
    if invalid.len > 0 { return invalid; }
    s.shader_values[b.start+at] = arg.value;
    ""
}

fn time(s: Scene&, instance_id: i64, seconds: f32) -> const u8[:] {
    let index,err = binding(s,instance_id);
    if err.len > 0 { return err; }
    if !is_finite(seconds) { return "invalid shader time"; }
    s.shader_bindings[index].seconds = seconds;
    ""
}


fn link_program(s: Scene&, program: i32, overrides: const Parameter[:], seconds: f32) -> i32,const u8[:] {
    let p = s.shader_programs[program];
    let err = check_program(s,p);
    if err.len > 0 { return -1,err; }
    if overrides.len > p.count { return -1,"too many shader parameters"; }
    let invalid = check_inputs(overrides);
    if invalid.len > 0 { return -1,invalid; }
    let params = s.shader_parameters[p.inputs..p.inputs+p.count];
    var values: float3[..MAX_NODES] = [];
    for &param in params { values.push(param.value); }
    for &arg in overrides {
        let at,issue0 = lookup(params,arg);
        if issue0.len > 0 { return -1,issue0; }
        values[at] = arg.value;
    }
    let id = s.shader_bindings.len as i32;
    s.shader_bindings.push(Binding { program,s.shader_values.len,seconds });
    s.shader_values.append(values);
    return id,"";
}

fn vertex(s: Scene&, program: i32, overrides: const Parameter[:] = [], seconds: f32 = 0) -> i32,const u8[:] {
    if program < 0 || program >= s.shader_programs.len { return -1,"unknown vertex program"; }
    if !is_finite(seconds) { return -1,"invalid shader time"; }
    if s.shader_programs[program].outputs.offset < 0 { return -1,"vertex shader needs a vector offset"; }
    return link_program(s,program,overrides,seconds);
}
