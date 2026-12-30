// Linear blend skinning for imported glTF poses. Geometry has already
// received its local morph deltas. Bake directly to world space, where the
// skinned mesh node's transform cancels the inverse in the joint palette.
namespace asset;
import .asset_buffers;

let MAX_SKIN_SETS: i64 = 4;
struct SkinKey { skin: i64, primitive: i64, mesh: i32 }
fn hash(k: SkinKey) -> u64 {
    hash_combine(hash_combine(::hash(k.skin), ::hash(k.primitive)), ::hash(k.mesh))
}
struct SkinJob { key: SkinKey, attrs: json::Node?, instance: i64 }
struct SkinPalette { node: json::Node?, start: i64 = -1, end: i64 = -1 }

root struct SkinPlan {
    palettes: SkinPalette[>..] = [],
    world: float4x4[>..] = [],
    jobs: SkinJob[>..] = [],
    matrices: float4x4[>..] = [],
    remaining_bytes: i64 = 536870912,
    remaining_sets: i64 = 33554432,
    remaining_steps: i64 = 16777216,
    remaining_binds: i64 = 1048576,
}

fn bind_matrix(a: Stream, i: i64) -> float4x4 {
    var m = float4x4_identity;
    for j in 4 {
        let p = i*a.stride + j*16;
        m[j] = float4 { component_float(a,p), component_float(a,p+4),
                        component_float(a,p+8), component_float(a,p+12) };
    }
    return m;
}

fn read_palette(plan: SkinPlan&, id: i64, seen: const bool[:], parent: const i64[:],
                marks: i64[:], views: const View[:], accessors: json::Node?[:]) -> const u8[:] {
    let node = plan.palettes[id].node;
    let joints = json::member(node,"joints");
    let count = array_len(joints);
    var root = integer(json::member(node,"skeleton"));
    let bind = integer(json::member(node,"inverseBindMatrices"));
    if count < 1 || count > 65536 || count > seen.len || plan.matrices.len+count > 1048576 ||
       root < -1 || root >= seen.len || (root >= 0 && !seen[root]) {
        return "invalid or oversized glTF skeleton";
    }
    var scratch: u8[>..] = [];
    var inverse_bind = Stream {};
    if bind != -1 {
        if bind < 0 || bind >= accessors.len { return "invalid glTF inverse bind accessor"; }
        let rows = integer(json::member(accessors[bind],"count"));
        if rows < count || rows > plan.remaining_binds {
            return "invalid or oversized glTF inverse bind accessor";
        }
        plan.remaining_binds -= rows;
        inverse_bind = stream(views,accessors,bind,16,scratch,StreamRole.Bind);
        if inverse_bind.count < count { return "invalid glTF inverse bind matrices"; }
    }
    plan.palettes[id].start = plan.matrices.len;
    var joint = array_first(joints);
    let tag = id+1;
    for i in count {
        guard joint else { return "missing glTF joint"; }
        let j = integer(joint);
        if j < 0 || j >= seen.len || !seen[j] || marks[j] == tag {
            return "glTF joint missing from scene or repeated in skin";
        }
        // Positive marks are joints, negative marks are ancestors already
        // connected to this skeleton. Each path is checked only once.
        var k = j;
        while k != root && abs(marks[k]) != tag {
            plan.remaining_steps--;
            if plan.remaining_steps < 0 { return "glTF skeleton traversal limit exceeded"; }
            marks[k] = -tag;
            if parent[k] < 0 {
                if root >= 0 { return "glTF joints must share a skeleton root"; }
                root = k;
                break;
            }
            k = parent[k];
        }
        marks[j] = tag;
        var m = plan.world[j];
        if bind >= 0 {
            let b = bind_matrix(inverse_bind,i);
            if b[0].w != 0.0 || b[1].w != 0.0 || b[2].w != 0.0 || b[3].w != 1.0 {
                return "glTF inverse bind matrix must be affine";
            }
            m = mul(m,b);
        }
        for col in m { if !finite(xyz(col)) || !finite(col.w) { return "non-finite glTF joint matrix"; } }
        plan.matrices.push(m);
        joint .= joint.next;
    }
    plan.palettes[id].end = plan.matrices.len;
    return "";
}

struct SkinStream { data: Stream, offset: i64 }

// Sparse streams own decoded bytes. Store offsets until their shared
// backing array is complete. Interleaved and dense streams stay zero-copy.
fn skin_stream(views: const View[:], accessors: json::Node?[:], id: i64,
               role: StreamRole, count: i64, packed: u8[>..]&) -> SkinStream {
    if id < 0 || id >= accessors.len || integer(json::member(accessors[id],"count")) != count {
        return SkinStream { Stream {}, -1 };
    }
    var scratch: u8[>..] = [];
    let data = stream(views,accessors,id,4,scratch,role);
    if data.count == 0 { return SkinStream { Stream {}, -1 }; }
    if scratch.len > 0 {
        let at = packed.len;
        packed.append(scratch);
        return SkinStream { Stream { "", count, data.stride, data.component }, at };
    }
    let view = integer(json::member(accessors[id],"bufferView"));
    let start = integer(json::member(accessors[id],"byteOffset"),0);
    return SkinStream { Stream { views[view].bytes[start..], count, data.stride, data.component }, -1 };
}

struct SkinSet { joints: SkinStream, weights: SkinStream }
type SkinSets = SkinSet[..MAX_SKIN_SETS];

fn skin_sets(attrs: json::Node?, count: i64, views: const View[:], accessors: json::Node?[:],
             sets: SkinSets&, packed: u8[>..]&, plan: SkinPlan&) -> const u8[:] {
    guard attrs else { return "missing glTF skin attributes"; }
    var joints: i64[MAX_SKIN_SETS] = [-1; MAX_SKIN_SETS];
    var weights: i64[MAX_SKIN_SETS] = [-1; MAX_SKIN_SETS];
    var n = 1;
    var a .= attrs.first;
    while a {
        let key = a.key;
        let joint = starts_with(key,"JOINTS_");
        if joint || starts_with(key,"WEIGHTS_") {
            let offset = if joint { 7 } else { 8 };
            if key.len != offset+1 || key[offset] < '0' || key[offset] >= '0'+MAX_SKIN_SETS {
                return "glTF skin supports JOINTS_0 through JOINTS_3 and matching weights";
            }
            let i = (key[offset] as i64) - '0';
            n = max(n,i+1);
            if (joint && joints[i] != -1) || (!joint && weights[i] != -1) {
                return "duplicate glTF skin attribute";
            }
            if joint { joints[i] = integer(a); } else { weights[i] = integer(a); }
        }
        a .= a.next;
    }
    plan.remaining_sets -= n*count;
    if plan.remaining_sets < 0 { return "glTF skin influence limit exceeded"; }
    for i in n {
        let j = skin_stream(views,accessors,joints[i],StreamRole.Joints,count,packed);
        let w = skin_stream(views,accessors,weights[i],StreamRole.Weights,count,packed);
        if j.data.count != count || w.data.count != count {
            return "invalid or missing glTF JOINTS and WEIGHTS accessor pair";
        }
        sets.push(SkinSet { j, w });
    }
    for i in n {
        let pair .= sets[i];
        if pair.joints.offset >= 0 { pair.joints.data.bytes = packed[pair.joints.offset..]; }
        if pair.weights.offset >= 0 { pair.weights.data.bytes = packed[pair.weights.offset..]; }
    }
    return "";
}

fn blend_skin(sets: const SkinSet[:], matrices: const float4x4[:], i: i64) -> float4x4, bool {
    var blend: float4x4 = [float4_0; 4];
    var used: i64[..16] = [];
    var total: f32 = 0.0;
    for pair in sets {
        let j = pair.joints.data;
        let w = pair.weights.data;
        for lane in 4 {
            let index: i64 = if j.component == 5121 { j.bytes[i*j.stride+lane] }
                             else { binary::u16le(j.bytes,i*j.stride+lane*2) };
            let weight = component_float(w,i*w.stride + lane*component_width(w.component));
            if index >= matrices.len || !(weight >= 0.0 && weight <= 1.0) { return blend, false; }
            if weight == 0.0 { continue; }
            for prior in used { if prior == index { return blend, false; } }
            used.push(index);
            blend += matrices[index]*weight;
            total += weight;
        }
    }
    if total == 0.0 { return blend, false; }
    return blend/total, true;
}

fn pose_skin(s: Scene&, range: MeshRange, supplied: bool, sets: const SkinSet[:],
             matrices: const float4x4[:]) -> const u8[:] {
    pose_geometry(s,range,supplied) { vertex => blend_skin(sets,matrices,vertex) }
}

// Reuse the same normal, reflection and singular-blend handling for
// editable characters whose influence streams are already decoded.
fn pose_geometry<Blend>(s: Scene&, range: MeshRange, supplied: bool) -> const u8[:] {
    var generate = false;
    var reflected: bool[>..] = [];
    for i in range.vertex_count {
        let blend, ok = Blend(i);
        if !ok { return "invalid glTF joint index, repeated influence or skin weight"; }
        let k = range.first_vertex+i;
        let a = to3x3(blend);
        let det = determinant(a);
        let p = mul(a,s.positions[k]) + xyz(blend[3]);
        if !finite(p) || !finite(det) { return "non-finite glTF skinned vertex"; }
        s.positions[k] = p;
        if det < 0.0 {
            if reflected.len == 0 { reflected.resize(range.vertex_count,false); }
            reflected[i] = true;
        }
        if !supplied { continue; } // Flat shading uses the final triangles.
        // A weighted blend may be singular, even for rigid joints. Fill
        // missing normals from the final triangles in that case.
        var normal = float3_0;
        if det != 0.0 {
            let n = mul(transpose(inverse(a)),s.normals[k]);
            let len2 = length_sq(n);
            if finite(len2) && len2 > 0.0 { normal = n/sqrt(len2); }
        }
        if normal == float3_0 { generate = true; }
        s.normals[k] = normal;
    }
    if reflected.len > 0 {
        let v0 = range.first_vertex;
        for i in range.first_face..range.first_face+range.face_count {
            let f = s.faces[i];
            if reflected[f.x-v0] && reflected[f.y-v0] && reflected[f.z-v0] {
                s.faces[i] = int3 { f.x, f.z, f.y };
            }
        }
    }
    if generate { generate_normals(s,range); }
    return "";
}

// Clone only when two distinct poses share a source or a plain instance
// needs its original vertices. Keep static meshes and instance order intact.
fn copy_skin_mesh(s: Scene&, r: MeshRange) -> i32 {
    let v0 = s.positions.len;
    let f0 = s.faces.len;
    for i in r.first_vertex..r.first_vertex+r.vertex_count {
        let p = s.positions[i];
        let n = s.normals[i];
        let uv = s.uvs[i];
        s.positions.push(p);
        s.normals.push(n);
        s.uvs.push(uv);
        if s.uvs1.len > 0 { let second = s.uvs1[i]; s.uvs1.push(second); }
        if s.colors.len > 0 { let second = s.colors[i]; s.colors.push(second); }
    }
    let offset = (v0-r.first_vertex) as i32;
    for i in r.first_face..r.first_face+r.face_count {
        let f = s.faces[i];
        s.faces.push(int3 { f.x+offset, f.y+offset, f.z+offset });
    }
    let id = s.meshes.len as i32;
    s.meshes.push(MeshRange { v0, r.vertex_count, f0, r.face_count, r.has_uv1,r.has_color });
    return id;
}

fn apply_skins(s: Scene&, plan: SkinPlan&, seen: const bool[:], parent: const i64[:],
               views: const View[:], accessors: json::Node?[:]) -> const u8[:] {
    if plan.jobs.len == 0 { return ""; }
    var taken: bool[>..] = [];
    taken.resize(s.meshes.len,false);
    for instance in s.instances { if instance.mesh >= 0 { taken[instance.mesh] = true; } }
    var variants = dictionary<SkinKey,i64> {};
    var marks: i64[>..] = [];
    marks.resize(seen.len,0);
    // Finish copying all shared bind meshes before deforming any in place.
    for job, i in plan.jobs {
        let first = variants.get_or_insert(job.key,i);
        if first != i {
            s.instances[job.instance].mesh = s.instances[plan.jobs[first].instance].mesh;
            plan.jobs[i].instance = -1;
            continue;
        }
        let source = job.key.mesh;
        let r = s.meshes[source];
        plan.remaining_bytes -= ((if s.uvs1.len > 0 { 40 } else { 32 }) + (if s.colors.len > 0 { 16 } else { 0 }))*r.vertex_count + 12*r.face_count;
        if plan.remaining_bytes < 0 || s.positions.len + r.vertex_count > 2147483647 {
            return "glTF skinned geometry exceeds the import limit";
        }
        let dst = if taken[source] { copy_skin_mesh(s,r) } else { source };
        taken[source] = true;
        s.instances[job.instance].mesh = dst;
    }
    for job in plan.jobs {
        if job.instance < 0 { continue; }
        let id = job.key.skin;
        if plan.palettes[id].start < 0 {
            let err = read_palette(plan,id,seen,parent,marks,views,accessors);
            if err.len != 0 { return err; }
        }
        let range = s.meshes[s.instances[job.instance].mesh];
        var sets: SkinSets = [];
        var packed: u8[>..] = [];
        let err = skin_sets(job.attrs,range.vertex_count,views,accessors,sets,packed,plan);
        if err.len != 0 { return err; }
        let palette = plan.palettes[id];
        let supplied = integer(json::member(job.attrs,"NORMAL")) >= 0;
        let problem = pose_skin(s,range,supplied,sets,plan.matrices[palette.start..palette.end]);
        if problem.len != 0 { return problem; }
    }
    return "";
}
