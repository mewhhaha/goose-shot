import shot from "../src";

fn center(s: const Scene&, pass: Pass) -> float3 {
    var values: float3[>..] = [];
    render(s,Render { width:65,height:65,spp:1,bounces:1,pass:pass },values);
    values[32*65+32]
}

fn finish(s: const Scene&, i: i64) -> Material { s.materials[s.instances[i].material] }

fn invalid() {
    var s = Scene {};
    var g = shader::Graph {};
    let id = shader::op(g,shader::Op.Multiply,0,1);
    let scalar = shader::scalar(g,0.25);
    g.outputs.roughness = id;
    let _,cycle = shader::compile(s,g);
    assert(cycle == "shader operation 0 cycle in shader inputs");
    g.nodes[0].a = -1;
    let _,missing = shader::compile(s,g);
    assert(missing == "shader operation 0 missing input");
    let eye = shader::op(g,shader::Op.View);
    let color = shader::color(g,float3_1);
    g.nodes[0].a = eye;
    g.nodes[0].b = color;
    let _,type_error = shader::compile(s,g);
    assert(type_error == "shader operation 0 cannot multiply a vector by a color");
    assert(s.shader_programs.len == 0 && s.shader_operations.len == 0);
    g.nodes[0].a = scalar;
    let _,output = shader::compile(s,g);
    assert(output == "shader operation 0 roughness and metallic need scalar outputs");
    g.outputs.color = id; g.outputs.roughness = -1;
    let program,valid = shader::compile(s,g);
    assert(program == 0 && valid == "" && shader::validate(s) == "");
    assert(s.shader_programs[0].outputs.color == 3);
    s.shader_operations[3].a = 3;
    assert(shader::validate(s) == "shader operation 3 missing or cyclic input");
    clear_scene(s);
    assert(s.shader_programs.len == 0 && s.shader_operations.len == 0);
    var uv = shader::Graph {};
    let coords = shader::op(uv,shader::Op.UV);
    uv.outputs.color = shader::image(uv,5,coords);
    let _,bad = shader::compile(s,uv);
    assert(bad == "shader operation 1 unknown texture");

    // The last blocked node consumes a cycle without being part of it.
    var tail = shader::Graph {};
    let cycle_node = shader::op(tail,shader::Op.Invert,0);
    tail.outputs.roughness = shader::op(tail,shader::Op.Invert,cycle_node);
    let _,blocked = shader::compile(s,tail);
    assert(blocked == "shader operation 0 cycle in shader inputs");
}

fn test_directions() {
    var s = Scene {};
    var mesh = Mesh {};
    panel(mesh);
    for &n in mesh.normals { n = v(0.6,0,0.8); }
    instance(s,add_mesh(s,mesh),Transform {},Material {});
    var g = shader::Graph {};
    let n = shader::op(g,shader::Op.Normal);
    g.outputs.metallic = shader::op(g,shader::Op.Z,n);
    let arg = shader::input(g,shader::Parameter { "dir",shader::Kind.Vector,float3_0 });
    let axis = shader::op(g,shader::Op.Unit,arg);
    g.outputs.roughness = shader::op(g,shader::Op.X,axis);
    let program,err = shader::compile(s,g);
    assert(err == "" && shader::bind(s,0,program) == "");
    for z in [2,-2] {
        s.camera = Camera { eye:v(0,0,z),aim:float3_0,fov:36 };
        assert(abs(center(s,Pass.Metallic).x-0.8) < 1e-6);
    }
    assert(center(s,Pass.Roughness).x == 0);
    for scale in [1.0 as f32,1e-26,1e26] {
        assert(shader::set(s,0,shader::Parameter { "dir",shader::Kind.Vector,v(3,4,0)*scale }) == "");
        assert(abs(center(s,Pass.Roughness).x-0.6) < 1e-6);
    }
    assert(shader::bake(s,0,baker::Settings { width:8,height:8 }) == "");
    assert(abs(center(s,Pass.Metallic).x-0.8) < 1e-6);
}

fn test_eye() {
    var s = Scene {};
    var mesh = Mesh {};
    panel(mesh);
    let shape = add_mesh(s,mesh);
    let base = add_material(s,Material { albedo:v(0.13,0.15,0.19),roughness:0.66 });
    assert(name_material(s,base,"Lens") == "");
    instance(s,shape,Transform {},base);
    instance(s,shape,at(v(2,0,0)),base);
    let map,ok = texture_linear(s,1,1,[v(0.4,0.8,1)]);
    assert(ok == "");
    var g = shader::Graph {};
    let paint = shader::input(g,shader::Parameter { "paint",shader::Kind.Color,v(1,0.25,0.08) });
    let uv = shader::op(g,shader::Op.UV);
    let image = shader::image(g,map,uv);
    g.outputs.color = shader::op(g,shader::Op.Multiply,image,paint);
    let n = shader::op(g,shader::Op.Normal);
    let wo = shader::op(g,shader::Op.View);
    let facing = shader::op(g,shader::Op.Dot,n,wo);
    let edge = shader::op(g,shader::Op.Invert,facing);
    let black = shader::color(g,float3_0);
    g.outputs.emission = shader::ramp(g,edge,black,paint);
    let t = shader::op(g,shader::Op.Time);
    g.outputs.roughness = shader::op(g,shader::Op.Sin,t);
    let pos = shader::op(g,shader::Op.Position);
    g.outputs.metallic = shader::op(g,shader::Op.X,pos);
    let program,err = shader::compile(s,g);
    assert(err == "");
    let teal = shader::Parameter { "paint",shader::Kind.Color,v(0.5,0.5,0.7) };
    let bad = shader::Parameter { "paint",shader::Kind.Vector,float3_0 };
    assert(shader::bind(s,0,program,[bad]) == "shader parameter 0 wrong type");
    assert(s.shader_bindings.len == 0 && s.materials.len == 1);
    assert(shader::bind(s,0,program) == "");
    assert(shader::bind(s,1,program,[teal],PI*0.5) == "");
    assert(material_name(s,s.instances[0].material) == "Lens");
    assert(asset::check_scene(s) == "");
    s.camera = Camera { eye:v(0,0,2),aim:float3_0,fov:36 };
    let initial = center(s,Pass.Albedo);
    assert(length(initial-v(0.4,0.2,0.08)) < 0.00001);
    assert(length(center(s,Pass.Emission)) < 0.00001);
    s.camera.eye = v(1.7320508,0,1);
    assert(length(center(s,Pass.Emission)-v(0.5,0.125,0.04)) < 0.00001);
    assert(length(center(s,Pass.Beauty)-center(s,Pass.Emission)) < 0.00001);
    assert(length(center(s,Pass.Albedo)-initial) < 0.00001);
    s.camera.eye = v(0,0,2);
    let p = SamplePoint { v(0.26,0,0),v(0,0,1),float2_0,float3_0,true };
    let b = sample_material(s,s.materials[s.instances[1].material],p,v(0,0,1));
    assert(length(b.albedo-v(0.2,0.4,0.7)) < 0.00001 && b.roughness == 1 && b.metallic == 0.26);
    assert(shader::time(s,0,PI/6) == "");
    assert(abs(center(s,Pass.Roughness).x-0.5) < 0.00001);
    assert(shader::set(s,1,bad) != "");
    assert(shader::set(s,1,shader::Parameter { "paint",shader::Kind.Color,float3_0 }) == "");
    assert(sample_material(s,s.materials[s.instances[1].material],p).albedo == float3_0);
    assert(center(s,Pass.Albedo) == initial);
    assert(save_scene(s,"build/live-shader.glb") == "bake the shader or select its fallback before export");
    let size = s.textures.len;
    assert(shader::bake(s,0,baker::Settings { width:16,height:16 }) ==
           "shader operation 10 emission depends on view direction");
    assert(s.textures.len == size && finish(s,0).shader_id == 0);
    let cfg = baker::Settings { width:16,height:16,channels:baker::Channels { emission:false } };
    assert(shader::bake(s,0,cfg) == "");
    assert(length(center(s,Pass.Albedo)-initial) < 0.00001);
    assert(abs(center(s,Pass.Roughness).x-0.5) < 0.00001);
    assert(shader::fallback(s,1) == "");
    assert(finish(s,1) == s.materials[base]);
    assert(save_scene(s,"build/shader.glb") == "");
    var loaded = Scene {};
    assert(load_scene(loaded,"build/shader.glb") == "");
    loaded.camera = s.camera;
    assert(length(center(loaded,Pass.Albedo)-initial) < 0.005);
}

fn main() {
    invalid();
    test_directions();
    test_eye();
    print("typed graph checks, view response, instance inputs, clock, bake selection and fallback passed");
}
