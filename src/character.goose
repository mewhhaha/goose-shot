namespace character;
import .character_skin;
import .character_tracks;
import .character_read;

fn load(model: Model&, path: const u8[:], skin: i64 = 0, node: i64 = -1) -> Diagnostic {
    load_file(model,path,skin,node,false)
}

// Keep scales on their original axes for matrix skinning. The default
// loader instead folds uniform scales into lengths for rigid IK.
fn load_affine(model: Model&, path: const u8[:], skin: i64 = 0, node: i64 = -1) -> Diagnostic {
    load_file(model,path,skin,node,true)
}

fn load_file(model: Model&, path: const u8[:], skin: i64, node: i64, affine: bool) -> Diagnostic {
    let glb = file_format::has_suffix(path,".glb");
    if !glb && !file_format::has_suffix(path,".gltf") {
        return Diagnostic { "expected a .glb or .gltf character" };
    }
    var data: u8[>..] = [];
    if !read_file(path,data) { return Diagnostic { "unable to read character" }; }
    var text: const u8[:] = data[..];
    var bin: const u8[:] = data[..0];
    if glb {
        let header,body,ok = asset::glb_chunks(data);
        if !ok { return Diagnostic { "invalid GLB 2.0 header or chunk range" }; }
        text = header;
        bin = body;
    }
    var scratch = Scene {};
    var next = Model { affine:affine };
    var diagnostic = Diagnostic {};
    let err = asset::with_document(scratch,path,text,bin,false) { source =>
        diagnostic = read_document(next,scratch,source,skin,node);
        diagnostic.message
    };
    if diagnostic.message.len > 0 { return diagnostic; }
    if err.len > 0 { return Diagnostic { err }; }
    model.affine = next.affine;
    model.skin = next.skin;
    model.text.clear();
    model.text.append(next.text);
    model.nodes.clear();
    model.nodes.append(next.nodes);
    model.joints.clear();
    model.joints.append(next.joints);
    model.palette.clear();
    model.palette.append(next.palette);
    model.inverse_binds.clear();
    model.inverse_binds.append(next.inverse_binds);
    model.parts.clear();
    model.parts.append(next.parts);
    model.positions.clear();
    model.positions.append(next.positions);
    model.normals.clear();
    model.normals.append(next.normals);
    model.tangents.clear();
    model.tangents.append(next.tangents);
    model.uvs.clear();
    model.uvs.append(next.uvs);
    model.uvs1.clear();
    model.colors.clear();
    model.uvs1.append(next.uvs1);
    model.colors.append(next.colors);
    model.faces.clear();
    model.faces.append(next.faces);
    model.bindings.clear();
    model.bindings.append(next.bindings);
    model.influences.clear();
    model.influences.append(next.influences);
    model.defaults.clear();
    model.defaults.append(next.defaults);
    model.targets.clear();
    model.targets.append(next.targets);
    model.shapes.clear();
    model.shapes.append(next.shapes);
    model.changes.clear();
    model.changes.append(next.changes);
    model.tangent_shapes.clear();
    model.tangent_shapes.append(next.tangent_shapes);
    model.tangent_changes.clear();
    model.tangent_changes.append(next.tangent_changes);
    model.clips.clear();
    model.clips.append(next.clips);
    model.tracks.clear();
    model.tracks.append(next.tracks);
    model.samples.clear();
    model.samples.append(next.samples);
    Diagnostic {}
}
