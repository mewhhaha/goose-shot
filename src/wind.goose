// Reusable wind weights, shared by a CPU pose and the game shader. Each
// child rotates about its own rest socket, then rides all parent rotations.
namespace wind;
import .species;
import .grass;
import .interchange;
import os;

struct Field {
    direction: float2 = float2 { 1,0 }, // world XZ
    origin: float2 = float2_0,
    seed: u32 = 1,
    strength: f32 = 0.21, // peak angular scale in radians
    speed: f32 = 3,       // world units per second
    width: f32 = 4,       // pulse half-width in world units
    turbulence: f32 = 0.35,
    loop_seconds: f32 = 0,
}

struct Motion { axis: float3 = float3_0, angle: f32 = 0, phase: f32 = 0 }

struct Vertex {
    root: float4 = float4_0,     // pivot XYZ, bend coefficient W
    branch: float4 = float4_0,
    twig: float4 = float4_0,
    flutter: float4 = float4_0,  // leaf socket XYZ, W is phase, zero disables
}

root struct Binding {
    vertices: Vertex[>..] = [],
    reach: f32 = 0, // conservative local displacement per radian
}

fn valid(f: const Field&) -> bool {
    return mesh_positive(length_sq(f.direction)) && texture::finite2(f.origin)
        && f.strength >= 0 && f.strength <= 0.75
        && f.speed >= 0.01 && f.speed <= 1e4 && f.width >= 0.01 && f.width <= 1e5
        && f.turbulence >= 0 && f.turbulence <= 1 && f.loop_seconds >= 0 && f.loop_seconds <= 1e5
        && (f.loop_seconds == 0 || f.width <= 0.5*f.speed*f.loop_seconds);
}

fn phase(f: const Field&) -> f32 { 6.2831853*uniform(f.seed) }

fn seconds(f: const Field&, t: f32) -> f32 {
    if f.loop_seconds == 0 { return t; }
    return t-floor(t/f.loop_seconds)*f.loop_seconds;
}

// A compact pulse travels along the prevailing direction. The crosswind
// depends on position relative to the front, so the loop joins smoothly.
fn sample(f: Field, world: float3, time: f32) -> float3 {
    if !valid(f) || !mesh_finite(world) || !is_finite(time) || f.strength == 0 { return float3_0; }
    let dir = normalize(f.direction);
    let side = float2 { -dir.y,dir.x };
    let p = float2 { world.x,world.z }-f.origin;
    var front = dot(p,dir)-f.speed*seconds(f,time);
    if f.loop_seconds > 0 {
        let span = f.speed*f.loop_seconds;
        front -= floor(front/span+0.5)*span;
    }
    let u = front/f.width;
    if !(abs(u) < 1) { return float3_0; }
    let gust = 1-u*u;
    let wave = dot(p,side)*1.73+front*2.37+phase(f);
    if !(abs(wave) <= 1e12) { return float3_0; }
    let heading = normalize(dir+side*(f.turbulence*trig::sin(wave)));
    return v(heading.x,0,heading.y)*(f.strength*gust*gust);
}

fn transform_ok(t: Transform) -> bool {
    mesh_finite(t.translation) && abs(length_sq(t.rotation)-1) < 0.0001 &&
        mesh_positive(t.scale.x) && t.scale.x == t.scale.y && t.scale.x == t.scale.z
}

fn motion(f: Field, t: Transform, time: f32, response: f32 = 1) -> Motion {
    if !transform_ok(t) || !(response > 0 && response <= 2) { return Motion {}; }
    let gust = sample(f,t.translation,time);
    let amplitude = length(gust);
    if !(amplitude > 0) { return Motion {}; }
    let axis = rotate(conjugate(normalize(t.rotation)),v(gust.z,0,-gust.x)/amplitude);
    let frequency = if f.loop_seconds > 0 { 43.982297/f.loop_seconds } else { 8.0 };
    let flutter = phase(f)+seconds(f,time)*frequency;
    if !(abs(flutter) <= 1e12) { return Motion {}; }
    return Motion { normalize(axis),amplitude*response,flutter };
}

fn pivot(a: float4) -> float3 { v(a.x,a.y,a.z) }
fn weight(c: float3, k: f32) -> float4 { float4 { c.x,c.y,c.z,k } }

fn bend(p: float3, axis: float3, turn: f32) -> float3 {
    let c = trig::cos(turn);
    return p*c + cross(axis,p)*trig::sin(turn) + axis*(dot(axis,p)*(1-c));
}

fn hinge(p: float3, joint: float4, m: Motion, leaf: bool, vector: bool) -> float3 {
    if joint.w == 0 { return p; }
    let center = if vector { float3_0 } else { pivot(joint) };
    let flex = if leaf { 1.1*trig::sin(joint.w+m.phase) } else { joint.w };
    return center+bend(p-center,m.axis,m.angle*flex);
}

fn apply(var p: float3, a: Vertex, m: Motion, vector: bool) -> float3 {
    if m.angle == 0 { return p; }
    p = hinge(p,a.flutter,m,true,vector);
    p = hinge(p,a.twig,m,false,vector);
    p = hinge(p,a.branch,m,false,vector);
    return hinge(p,a.root,m,false,vector);
}

fn point(p: float3, a: Vertex, m: Motion) -> float3 { apply(p,a,m,false) }
fn normal(n: float3, a: Vertex, m: Motion) -> float3 { apply(n,a,m,true) }

// Always seek from the immutable source mesh, even for the next frame.
fn deform(out: Mesh&, source: const Mesh&, binding: const Binding&, m: Motion) -> bool {
    let n = source.positions.len;
    if n == 0 || binding.vertices.len != n || source.normals.len != n || source.uvs.len != n || !valid_mesh_colors(source) ||
       (source.uvs1.len != 0 && source.uvs1.len != n) { return false; }
    out.positions.clear();
    out.normals.clear();
    out.uvs.clear();
    out.uvs1.clear();
    out.colors.clear();
    out.faces.clear();
    if m.angle == 0 {
        out.positions.append(source.positions);
        out.normals.append(source.normals);
    } else {
        for a,i in binding.vertices {
            out.positions.push(point(source.positions[i],a,m));
            out.normals.push(normal(source.normals[i],a,m));
        }
    }
    out.uvs.append(source.uvs);
    out.uvs1.append(source.uvs1);
    out.colors.append(source.colors);
    out.faces.append(source.faces);
    return true;
}

// By the triangle inequality and rotation invariance, the sum of each
// individual arc length on the rest vertex bounds the combined motion.
fn append_vertex(dst: Binding&, p: float3, a: Vertex) {
    var radius = a.root.w*length(p-pivot(a.root));
    radius += a.branch.w*length(p-pivot(a.branch));
    radius += a.twig.w*length(p-pivot(a.twig));
    if a.flutter.w != 0 { radius += 1.1*length(p-pivot(a.flutter)); }
    dst.reach = max(dst.reach,radius);
    dst.vertices.push(a);
}

fn chain(t: const species::Tree&, var idx: i64) -> Vertex {
    var a = Vertex { root: weight(t.pivot,0.31) };
    let radius = t.sections[0].radius;
    while idx > 0 {
        let b = t.branches[idx];
        let first = t.sections[b.first];
        let thin = 1-clamp(first.radius/radius,0.0,1.0);
        if b.depth == 1 { a.branch = weight(first.center,0.44+0.28*thin); }
        if b.depth == 2 { a.twig = weight(first.center,0.78+0.34*thin); }
        idx = b.parent;
    }
    return a;
}

fn bind_bark(dst: Binding&, t: const species::Tree&, wood: const Mesh&) -> bool {
    if t.branches.len == 0 || t.sections.len == 0 { return false; }
    let last = t.branches[t.branches.len-1];
    if last.first_vertex+last.vertex_count != wood.positions.len { return false; }
    dst.vertices.clear();
    dst.reach = 0;
    for b,i in t.branches {
        let weights = chain(t,i);
        for j in b.vertex_count {
            let row = j/(b.sides+1);
            // Pin the first ring and its cap. Other trunk centres rotate
            // rigidly around their shared base, preserving segment lengths.
            let fixed = i == 0 && (row == 0 || row == b.count);
            let a = if fixed { Vertex {} } else { weights };
            append_vertex(dst,wood.positions[b.first_vertex+j],a);
        }
    }
    return true;
}

fn bind_leaves(dst: Binding&, t: const species::Tree&, leaves: const Mesh&) -> bool {
    if t.leaves.len == 0 { return false; }
    let last = t.leaves[t.leaves.len-1];
    if last.first_vertex+last.vertex_count != leaves.positions.len { return false; }
    dst.vertices.clear();
    dst.reach = 0;
    for l in t.leaves {
        var a = chain(t,l.branch);
        let root = leaves.positions[l.first_vertex];
        a.flutter = weight(root,0.01+6.2831853*uniform(l.id as u32));
        for pt in leaves.positions[l.first_vertex..l.first_vertex+l.vertex_count] { append_vertex(dst,pt,a); }
    }
    return true;
}

fn bind_grass(dst: Binding&, c: const grass::Clump&, blades: const Mesh&) -> bool {
    if c.vertices.len == 0 || c.vertices.len != blades.positions.len { return false; }
    dst.vertices.clear();
    dst.reach = 0;
    for a,i in c.vertices {
        let root = c.blades[a.blade].root;
        let flex = 1.5*a.height*a.height*(1-a.stiffness);
        append_vertex(dst,blades.positions[i],Vertex { root: weight(root,flex) });
    }
    return true;
}

struct Entry { mesh: i32, offset: i64, count: i64, reach: f32 }

root struct Bundle {
    entries: Entry[>..] = [],
    bytes: u8[>..] = [],
}

// Copy once per reusable mesh. Positions let a loader detect vertex
// reordering rather than silently assigning weights to the wrong socket.
fn register(b: Bundle&, s: const Scene&, mesh: i32, binding: const Binding&) -> const u8[:] {
    if mesh < 0 || mesh >= s.meshes.len { return "invalid wind mesh ID"; }
    for e in b.entries { if e.mesh == mesh { return "duplicate wind mesh"; } }
    let m = s.meshes[mesh];
    if !asset::check_range(m.first_vertex,m.vertex_count,s.positions.len) || m.vertex_count != binding.vertices.len ||
       !(binding.reach >= 0 && is_finite(binding.reach)) { return "invalid wind binding"; }
    let start = b.bytes.len;
    b.bytes.append(bytes_of(s.positions[m.first_vertex..m.first_vertex+m.vertex_count]));
    b.bytes.append(bytes_of(binding.vertices[..]));
    b.entries.push(Entry { mesh,start,m.vertex_count,binding.reach });
    return "";
}

// Export a rigid GLB plus one versioned weight stream. Responses are in
// Scene.instances order. Zero disables wind on that instance.
fn save(b: const Bundle&, s: const Scene&, f: Field, prefix: const u8[:],
        responses: const f32[:] = []) -> const u8[:] {
    if !valid(f) || b.entries.len == 0 || prefix.len == 0 { return "invalid wind export"; }
    if responses.len != 0 && responses.len != s.instances.len { return "expected one wind response per instance"; }
    for k in responses { if !(k >= 0 && k <= 2) { return "wind response outside 0 to 2"; } }
    var nodes: SceneNode[>..] = [];
    let error = asset::node_table(s,nodes);
    if error != "" { return error; }
    var out: u8[>..] = [];
    let d = normalize(f.direction);
    out.append("{\"version\":1,\"stride\":64,\"attributes\":[\"CUSTOM0\",\"CUSTOM1\",\"CUSTOM2\",\"CUSTOM3\"],");
    format(out,"\"field\":{\"direction\":[",d.x,",",d.y,"],\"origin\":[",f.origin.x,",",f.origin.y,"],");
    format(out,"\"seed\":",f.seed,",\"phase\":",phase(f),",\"strength\":",f.strength,
           ",\"speed\":",f.speed,",\"width\":",f.width,",\"turbulence\":",f.turbulence,
           ",\"loop_seconds\":",f.loop_seconds,"},\"meshes\":[");
    var binding_for: i64[>..] = [];
    binding_for.resize(s.meshes.len,-1);
    for e,i in b.entries {
        if e.mesh < 0 || e.mesh >= s.meshes.len { return "wind source mesh missing"; }
        binding_for[e.mesh] = i;
        let m = s.meshes[e.mesh];
        if !asset::check_range(m.first_vertex,m.vertex_count,s.positions.len) ||
           m.vertex_count != e.count || e.offset < 0 || e.offset+76*e.count > b.bytes.len ||
           bytes_of(s.positions[m.first_vertex..m.first_vertex+m.vertex_count]) != b.bytes[e.offset..e.offset+12*e.count] {
            return "wind mesh changed after registration";
        }
        if i > 0 { out.push(','); }
        format(out,"{\"offset\":",e.offset,",\"vertices\":",e.count,",\"reach\":",e.reach,"}");
    }
    out.append("],\"instances\":[");
    var count = 0;
    var uniform_chain: bool[>..] = [];
    for node,i in nodes {
        // The GLB uses node-local transforms, even if a caller has yet to
        // update the flattened instance transform with evaluate_nodes.
        let valid_scale = (node.parent < 0 || uniform_chain[node.parent]) && transform_ok(node.local);
        uniform_chain.push(valid_scale);
        let id = node.instance_id;
        if id < 0 { continue; }
        let obj = s.instances[id];
        if obj.mesh < 0 || obj.mesh >= binding_for.len { return "invalid wind scene mesh"; }
        let j = binding_for[obj.mesh];
        if j < 0 { continue; }
        if !valid_scale || node.source_mesh >= 0 {
            return "wind instances and ancestors require positive uniform scale without shear";
        }
        let k: f32 = if responses.len > 0 { responses[id] } else { 1 };
        if count > 0 { out.push(','); }
        format(out,"{\"node\":",i,",\"binding\":",j,",\"response\":",k,
               ",\"displacement\":",b.entries[j].reach*f.strength*k,"}");
        count += 1;
    }
    if count == 0 { return "no wind instances in scene"; }
    out.append("]}\n");
    // The sidecar refers to every node by its original table index.
    // Request the same explicit node layout as other engine bindings.
    let checked = asset::check_scene(s);
    if checked != "" { return checked; }
    var glb: u8[>..] = [];
    var bindings = asset::ExportCosts {};
    bindings.node_meshes.resize(nodes.len,-1);
    let err = asset::encode_document(glb,s,true,asset::TransformClip {},bindings);
    if err != "" { return err; }
    if !write_file_atomic(str(prefix,".glb"),glb) { return "unable to write model file"; }
    if !write_file_atomic(str(prefix,".wind.bin"),b.bytes) ||
       !write_file_atomic(str(prefix,".wind.json"),out) { return "unable to write wind weights or manifest"; }
    return "";
}
