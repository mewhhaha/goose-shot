// Scene skin export keeps the authored hierarchy intact. A separate set
// of glTF joints shares the logical nodes' animation samplers, so engines
// that turn joints into bones leave socket and prop paths alone.
namespace asset;
import .scene_skin;
import .asset_tracks;

root struct SceneSkins {
    names: u8[>..] = [],
    mirror: i64[>..] = [], // logical node -> glTF-only joint
    palette: i64[>..] = [], // mesh -> skin index
    attributes: i64[>..] = [], // mesh -> first of JOINTS_0 and WEIGHTS_0
}

// Reproduce the pose before accepting a changing surface. No edit to a
// posed vertex, normal, face or joint after rig::attach may slip through.
fn check_attachment(s: const Scene&, a: rig::Attachment, r: MeshRange) -> const u8[:] {
    if !check_range(a.first_vertex,r.vertex_count,s.bind_vertices.len) ||
       !check_range(a.first_face,r.face_count,s.bind_faces.len) ||
       a.palette < 0 || a.palette >= s.palettes.len ||
       a.node < 0 || a.node >= s.nodes.len { return "invalid scene skin binding"; }
    let node .= s.nodes[a.node];
    if node.parent != -1 || node.local != (Transform {}) || node.source_mesh >= 0 ||
       node.instance_id < 0 || node.instance_id >= s.instances.len ||
       s.instances[node.instance_id].mesh != a.mesh || s.instances[node.instance_id].transform != (Transform {}) {
        return "a scene skin needs its original identity root and mesh instance";
    }
    let p = s.palettes[a.palette];
    if !check_range(p.first_inverse,p.count,s.inverse_binds.len) || p.count > 65536 {
        return "invalid scene skin inverse binds";
    }
    var matrices: float4x4[>..] = [];
    let problem = rig::skin_matrices(s,p.first_joint,s.inverse_binds[p.first_inverse..p.first_inverse+p.count],matrices);
    if problem != "" { return problem; }
    var pose = Scene {};
    let vertices = s.bind_vertices[a.first_vertex..a.first_vertex+r.vertex_count];
    for &vertex in vertices {
        pose.positions.push(vertex.position);
        pose.normals.push(vertex.normal);
    }
    for f in s.bind_faces[a.first_face..a.first_face+r.face_count] {
        if min(f.x,min(f.y,f.z)) < 0 || max(f.x,max(f.y,f.z)) >= r.vertex_count { return "invalid skin bind face"; }
        pose.faces.push(f);
    }
    let local = MeshRange { 0,r.vertex_count,0,r.face_count };
    let err = pose_geometry(pose,local,true) { i => rig::blended(vertices[i].weights,matrices) };
    if err != "" { return err; }
    if pose.positions[..] != s.positions[r.first_vertex..r.first_vertex+r.vertex_count] ||
       pose.normals[..] != s.normals[r.first_vertex..r.first_vertex+r.vertex_count] {
        return "animation changed skin geometry after rig::attach";
    }
    let base = r.first_vertex as i32;
    for f,i in pose.faces {
        if s.faces[r.first_face+i] != (int3 { f.x+base,f.y+base,f.z+base }) {
            return "animation changed skin faces after rig::attach";
        }
    }
    ""
}

// All other streams, including rigid meshes between two skins, retain
// exactly the same ordering and contents across samples.
fn check_animation_geometry(base: const Scene&, s: const Scene&) -> const u8[:] {
    if s.attachments != base.attachments || s.palettes != base.palettes ||
       s.inverse_binds != base.inverse_binds || s.bind_vertices != base.bind_vertices ||
       s.bind_faces != base.bind_faces { return "animation changed skin binding, rest mesh or weights"; }
    let error = "animation changed mesh data. Use --export for a single deformed pose";
    if s.meshes != base.meshes || s.colors != base.colors || s.uvs1 != base.uvs1 || s.uvs != base.uvs {
        return error;
    }
    var vertex = 0;
    var face = 0;
    for a in s.attachments {
        if a.mesh < 0 || a.mesh >= s.meshes.len { return "invalid scene skin mesh"; }
        let r = s.meshes[a.mesh];
        if r.first_vertex < vertex || r.first_face < face ||
           s.positions[vertex..r.first_vertex] != base.positions[vertex..r.first_vertex] ||
           s.normals[vertex..r.first_vertex] != base.normals[vertex..r.first_vertex] ||
           s.faces[face..r.first_face] != base.faces[face..r.first_face] { return error; }
        let issue = check_attachment(s,a,r);
        if issue != "" { return issue; }
        vertex = r.first_vertex+r.vertex_count;
        face = r.first_face+r.face_count;
    }
    if s.positions[vertex..] != base.positions[vertex..] || s.normals[vertex..] != base.normals[vertex..] ||
       s.faces[face..] != base.faces[face..] { return error; }
    ""
}

// Build only geometry streams for the writer. Static saves and renderers
// continue to see the posed scene, even after an animated export.
fn bind_geometry(s: const Scene&, bind: Scene&, skins: SceneSkins&, clip: TransformClip) -> const u8[:] {
    bind.meshes.append(s.meshes);
    bind.positions.append(s.positions);
    bind.normals.append(s.normals);
    bind.faces.append(s.faces);
    bind.uvs.append(s.uvs);
    bind.uvs1.append(s.uvs1);
    skins.palette.resize(s.meshes.len,-1);
    skins.attributes.resize(s.meshes.len,-1);
    var placements: i64[>..] = [];
    placements.resize(s.meshes.len,0);
    for item in s.instances { placements[item.mesh]++; }
    var roots: bool[>..] = [];
    roots.resize(s.nodes.len,false);
    for a in s.attachments {
        if a.mesh < 0 || a.mesh >= s.meshes.len || skins.palette[a.mesh] >= 0 || placements[a.mesh] != 1 {
            return "a scene skin needs a dedicated mesh";
        }
        let r = s.meshes[a.mesh];
        let problem = check_attachment(s,a,r);
        if problem != "" { return problem; }
        skins.palette[a.mesh] = a.palette;
        roots[a.node] = true;
        for i in r.vertex_count {
            let v .= s.bind_vertices[a.first_vertex+i];
            bind.positions[r.first_vertex+i] = v.position;
            bind.normals[r.first_vertex+i] = v.normal;
        }
        let base = r.first_vertex as i32;
        for i in r.face_count {
            let f = s.bind_faces[a.first_face+i];
            bind.faces[r.first_face+i] = int3 { f.x+base,f.y+base,f.z+base };
        }
    }
    for target in clip.targets {
        if target.node < roots.len && roots[target.node] { return "animate the skin joints instead of the mesh node"; }
    }
    ""
}

fn skin_node(nodes: SceneNode[>..]&, names: u8[>..]&, parent: i64, local: Transform, name: const u8[:]) {
    nodes.push(SceneNode { parent: parent, local: local, start: names.len, name_len: name.len });
    names.append(name);
}

fn write_scene_skins(text: u8[>..]&, bin: u8[>..]&, views: u8[>..]&, acc: u8[>..]&,
                     s: const Scene&, nodes: SceneNode[>..]&, skins: SceneSkins&, view: i64&) -> const u8[:] {
    if bin.len + 64*s.inverse_binds.len + 24*s.bind_vertices.len > 1500000000 {
        return "skin exceeds glTF buffer limit";
    }
    skins.mirror.resize(nodes.len,-1);
    text.append(",\"skins\":[");
    let offset = 2*s.meshes.len;
    for p,id in s.palettes {
        if !check_range(p.first_joint,p.count,s.nodes.len) ||
           !check_range(p.first_inverse,p.count,s.inverse_binds.len) { return "invalid scene skin palette"; }
        let root = nodes.len;
        skin_node(nodes,skins.names,-1,Transform {},str("Armature_",id));
        if id > 0 { text.push(','); }
        format(text,"{\"skeleton\":",root,",\"inverseBindMatrices\":",view+offset,",\"joints\":[");
        for j in p.count {
            let index = p.first_joint+j;
            let source .= s.nodes[index];
            if skins.mirror[index] >= 0 { return "overlapping scene skin palettes"; }
            let parent = if source.parent < 0 { root } else { skins.mirror[source.parent] };
            skins.mirror[index] = nodes.len;
            if j > 0 { text.push(','); }
            format(text,nodes.len);
            skin_node(nodes,skins.names,parent,source.local,str("Skin_",id,"_",node_name(s,index)));
        }
        text.append("]}");
        format(views,",{\"buffer\":0,\"byteOffset\":",bin.len,",\"byteLength\":",64*p.count,"}");
        format(acc,",{\"bufferView\":",view,",\"componentType\":5126,\"count\":",p.count,",\"type\":\"MAT4\"}");
        bin.append(bytes_of(s.inverse_binds[p.first_inverse..p.first_inverse+p.count]));
        view++;
    }
    text.push(']');
    for a in s.attachments {
        let count = s.meshes[a.mesh].vertex_count;
        skins.attributes[a.mesh] = view+offset;
        for column in 2 {
            let ids = column == 0;
            let size = count*(if ids { 8 } else { 16 });
            format(views,",{\"buffer\":0,\"byteOffset\":",bin.len,",\"byteLength\":",size,",\"target\":34962}");
            format(acc,",{\"bufferView\":",view,",\"componentType\":",if ids { 5123 } else { 5126 },
                   ",\"count\":",count,",\"type\":\"VEC4\"}");
            view++;
            for &v in s.bind_vertices[a.first_vertex..a.first_vertex+count] {
                for k in 4 {
                    let link = if k < v.weights.links.len { v.weights.links[k] } else { rig::Influence { 0,0 } };
                    if ids { binary::write_u16le(bin,link.joint as u16); }
                    else { binary::write_f32le(bin,link.weight); }
                }
            }
        }
    }
    ""
}
