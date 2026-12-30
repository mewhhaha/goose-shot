import shot from "../src";
import os;

fn vertex_test() {
    var s = Scene {};
    var g = shader::Graph {};
    g.outputs.offset = shader::op(g,shader::Op.View);
    let _,bad = shader::compile(s,g);
    assert(bad == "shader operation 0 View is unavailable for position-only deformation");
    g.nodes[0].op = shader::Op.Position;
    let h = shader::op(g,shader::Op.Y,0);
    let weight = shader::op(g,shader::Op.Multiply,h,h);
    let strength = shader::input(g,shader::Parameter { "wind",shader::Kind.Scalar,rgb(0.5) });
    let gain = shader::op(g,shader::Op.Multiply,strength,weight);
    let dir = shader::vector(g,v(1,0,1));
    g.outputs.offset = shader::op(g,shader::Op.Multiply,gain,dir);
    let program,err = shader::compile(s,g);
    assert(err == "");
    let v0,failure = shader::vertex(s,program);
    assert(failure == "");
    // z' = z + 0.5 y². A +Z surface tilts to (0,-y,1).
    let heights: f32[4] = [0.0,0.25,0.5,1.0];
    for y in heights {
        let p = v(0.1,y,0);
        let q,n,issue = shader::deform(s,v0,p,v(0,0,1),0);
        assert(issue == "");
        assert(length(q-(p+v(1,0,1)*(0.5*y*y))) < 1e-6);
        assert(length(n-normalize(v(0,-y,1))) < 0.00015);
    }
    var m = Mesh {};
    panel(m);
    instance(s,add_mesh(s,m),Transform {},Material { albedo:v(0.23,0.45,0.75) });
    assert(shader::bind(s,0,program) != "");
    var fragment = shader::Graph {};
    let id = pattern_texture(s,Pattern { kind:PatternKind.Noise,use_uv:true });
    let uv = shader::op(fragment,shader::Op.UV);
    fragment.outputs.color = shader::image(fragment,id,uv);
    let surface,problem = shader::compile(s,fragment);
    assert(problem == "" && shader::bind(s,0,surface) == "");
    let stage = godot::Vertex { 0,v0,1.0 };
    assert(godot::save(s,"build/live-test",[stage,stage]) == "invalid or duplicate Godot vertex instance");
    assert(write_file_atomic("build/live-test.glb","previous"));
    let msg = godot::save(s,"build/live-test",[stage]);
    assert(msg == "shader operation 1 procedural Image needs shader::bake or an image texture");
    var bytes: u8[>..] = [];
    assert(read_file("build/live-test.glb",bytes) && bytes == "previous");
    assert(shader::bake(s,0,baker::Settings { width:32,height:32 }) == "");
    assert(save_scene(s,"build/baked-fallback.glb") == "");
    var loaded = Scene {};
    assert(load_scene(loaded,"build/baked-fallback.glb") == "");
    assert(loaded.materials[loaded.instances[0].material].texture >= 0);
}

fn bundle_test() {
    var s = Scene {};
    var mesh = Mesh {};
    panel(mesh);
    let shape = add_mesh(s,mesh);
    instance(s,shape,Transform {},Material { albedo:v(0.11,0.32,0.56),roughness:0.31 });
    var g = shader::Graph {};
    let a,issue = texture_linear(s,2,1,[float3_0,float3_1]);
    let b,second = texture_linear(s,1,1,[v(0.1,0.5,0.2)]);
    assert(issue == "" && second == "");
    let uv = shader::op(g,shader::Op.UV);
    let tint = shader::image(g,a,uv);
    let painting = shader::image(g,b,uv);
    g.outputs.color = shader::op(g,shader::Op.Multiply,tint,painting);
    let id,err = shader::compile(s,g);
    assert(err == "" && shader::bind(s,0,id) == "");
    let mat = s.materials[s.instances[0].material];
    assert(godot::save(s,"build/swatch") == "");
    var bytes: u8[>..] = [];
    assert(read_file("build/swatch.tex-1.png",bytes) && bytes.len > 16 && bytes[1..4] == "PNG");
    assert(mat == s.materials[s.instances[0].material] && mat.shader_id >= 0);
    var copy = Scene {};
    assert(load_scene(copy,"build/swatch.glb") == "");
    let plain = copy.materials[copy.instances[0].material];
    assert(plain.albedo == mat.albedo && plain.roughness == mat.roughness && plain.shader_id == -1);
    s.texels[0].z = 1.01;
    assert(godot::save(s,"build/swatch") == "Godot image input exceeds linear PNG range");
}

fn main() {
    vertex_test();
    bundle_test();
    print("position field, normal derivative, procedural fallback, two PNG inputs and rollback passed");
}
