import shot from "../src";
import ply from "../readers";

fn invalid(model: Scene&, file: const importer::File&, log: importer::Result&) -> const u8[:] {
    var cube = Mesh {};
    box(cube,float3_1);
    instance(model,add_mesh(model,cube),Transform {},Material {});
    model.faces[0].x = -1;
    ""
}

fn main() {
    var s = Scene {};
    var original = Mesh {};
    box(original,float3_1);
    instance(s,add_mesh(s,original),Transform {},Material { roughness:0.11 });
    directional(s,v(-1,-1,0),0,rgb(3.2));
    s.camera.eye = v(1,2,4);
    let path = "readers/triangle.ply";
    var result = importer::Result {};
    let reader = ply::readers[0];
    assert(importer::check([reader,reader]) != "");
    assert(importer::check([reader,importer::Reader { "other",[".ply"] }]) != "");
    assert(importer::check([importer::Reader { "built-in",[".obj"] }]) != "");
    let unsupported = importer::Settings { require:["animation"] };
    assert(!importer::load_scene(s,path,ply::readers,result,unsupported,ply::read));
    assert(starts_with(result.error,"readers/triangle.ply [ascii-ply]"));
    assert(!importer::load_scene(s,path,ply::readers,result,importer::Settings {},invalid));
    assert(ends_with(result.error,"face index outside its mesh"));
    assert(s.instances.len == 1 && s.positions == original.positions && s.materials[0].roughness == 0.11);
    assert(s.camera.eye == v(1,2,4) && s.suns.len == 1);
    assert(importer::load_scene(s,path,ply::readers,result,ply::read));
    assert(result.error.len == 0 && s.positions.len == 3 && s.faces.len == 1);
    assert(s.camera.eye == v(1,2,4) && s.suns.len == 1 && s.normals[1].z > 0.999);
    let cm = importer::Settings { options:["units=cm"],require:["triangles"] };
    assert(!importer::load_mesh(original,path,ply::readers,result,cm,invalid));
    assert(original.faces.len == 12);
    assert(importer::load_mesh(original,path,ply::readers,result,cm,ply::read));
    assert(original.positions.len == 3 && abs(original.positions[2].y-0.01) < 1e-6);
    assert(save_mesh(original,"build/triangle.glb") == "");
    assert(importer::load_scene(s,"build/triangle.glb",ply::readers,result,importer::Settings {},invalid));
    assert(abs(s.positions[2].y-0.01) < 1e-6);
    print("custom scene/mesh readers and rollback passed");
}
