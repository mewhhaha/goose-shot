// glTF normal maps use a tangent VEC4. Derive a local frame from the same
// untransformed mesh UVs used by the renderer. Instances share this stream,
// including instances whose node scale mirrors an axis.
namespace asset;
import .asset_common;

struct TangentSum { u: float3 = float3_0, v: float3 = float3_0, signs: u8 = 0 }

fn tangent_frame(n: float3, sum: TangentSum) -> float4 {
    var t = sum.u - n * dot(n, sum.u);
    let len2 = length_sq(t);
    if len2 <= 1e-30 || !finite(len2) {
        // A collapsed chart or an unused vertex has no UV derivative.
        // Supply a finite perpendicular direction for glTF consumers.
        let axis = if abs(n.x) < 0.9 { v(1,0,0) } else { v(0,1,0) };
        t = axis - n * dot(n, axis);
    }
    t = normalize(t);
    // Strongly skewed charts can reverse cross(sumU,sumV) even when
    // all triangles agree. Only use the average at an ambiguous vertex.
    let sign: f32 = if sum.signs == 1 { 1.0 } else if sum.signs == 2 { -1.0 }
                    else if dot(cross(n, t), sum.v) < 0.0 { -1.0 } else { 1.0 };
    return float4 { t.x, t.y, t.z, sign };
}

// Shared by the high-to-low normal baker and the glTF tangent stream.
// When given the bind pose, return false on a changed corner sign.
fn tangent_sums<Source>(s: const Source&, r: MeshRange, sums: TangentSum[>..]&, second: bool,
                        rest: const float3[:] = [], normals: const float3[:] = []) -> bool {
    sums.clear();
    if rest.len != normals.len || (rest.len > 0 && rest.len != s.positions.len) { return false; }
    sums.resize(r.vertex_count, TangentSum {});
    let positions = s.positions[..];
    let uvs = if second { s.uvs1[..] } else { s.uvs[..] };
    for f in s.faces[r.first_face..r.first_face+r.face_count] {
        let ab = positions[f.y] - positions[f.x];
        let ac = positions[f.z] - positions[f.x];
        let p = uvs[f.y] - uvs[f.x];
        let q = uvs[f.z] - uvs[f.x];
        let det = p.x*q.y - p.y*q.x;
        if abs(det) < 1e-20 || !finite(det) { continue; }
        let u = ab*q.y - ac*p.y;
        let v0 = ac*p.x - ab*q.x;
        let su = length_sq(u);
        let sv = length_sq(v0);
        let face = cross(ab, ac);
        let area = length(face);
        if su <= 1e-30 || sv <= 1e-30 || !finite(su) || !finite(sv) || !finite(area) { continue; }
        // Weight unit directions by geometric area. A duplicated vertex
        // at a hard edge or UV seam accumulates its own frame.
        let signed_area = if det < 0.0 { -area } else { area };
        let du = u * (signed_area / sqrt(su));
        let dv = v0 * (signed_area / sqrt(sv));
        var original = float3_0;
        if rest.len > 0 { original = cross(rest[f.y]-rest[f.x],rest[f.z]-rest[f.x]); }
        for index in [f.x, f.y, f.z] {
            let sum .= sums[index - r.first_vertex];
            sum.u += du;
            sum.v += dv;
            // Comparing the face to the normal also detects a morph
            // that turns the geometry over without changing its UVs.
            let facing = dot(face,s.normals[index]);
            if facing != 0 && finite(facing) {
                sum.signs |= if (facing < 0) == (det < 0) { 1 } else { 2 };
                // Inverting one triangle can leave an average unchanged
                // when its neighbours dominate all three shared vertices.
                if rest.len > 0 {
                    let before = dot(original,normals[index]);
                    if before != 0 && finite(before) && (before < 0) != (facing < 0) { return false; }
                }
            }
        }
    }
    true
}

fn frame_geometry(s: const Scene&, id: i64, uv: i64) -> u64 {
    let m = s.meshes[id];
    let start = m.first_vertex;
    let end = start+m.vertex_count;
    let chart = if uv == 1 { s.uvs1[start..end] } else { s.uvs[start..end] };
    let a = hash_combine(::hash(bytes_of(s.positions[start..end])),::hash(bytes_of(s.normals[start..end])));
    let b = hash_combine(::hash(bytes_of(chart)),::hash(bytes_of(s.faces[m.first_face..m.first_face+m.face_count])));
    hash_combine(a,b)
}

fn frame_binding(s: const Scene&, mesh: i64, uv: i64) -> TangentStream {
    TangentStream { mesh,s.tangents.len,uv,if uv < 0 { 0 } else { frame_geometry(s,mesh,uv) } }
}

// Recheck once per mesh and chart in each world build. The placement
// table is only needed when a flattened shear needs a fresh frame.
root struct FrameCache {
    offsets: i64[>..] = [],
    values: float4[>..] = [],
    owner: i64[>..] = [],
    world: float4x4[>..] = [],
}

fn frame_source(s: const Scene&, target_id: i64, cache: FrameCache&) -> i32,i32,float4x4,const u8[:] {
    let low = s.instances[target_id];
    // Imported hierarchies with shear have a flattened render mesh, but
    // glTF writes the original local tangents under the full node matrix.
    // Averaging tangent directions after a shear gives a different frame.
    if low.frame_mesh == low.mesh || s.nodes.len == 0 { return low.mesh,low.tangent,float4x4_identity,""; }
    if cache.owner.len == 0 {
        cache.owner.resize(s.instances.len,-1);
        for &node,i in s.nodes {
            if node.parent < -1 || node.parent >= i || !valid_transform(node.local) ||
               node.instance_id < -1 || node.instance_id >= s.instances.len {
                return -1,-1,float4x4_identity,"invalid normal bake node hierarchy";
            }
            let local = matrix(node.local);
            cache.world.push(if node.parent < 0 { local } else { mul(cache.world[node.parent],local) });
            if node.instance_id >= 0 && node.source_mesh >= 0 { cache.owner[node.instance_id] = i; }
        }
    }
    let id = cache.owner[target_id];
    if id < 0 { return low.mesh,low.tangent,float4x4_identity,""; }
    let node .= s.nodes[id];
    return node.source_mesh,node.source_tangent,cache.world[id],"";
}

// Prepare a replacement after a material or mesh edit. Leave both the
// scene and the source frame untouched until the bake succeeds.
fn bake_frame(s: const Scene&, id: i64, uv: u8, cache: FrameCache&) -> const u8[:] {
    let obj = s.instances[id];
    if obj.tangent >= s.tangent_streams.len { return "invalid bake tangent"; }
    if obj.tangent >= 0 {
        let frame = s.tangent_streams[obj.tangent];
        if frame.generated_uv < 0 { return ""; }
        if frame.generated_uv == uv && frame.geometry == frame_geometry(s,obj.mesh,uv) { return ""; }
    }
    let src,_,world,err = frame_source(s,id,cache);
    if err != "" { return err; }
    if src < 0 || src >= s.meshes.len || obj.mesh < 0 || obj.mesh >= s.meshes.len {
        return "invalid bake tangent mesh";
    }
    let local = s.meshes[src];
    let placed = s.meshes[obj.mesh];
    if local.vertex_count != placed.vertex_count || (uv == 1 && !local.has_uv1) {
        return "invalid bake tangent chart";
    }
    if local.vertex_count > 536870912/16-cache.values.len { return "bake tangent storage exceeds 512 MiB"; }
    var sums: TangentSum[>..] = [];
    tangent_sums(s,local,sums,uv == 1);
    let linear = to3x3(world);
    let flip = determinant(linear) < 0;
    for &sum,i in sums {
        let t = tangent_frame(unit_normal(s.normals[local.first_vertex+i]),sum);
        if src == obj.mesh { cache.values.push(t); continue; }
        let d = mul(linear,xyz(t));
        if !finite(length_sq(d)) { return "invalid transformed bake tangent"; }
        cache.values.push(orthogonal_tangent(d,s.normals[placed.first_vertex+i],if flip { -t.w } else { t.w }));
    }
    ""
}

fn bind_frame(s: Scene&, id: i64, uv: u8, values: const float4[:]) {
    let mesh = s.instances[id].mesh;
    if s.instances[id].frame_mesh < 0 && s.instances[id].tangent < 0 { s.instances[id].frame_mesh = mesh; }
    if values.len == 0 { return; }
    let binding = frame_binding(s,mesh,uv);
    for a,i in s.tangent_streams {
        if a.mesh == mesh && a.generated_uv == uv && a.geometry == binding.geometry &&
           s.tangents[a.first..a.first+values.len] == values {
            s.instances[id].tangent = i as i32;
            return;
        }
    }
    s.instances[id].tangent = s.tangent_streams.len as i32;
    s.tangent_streams.push(binding);
    s.tangents.append(values);
}

fn tangent_stream(s: const Scene&, r: MeshRange, bin: u8[>..]&, second: bool = false) {
    var sums: TangentSum[>..] = [];
    tangent_sums(s,r,sums,second);
    for &sum, i in sums {
        let t = tangent_frame(unit_normal(s.normals[r.first_vertex+i]), sum);
        binary::write_f32le(bin, t.x);
        binary::write_f32le(bin, t.y);
        binary::write_f32le(bin, t.z);
        binary::write_f32le(bin, t.w);
    }
}

fn exports_image(s: const Scene&, id: i32) -> bool {
    if id < 0 || id >= s.textures.len { return false; }
    match s.textures[id] { Image _ => true, Procedural _ => false }
}

fn needs_tangents(s: const Scene&, material: i32) -> bool {
    exports_image(s,s.materials[material].normal_texture)
}

// Match the mesh that will be written, even if a composed shear needs a
// separate baked mesh for the renderer.
fn export_instance(s: const Scene&, node: const SceneNode&) -> Instance {
    var item = s.instances[node.instance_id];
    item.material = looks::original(item);
    if node.source_mesh >= 0 { item.mesh = node.source_mesh; item.tangent = node.source_tangent; }
    if item.tangent >= 0 && s.tangent_streams[item.tangent].generated_uv >= 0 { item.tangent = -1; }
    return item;
}

// Append only the necessary views after the four regular mesh accessors.
// Return the first free view index for the images.
fn write_tangents(s: const Scene&, bind: const Scene&, bin: u8[>..]&, views: u8[>..]&, acc: u8[>..]&,
                  indices: i64[:], nodes: const SceneNode[:], sets: const i32[:]) -> i64,const u8[:] {
    for &node in nodes {
        if node.instance_id < 0 { continue; }
        let item = export_instance(s,node);
        let key = tangent_key(s,item,sets);
        if key >= 0 { indices[key] = 0; continue; }
        // Mixed UV charts prevent generating one frame for all looks.
        // A consumer can derive a frame from the default normal map,
        // but glTF requires TANGENT for a lone anisotropy texture.
        let m .= s.materials[item.material];
        if !m.unlit_base && exports_image(s,m.anisotropy_texture) && !exports_image(s,m.normal_texture) {
            return 0,"anisotropy texture requires authored tangents or one shared UV chart across variants";
        }
    }
    var view = s.meshes.len * 2;
    var accessor = s.meshes.len * 4;
    for k in indices.len {
        if indices[k] < 0 { continue; }
        let stream = k-2*s.meshes.len;
        let r = s.meshes[if stream >= 0 { s.tangent_streams[stream].mesh } else { k/2 }];
        let start = bin.len;
        let size = r.vertex_count * 16;
        if start + size > 1500000000 { return 0,"glTF tangent stream exceeds the buffer limit"; }
        if stream >= 0 {
            let at = s.tangent_streams[stream].first;
            bin.append(bytes_of(s.tangents[at..at+r.vertex_count]));
        } else if bind.meshes.len > 0 { tangent_stream(bind,r,bin,k%2 == 1); }
        else { tangent_stream(s,r,bin,k%2 == 1); }
        format(views, ",{\"buffer\":0,\"byteOffset\":", start, ",\"byteLength\":", size,
               ",\"target\":34962}");
        format(acc, ",{\"bufferView\":", view, ",\"componentType\":5126,\"count\":",
               r.vertex_count, ",\"type\":\"VEC4\"}");
        indices[k] = accessor;
        accessor++;
        view++;
    }
    return view,"";
}

// A primitive has one TANGENT stream. A normal map on an override
// still needs one. If both UV sets are used, let the consumer derive
// the correct frame from the active material instead of writing a lie.
fn normal_set(s: const Scene&, mat: i32) -> i32 {
    let m .= s.materials[mat];
    // Unlit materials write only a base color. A zero-strength
    // procedural brush has neither an active nor an exported map.
    if m.unlit_base { return 0; }
    if needs_tangents(s,mat) { return if m.uv_sets.normal == 1 { 2 } else { 1 }; }
    if m.anisotropy <= 0.0 && !exports_image(s,m.anisotropy_texture) { return 0; }
    if m.anisotropy_texture >= 0 && m.uv_sets.anisotropy == 1 { 2 } else { 1 }
}

// A live procedural normal is absent from the glTF material. It uses
// the active triangle's gradients, even when a different chart would be
// written for a brush texture or another look.
fn procedural_normal(s: const Scene&, mat: i32) -> bool {
    s.materials[mat].normal_texture >= 0 && !needs_tangents(s,mat)
}

fn tangent_sets(s: const Scene&, sets: i32[>..]&) {
    for entry in s.variant_maps {
        let mask = normal_set(s,entry.material);
        sets.push(if entry.next >= 0 { mask | sets[entry.next] } else { mask });
    }
}

fn frame_mask(item: Instance, sets: const i32[:], mask: i32) -> i32 {
    if item.mapping < 0 { mask } else { mask | sets[item.mapping] }
}

fn tangent_key(s: const Scene&, item: Instance, sets: const i32[:]) -> i64 {
    if item.tangent >= 0 { return 2*s.meshes.len+item.tangent; }
    let mask = frame_mask(item,sets,normal_set(s,looks::original(item)));
    if mask == 0 || mask == 3 { return -1; }
    (item.mesh as i64)*2 + (mask-1)
}

// A map override can change which chart is needed, even for an initially
// unmapped primitive.
fn current_frame(s: const Scene&, id: i64, sets: const i32[:], cache: FrameCache&) -> const float4[:],const u8[:] {
    var obj = s.instances[id];
    let count = s.meshes[obj.mesh].vertex_count;
    if obj.tangent >= 0 {
        let frame = s.tangent_streams[obj.tangent];
        if frame.generated_uv < 0 { return s.tangents[frame.first..frame.first+count],""; }
    } else if obj.frame_mesh < 0 { return s.tangents[..0],""; }
    if procedural_normal(s,obj.material) { return s.tangents[..0],""; }
    obj.tangent = -1;
    let key = tangent_key(s,obj,sets);
    if key < 0 { return s.tangents[..0],""; }
    if cache.offsets.len == 0 { cache.offsets.resize(s.meshes.len*2,-1); }
    var first = cache.offsets[key];
    if first == -1 {
        // Evict old scratch before computing another large mesh. A cache
        // limit must never select triangle gradients for a smooth chart.
        if count > 536870912/16-cache.values.len {
            cache.values.clear();
            for &offset in cache.offsets { if offset < -1 { offset = -1; } }
        }
        let start = cache.values.len;
        let err = bake_frame(s,id,(key%2) as u8,cache);
        if err != "" { return s.tangents[..0],err; }
        // Non-negative offsets refer to immutable scene data. Negative
        // offsets below -1 refer to the current world build's scratch.
        first = if start < cache.values.len { -2-start } else { s.tangent_streams[s.instances[id].tangent].first };
        cache.offsets[key] = first;
    }
    if first >= 0 { return s.tangents[first..first+count],""; }
    let start = -2-first;
    return cache.values[start..start+count],"";
}

fn mixed_destination(s: const Scene&, item: Instance, sets: const i32[:], uv: u8) -> bool {
    if item.tangent >= 0 && s.tangent_streams[item.tangent].generated_uv < 0 { return false; }
    frame_mask(item,sets,if uv == 1 { 2 } else { 1 }) == 3
}

fn destination_frame(s: const Scene&, id: i64, uv: u8, mixed: bool, cache: FrameCache&) -> const u8[:] {
    if mixed { return ""; }
    let issue = bake_frame(s,id,uv,cache);
    if issue != "" { return issue; }
    if cache.values.len > 536870912/16-s.tangents.len { return "bake tangent storage exceeds 512 MiB"; }
    ""
}

fn destination_view(s: const Scene&, obj: Instance, mixed: bool, values: const float4[:]) -> const float4[:] {
    if mixed || values.len > 0 { return values; }
    let first = s.tangent_streams[obj.tangent].first;
    s.tangents[first..first+s.meshes[obj.mesh].vertex_count]
}

fn write_attributes(s: const Scene&, bin: u8[>..]&, views: u8[>..]&, acc: u8[>..]&,
                    ids: i64[:], colors: i64[:], view: i64&) -> bool {
    for &r,k in s.meshes {
        if !r.has_color { continue; }
        let size = r.vertex_count*16;
        if bin.len + size > 1500000000 { return false; }
        colors[k] = view+2*s.meshes.len;
        format(views,",{\"buffer\":0,\"byteOffset\":",bin.len,",\"byteLength\":",size,",\"target\":34962}");
        format(acc,",{\"bufferView\":",view,",\"componentType\":5126,\"count\":",r.vertex_count,",\"type\":\"VEC4\"}");
        bin.append(bytes_of(s.colors[r.first_vertex..r.first_vertex+r.vertex_count]));
        view++;
    }
    for &r,k in s.meshes {
        if !r.has_uv1 { continue; }
        let size = r.vertex_count*8;
        if bin.len + size > 1500000000 { return false; }
        ids[k] = view+2*s.meshes.len;
        format(views,",{\"buffer\":0,\"byteOffset\":",bin.len,",\"byteLength\":",size,",\"target\":34962}");
        format(acc,",{\"bufferView\":",view,",\"componentType\":5126,\"count\":",r.vertex_count,",\"type\":\"VEC2\"}");
        bin.append(bytes_of(s.uvs1[r.first_vertex..r.first_vertex+r.vertex_count]));
        view++;
    }
    return true;
}
