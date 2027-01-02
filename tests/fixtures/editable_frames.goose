import shot from "../../src";

// Three panels share one position stream. Their signed tangent frames
// cannot be recovered from the shared UVs after a character edit.
fn main() {
    let source = "build/frames/edit.gltf";
    var s = Scene {};
    assert(load_scene(s,source) == "");
    var model = character::Model {};
    var actor = rig::Skeleton {};
    var live = Mesh {};
    var posed: float4[6] = [float4_0;6];
    for obj,i in s.instances {
        assert(character::load_affine(model,source,i).message == "");
        character::instantiate(actor,model);
        var scales = character::rest_scales(model);
        let bind = character::bind_tangents(model);
        assert(bind.len == 6 && character::bind_tangents(model,1).len == 0);
        let original = bind[0];
        assert(character::deform(live,model,actor,0,[],scales[..],posed).message == "");
        let r = s.meshes[obj.mesh];
        let first = s.tangent_streams[obj.tangent].first;
        for t,j in posed {
            let k = r.first_vertex+j;
            assert(distance(live.positions[j],s.positions[k]) < 1e-6);
            assert(distance(live.normals[j],s.normals[k]) < 1e-6);
            assert(distance(t,s.tangents[first+j]) < 1e-6);
            s.positions[k] = live.positions[j];
            s.normals[k] = live.normals[j];
            s.tangents[first+j] = t;
        }
        // A sparse tangent-only target rotates five of six corners.
        // The reflected, stretched joint then turns a quarter turn.
        if i == 0 {
            assert(model.shapes[0].count == 0 && model.tangent_changes.len == 5);
            assert(original == float4 { 1,0,0,1 } && posed[0].w == -1);
            assert(distance(xyz(posed[0]),unit(v(-2,-1,0))) < 1e-6);
            assert(distance(xyz(posed[5]),v(0,-1,0)) < 1e-6);
            let before = posed[0];
            assert(character::deform(live,model,actor,0,[],scales[..],posed[..5]).message.len > 0);
            assert(character::deform(live,model,actor,0,[1e30,0],scales[..],posed).vertex == 0);
            assert(posed[0] == before && live.positions[0] == s.positions[r.first_vertex]);
            // Both expressions act in bind space. T = (3,1,0) projects
            // against N = (-1,1,2) to a multiple of (4,2,1) before skinning.
            assert(character::deform(live,model,actor,0,[0.25,0.5],scales[..],posed).message == "");
            assert(distance(live.normals[0],unit(v(-1,2,2))) < 1e-6);
            assert(distance(xyz(posed[0]),unit(v(-2,-2,1))) < 1e-6 && posed[0].w == -1);
            scales[0].z = 0;
            assert(character::deform(live,model,actor,0,[0,0],scales[..],posed).message == "");
            assert(distance(xyz(posed[0]),v(0,-1,0)) < 1e-6 && posed[0].w == 1);
            assert(bind[0] == original);
            assert(character::load_affine(model,source,8).message.len > 0);
            assert(character::bind_tangents(model)[0] == original);
        }
    }
    assert(save_scene(s,"build/frames/edited.glb") == "");
    // A geometry-only caller has to derive a new frame at export.
    for &item in s.instances { item.tangent = -1; }
    assert(save_scene(s,"build/frames/derived.glb") == "");
    assert(character::load(model,source,2).message == "");
    character::instantiate(actor,model);
    assert(character::deform(live,model,actor,0,[],[],posed).message == "");
    assert(posed[0] == float4 { 1,0,0,-1 });
    assert(character::load(model,"build/frames/unframed.gltf",2).message == "");
    character::instantiate(actor,model);
    assert(character::bind_tangents(model).len == 0 && model.tangent_changes.len == 0);
    assert(character::deform(live,model,actor,0,[],[],posed).message.len > 0);
    assert(character::deform(live,model,actor).message == "");
}
