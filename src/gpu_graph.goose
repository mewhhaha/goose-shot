// Pack live shader graphs and wear layers into the trailing section of
// the WebGPU maps buffer. No generated WGSL or dynamic allocations cross
// the wire: every bound surface graph compiles to a bounded register
// program (<= 96 ops, <= 16 live vec3f registers), and every wear layer
// packs its mask, exposed material index and optional local-space rows.
namespace gpu_preview;
import .gpu_preview;

let MAX_GRAPH_REGS = 16;

// Encode a UV set in the sign of a one-based texture index. Zero is absent.
fn map_slot(index: i32, uv: u8) -> f32 {
    if uv == 1 { return -1-index; }
    index+1
}

fn graph_visit(code: const shader::Node[:], depth: const i32[:], root: i32,
               emitted: bool[shader::MAX_NODES]&, order: i32[..shader::MAX_NODES]&,
               remap: i32[shader::MAX_NODES]&) {
    if root < 0 || emitted[root] { return; }
    // Each of <=96 DAG nodes expands at most once, pushing <=4 entries (<=385 total).
    var stack: i32[..512] = [root];
    while stack.len > 0 {
        let token = stack[stack.len - 1];
        stack.pop();
        if token >= 128 {
            let id = token - 128;
            if !emitted[id] {
                emitted[id] = true;
                remap[id] = order.len as i32;
                order.push(id);
            }
            continue;
        }
        if emitted[token] { continue; }
        stack.push(token + 128);
        let n = code[token];
        let k = shader::arity(n.op);
        var kids: i32[3] = [n.a, n.b, n.c];
        if k >= 2 && depth[kids[1]] > depth[kids[0]] { swap(kids[0], kids[1]); }
        if k >= 3 {
            if depth[kids[2]] > depth[kids[1]] { swap(kids[1], kids[2]); }
            if depth[kids[1]] > depth[kids[0]] { swap(kids[0], kids[1]); }
        }
        var j = k - 1;
        while j >= 0 {
            if kids[j] >= 0 && !emitted[kids[j]] { stack.push(kids[j]); }
            j -= 1;
        }
    }
}

fn pack_shader(s: const Scene&, binding_id: i32,
               ops: float4[..shader::MAX_NODES]&, outs: i32[4]&) -> const u8[:] {
    ops.clear();
    outs = [-1, -1, -1, -1];
    if binding_id < 0 || binding_id >= s.shader_bindings.len { return "invalid shader binding uses CPU"; }
    let b = s.shader_bindings[binding_id];
    if b.program < 0 || b.program >= s.shader_programs.len || !is_finite(b.seconds) {
        return "invalid shader program uses CPU";
    }
    let p = s.shader_programs[b.program];
    if p.outputs.offset >= 0 || p.size < 1 || p.size > shader::MAX_NODES ||
       p.start < 0 || p.start > s.shader_operations.len - p.size ||
       b.start < 0 || b.start > s.shader_values.len - p.count {
        return "unsupported shader program uses CPU";
    }
    let code = s.shader_operations[p.start..p.start + p.size];
    var depth: i32[shader::MAX_NODES] = [0; shader::MAX_NODES];
    for &n, i in code {
        let k = shader::arity(n.op);
        var d: i32 = 1;
        if k >= 1 { d = max(d, depth[n.a] + 1); }
        if k >= 2 { d = max(d, depth[n.b] + 1); }
        if k >= 3 { d = max(d, depth[n.c] + 1); }
        depth[i] = d;
    }
    let roots: i32[4] = [p.outputs.color, p.outputs.roughness, p.outputs.metallic, p.outputs.emission];
    var root_order: i32[4] = [0, 1, 2, 3];
    for i in 4 {
        for j in i + 1..4 {
            let di = if roots[root_order[i]] >= 0 { depth[roots[root_order[i]]] } else { -1 };
            let dj = if roots[root_order[j]] >= 0 { depth[roots[root_order[j]]] } else { -1 };
            if dj > di { swap(root_order[i], root_order[j]); }
        }
    }
    var visited: bool[shader::MAX_NODES] = [false; shader::MAX_NODES];
    var order: i32[..shader::MAX_NODES] = [];
    var remap: i32[shader::MAX_NODES] = [-1; shader::MAX_NODES];
    for slot in root_order {
        graph_visit(code, depth, roots[slot], visited, order, remap);
    }
    let m = order.len;
    if m == 0 || m > shader::MAX_NODES { return "unsupported shader program uses CPU"; }

    var last_use: i32[shader::MAX_NODES] = [0; shader::MAX_NODES];
    for k in m {
        last_use[k] = k as i32;
        let n = code[order[k]];
        let arity = shader::arity(n.op);
        if arity >= 1 { last_use[remap[n.a]] = k as i32; }
        if arity >= 2 { last_use[remap[n.b]] = k as i32; }
        if arity >= 3 { last_use[remap[n.c]] = k as i32; }
    }
    for id in roots {
        if id >= 0 { last_use[remap[id]] = m as i32; }
    }

    var reg_of: i32[shader::MAX_NODES] = [-1; shader::MAX_NODES];
    var used: bool[MAX_GRAPH_REGS] = [false; MAX_GRAPH_REGS];
    for k in m {
        let n = code[order[k]];
        let arity = shader::arity(n.op);
        var ra: i32 = 0; var rb: i32 = 0; var rc: i32 = 0;
        if arity >= 1 { ra = reg_of[remap[n.a]]; }
        if arity >= 2 { rb = reg_of[remap[n.b]]; }
        if arity >= 3 { rc = reg_of[remap[n.c]]; }
        if arity >= 1 && last_use[remap[n.a]] == k { used[ra] = false; }
        if arity >= 2 && last_use[remap[n.b]] == k { used[rb] = false; }
        if arity >= 3 && last_use[remap[n.c]] == k { used[rc] = false; }
        var dst: i32 = -1;
        for r in MAX_GRAPH_REGS {
            if !used[r] { dst = r as i32; break; }
        }
        if dst < 0 { return "shader graph exceeds 16 WebGPU registers"; }
        if last_use[k] > k { used[dst] = true; }
        reg_of[k] = dst;

        let inst = match n.op {
            Constant => {
                let c = if n.kind == shader::Kind.Scalar { rgb(n.value.x) } else { n.value };
                float4 { c.x, c.y, c.z, (dst << 5) }
            },
            Uniform => {
                let raw = s.shader_values[b.start + n.index];
                let c = if n.kind == shader::Kind.Scalar { rgb(raw.x) } else { raw };
                float4 { c.x, c.y, c.z, (dst << 5) }
            },
            Time => float4 { b.seconds, b.seconds, b.seconds, (dst << 5) },
            UV => float4 { 0, 0, 0, 1 | (dst << 5) },
            UV1 => float4 { 0, 0, 0, 2 | (dst << 5) },
            Position => float4 { 0, 0, 0, 3 | (dst << 5) },
            Normal => float4 { 0, 0, 0, 4 | (dst << 5) },
            View => float4 { 0, 0, 0, 5 | (dst << 5) },
            Image => {
                if n.index < 0 || n.index >= s.textures.len { return "invalid shader texture uses CPU"; }
                float4 { ra, n.index, 0, 6 | (dst << 5) }
            },
            Add => float4 { ra, rb, 0, 7 | (dst << 5) },
            Multiply => float4 { ra, rb, 0, 8 | (dst << 5) },
            Dot => float4 { ra, rb, 0, 9 | (dst << 5) },
            Unit => float4 { ra, 0, 0, 10 | (dst << 5) },
            Invert => float4 { ra, 0, 0, 11 | (dst << 5) },
            Saturate => float4 { ra, 0, 0, 12 | (dst << 5) },
            Mix => float4 { ra, rb, rc, 13 | (dst << 5) },
            Power => float4 { ra, rb, 0, 14 | (dst << 5) },
            Sin => float4 { ra, 0, 0, 15 | (dst << 5) },
            X => float4 { ra, 0, 0, 16 | (dst << 5) },
            Y => float4 { ra, 0, 0, 17 | (dst << 5) },
            Z => float4 { ra, 0, 0, 18 | (dst << 5) },
        };
        ops.push(inst);
    }
    for id, i in roots {
        if id >= 0 { outs[i] = reg_of[remap[id]]; }
    }
    ""
}

fn wear_local_rows(t: Transform) -> float4, float4, float4, bool {
    if !finite3(t.translation) || !finite3(t.scale) ||
       abs(t.scale.x) <= 1e-30 || abs(t.scale.y) <= 1e-30 || abs(t.scale.z) <= 1e-30 {
        return float4_0, float4_0, float4_0, false;
    }
    let q2 = length_sq(t.rotation);
    if !is_finite(q2) || q2 <= 1e-12 { return float4_0, float4_0, float4_0, false; }
    let qinv = conjugate(normalize(t.rotation));
    let ex = rotate(qinv, v(1, 0, 0));
    let ey = rotate(qinv, v(0, 1, 0));
    let ez = rotate(qinv, v(0, 0, 1));
    let r0 = v(ex.x / t.scale.x, ey.x / t.scale.x, ez.x / t.scale.x);
    let r1 = v(ex.y / t.scale.y, ey.y / t.scale.y, ez.y / t.scale.y);
    let r2 = v(ex.z / t.scale.z, ey.z / t.scale.z, ez.z / t.scale.z);
    if !finite3(r0) || !finite3(r1) || !finite3(r2) { return float4_0, float4_0, float4_0, false; }
    return float4 { r0.x, r0.y, r0.z, t.translation.x },
           float4 { r1.x, r1.y, r1.z, t.translation.y },
           float4 { r2.x, r2.y, r2.z, t.translation.z }, true;
}

fn wear_channel(ch: ScalarChannel) -> i32 {
    match ch { Red => 0, Green => 1, Blue => 2, Alpha => 3 }
}

fn wear_is_procedural(s: const Scene&, mask: const wear::Mask&) -> bool {
    if mask.vertex || mask.texture < 0 || mask.texture >= s.textures.len { return false; }
    match s.textures[mask.texture] {
        Image _ => false,
        Procedural _ => true,
    }
}

fn wgpu_graph_needed(s: const Scene&) -> bool {
    for &m in s.materials {
        if m.shader_id >= 0 || m.wear_layer >= 0 { return true; }
    }
    false
}

fn wgpu_graph_check(s: const Scene&) -> const u8[:] {
    var ops: float4[..shader::MAX_NODES] = [];
    var outs: i32[4] = [-1; 4];
    for &m in s.materials {
        if m.shader_id >= 0 && m.wear_layer >= 0 { return "combined shader graph and wear uses CPU"; }
        if m.shader_id >= 0 {
            let err = pack_shader(s, m.shader_id, ops, outs);
            if err.len > 0 { return err; }
        } else if m.wear_layer >= 0 {
            if m.wear_layer >= s.wear_layers.len { return "invalid wear layer uses CPU"; }
            let layer .= s.wear_layers[m.wear_layer];
            if layer.exposed < 0 || layer.exposed >= s.materials.len ||
               layer.owner < 0 || layer.owner >= s.instances.len { return "invalid wear layer uses CPU"; }
            if !layer.mask.vertex && layer.mask.texture >= 0 {
                if layer.mask.texture >= s.textures.len { return "invalid wear layer uses CPU"; }
                if wear_is_procedural(s, layer.mask) {
                    let _, _, _, ok = wear_local_rows(s.instances[layer.owner].transform);
                    if !ok { return "degenerate wear transform uses CPU"; }
                }
            }
        }
    }
    ""
}

fn wgpu_graph_pack(s: const Scene&, maps: float4[>..]&) -> u32 {
    if !wgpu_graph_needed(s) { return 0; }
    let base = maps.len;
    let table_len = (s.materials.len + 3) / 4;
    for i in table_len { maps.push(float4_0); }
    var shader_offsets: i32[>..] = [];
    shader_offsets.resize(s.shader_bindings.len, 0);
    var wear_offsets: i32[>..] = [];
    wear_offsets.resize(s.wear_layers.len, 0);
    var ops: float4[..shader::MAX_NODES] = [];
    var outs: i32[4] = [-1; 4];
    for &m, mi in s.materials {
        var entry: i32 = 0;
        if m.shader_id >= 0 {
            if shader_offsets[m.shader_id] == 0 {
                let offset = (maps.len - base) as i32;
                let err = pack_shader(s, m.shader_id, ops, outs);
                assert(err == "");
                maps.push(float4 { ops.len, 0, 0, 0 });
                maps.push(float4 { outs[0], outs[1], outs[2], outs[3] });
                maps.append(ops);
                shader_offsets[m.shader_id] = offset;
            }
            entry = shader_offsets[m.shader_id];
        } else if m.wear_layer >= 0 {
            if wear_offsets[m.wear_layer] == 0 {
                let offset = (maps.len - base) as i32;
                let layer .= s.wear_layers[m.wear_layer];
                let mask .= layer.mask;
                let proc = wear_is_procedural(s, mask);
                var flags = wear_channel(mask.channel);
                if mask.invert { flags |= 4; }
                if mask.vertex { flags |= 8; }
                if proc { flags |= 16; }
                let tex_slot: f32 = if mask.vertex || mask.texture < 0 { 0 } else { map_slot(mask.texture, mask.uv_set) };
                maps.push(float4 { layer.exposed, tex_slot, flags, mask.amount });
                maps.push(float4 { mask.offset.x, mask.offset.y, mask.offset.z, 0 });
                if proc {
                    let r0, r1, r2, ok = wear_local_rows(s.instances[layer.owner].transform);
                    assert(ok);
                    maps.push(r0);
                    maps.push(r1);
                    maps.push(r2);
                }
                wear_offsets[m.wear_layer] = offset;
            }
            entry = -wear_offsets[m.wear_layer];
        }
        if entry != 0 {
            let word = base + mi / 4;
            let lane_idx = mi % 4;
            let val: f32 = entry;
            if lane_idx == 0 { maps[word].x = val; }
            else if lane_idx == 1 { maps[word].y = val; }
            else if lane_idx == 2 { maps[word].z = val; }
            else { maps[word].w = val; }
        }
    }
    base as u32
}
