// Keep texture, light, geometry and output identical in both paths.
import shot from "../src";
import os;

fn prepare(s: Scene&, graph: bool) {
    var m = Mesh {};
    rectangle(m,float3_0,v(3.2,0,0),v(0,1.8,0));
    let ink = [v(0.7,0.2,0.06),v(0.13,0.24,0.7),v(0.28,0.09,0.5),v(0.29,0.83,0.52)];
    let image,err = texture_linear(s,2,2,ink);
    assert(err == "");
    let tint = v(0.82,0.62,0.3);
    instance(s,add_mesh(s,m),Transform {},Material { albedo:tint,texture:if graph { -1 } else { image } });
    if graph {
        var g = shader::Graph {};
        let uv = shader::op(g,shader::Op.UV);
        let map = shader::image(g,image,uv);
        let dye = shader::input(g,shader::Parameter { "tint",shader::Kind.Color,tint });
        g.outputs.color = shader::op(g,shader::Op.Multiply,dye,map);
        let id,issue = shader::compile(s,g);
        assert(issue == "" && shader::bind(s,0,id) == "");
    }
    point_light(s,v(0.7,0.3,1),rgb(7));
    s.camera = Camera { eye:v(0,0,2),aim:float3_0,fov:46 };
}

fn measure(s: const Scene&, pixels: float3[>..]&) -> f64 {
    let start = clock_ns();
    render(s,Render { width:512,height:288,spp:1,bounces:1,jobs:1 },pixels);
    (clock_ns()-start)*1e-6
}

fn summary(label: const u8[:], var samples: f64[9]) {
    for i in 1..samples.len {
        var j = i;
        while j > 0 && samples[j] < samples[j-1] {
            swap(samples[j],samples[j-1]);
            j--;
        }
    }
    print(label," ms min ",samples[0]," median ",samples[4]," max ",samples[8]);
}

fn main() {
    var s = Scene {};
    var g = Scene {};
    prepare(s,false);
    prepare(g,true);
    var a: float3[>..] = [];
    var b: float3[>..] = [];
    var plain: f64[9] = [0;9];
    var graph: f64[9] = [0;9];
    measure(s,a);
    measure(g,b);
    for i in 9 {
        if i%2 == 0 { plain[i] = measure(s,a); graph[i] = measure(g,b); }
        else { graph[i] = measure(g,b); plain[i] = measure(s,a); }
        assert(a.len == 512*288 && a == b);
    }
    summary("texture",plain);
    summary("graph",graph);
    print("verified all ",a.len," pixels in each of 9 pairs");
}
