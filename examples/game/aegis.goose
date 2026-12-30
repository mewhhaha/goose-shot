// Two domed shields share one surface program and one lacquer texture.
// Bake their static finishes with --set baked=1 before exporting a GLB.
import shot from "../../src";

fn dome(m: Mesh&) {
    let n = 96;
    mesh_vertex(m,v(0,0,0.39),v(0,0,1),float2 { 0.5,0.5 });
    for row in 1..25 {
        let r: f32 = row/24.0;
        let z = sqrt(1-0.94*r*r);
        for col in n {
            let a: f32 = TAU*col/n;
            let x = r*trig::cos(a);
            let y = r*trig::sin(a);
            let normal = unit(v(0.94*0.49*x,0.94*0.49*y,0.911*z));
            mesh_vertex(m,v(0.911*x,0.911*y,0.39+0.49*(z-1)),normal,float2 { 0.5+0.49*x,0.5+0.49*y });
        }
        let base = 1+n*(row-1);
        for col in n {
            let i = base+col;
            let j = base+(col+1)%n;
            if row == 1 { mesh_face(m,0,i,j); }
            else {
                mesh_face(m,i-n,i,j);
                mesh_face(m,i-n,j,j-n);
            }
        }
    }
}

// One channel of relief and one of pale, inlaid ornament.
fn etching(s: Scene&) -> i32 {
    let size = 256;
    var ink: float3[>..] = [];
    for y in size {
        for x in size {
            let u: f32 = (x+0.5)/size-0.5;
            let w: f32 = (y+0.5)/size-0.5;
            let r = sqrt(u*u+w*w)/0.49;
            let a = trig::atan2(w,u);
            let petals = trig::cos(8*a);
            let leaf = 0.34+0.37*trig::pow(0.5+0.5*petals,3.8);
            let rays = abs(r-leaf);
            let ring = min(abs(r-0.82),abs(r-0.85));
            let gold = clamp(1.7-min(rays*85,ring*139),0.0,1.0);
            let tool = 0.074*trig::sin(128*a+trig::sin(52*r));
            let grain = texture::cloud(v(u*53,w*53,1),901);
            let light = 0.58+0.23*petals+tool+0.14*grain;
            let inlay = if r < leaf { 0.22+light*0.28 } else { light };
            // Premultiply relief by exposed paint coverage before filtering
            // so that a baked texel and a live sample agree at gold edges.
            ink.push(v(inlay*(1-gold),gold,grain));
        }
    }
    let id,err = texture_linear(s,size,size,ink);
    assert(err == "");
    id
}

fn glow(g: shader::Graph&) -> i32 {
    let n = shader::op(g,shader::Op.Normal);
    let eye = shader::op(g,shader::Op.View);
    let cosine = shader::op(g,shader::Op.Dot,n,eye);
    let facing = shader::op(g,shader::Op.Saturate,cosine);
    let edge = shader::op(g,shader::Op.Invert,facing);
    let width = shader::input(g,shader::Parameter { "width",shader::Kind.Scalar,rgb(0.42) });
    let gain = shader::op(g,shader::Op.Invert,width);
    let six = shader::scalar(g,6);
    let slope = shader::op(g,shader::Op.Multiply,gain,six);
    let k = shader::scalar(g,0.82);
    let exponent = shader::op(g,shader::Op.Add,slope,k);
    let weight = shader::op(g,shader::Op.Power,edge,exponent);
    let rim = shader::input(g,shader::Parameter { "rim",shader::Kind.Color,v(0.22,1.52,1.73) });
    shader::op(g,shader::Op.Multiply,rim,weight)
}

fn lacquer(s: Scene&, ink: i32) -> i32 {
    var g = shader::Graph {};
    let uv = shader::op(g,shader::Op.UV);
    let map = shader::image(g,ink,uv);
    let relief = shader::op(g,shader::Op.X,map);
    let ornament = shader::op(g,shader::Op.Y,map);
    let dark = shader::color(g,v(0.005,0.014,0.055));
    let tint = shader::input(g,shader::Parameter { "tint",shader::Kind.Color,v(0.007,0.45,0.49) });
    let enamel = shader::op(g,shader::Op.Multiply,relief,tint);
    let gold = shader::color(g,v(0.94,0.6,0.19));
    let inlay = shader::ramp(g,ornament,dark,gold);
    g.outputs.color = shader::op(g,shader::Op.Add,enamel,inlay);
    let matte = shader::scalar(g,0.43);
    let polished = shader::scalar(g,0.25);
    g.outputs.roughness = shader::ramp(g,ornament,matte,polished);
    let dielectric = shader::scalar(g,0.18);
    let metal = shader::scalar(g,0.74);
    g.outputs.metallic = shader::ramp(g,ornament,dielectric,metal);
    g.outputs.emission = glow(g);
    let program,err = shader::compile(s,g);
    assert(err == "");
    program
}

fn draw(s: Scene&, f: Frame) {
    var shell = Mesh {};
    dome(shell);
    var rim = Mesh {};
    ring(rim,0.879,0.997,0.139,0.027,96);
    var stud = Mesh {};
    uv_sphere(stud,0.027,12,6);
    for j in 24 {
        let t: f32 = (j+0.5)*TAU/24;
        assert(append_transformed(rim,stud,at(v(0.939*trig::cos(t),0.068,0.939*trig::sin(t)))) == "");
    }
    var boss = Mesh {};
    ring(boss,0.116,0.174,0.063,0.017,48);
    var stone = Mesh {};
    uv_sphere(stone,0.129,48,20);
    let glass = add_mesh(s,stone);
    let band = add_mesh(s,boss);
    let surface = add_mesh(s,shell);
    let frame = add_mesh(s,rim);
    let program = lacquer(s,etching(s));
    let brass = add_material(s,Material { albedo:v(0.96,0.56,0.21),metallic:0.87,roughness:0.33 });
    let width = shader::Parameter { "width",shader::Kind.Scalar,rgb(f.param("width")) };
    for side,i in [-1,1] {
        let origin = v(1.045*side,0,0);
        let turn = spin(v(0,1,0),-0.19*side);
        let rotation = mul(turn,spin(v(1,0,0),PI*0.5));
        let tint = if i == 0 { v(0.007,0.45,0.49) } else { v(0.77,0.042,0.016) };
        let enamel = add_material(s,Material { albedo:tint,clearcoat:0.16,roughness:0.43 });
        let index = s.instances.len;
        instance(s,surface,Transform { translation:origin,rotation:turn },enamel);
        add_node(s,-1,s.instances[index].transform,if i == 0 { "Tide" } else { "Ember" },index);
        let color = shader::Parameter { "tint",shader::Kind.Color,tint };
        let edge = shader::Parameter { "rim",shader::Kind.Color,if i == 0 { v(0.22,1.52,1.73) } else { v(2.31,0.56,0.073) } };
        assert(shader::bind(s,index,program,[color,edge,width],f.time) == "");
        if f.param("baked") > 0 {
            let settings = baker::Settings { width:256,height:256,channels:baker::Channels { emission:false } };
            assert(shader::bake(s,index,settings) == "");
        }
        instance(s,frame,Transform { translation:origin,rotation:rotation },brass);
        let pin = origin+rotate(turn,v(0,0,0.397));
        instance(s,band,Transform { translation:pin,rotation:rotation },brass);
        instance(s,glass,Transform { translation:pin,rotation:turn,scale:v(1,1,0.72) },
                 Material { albedo:tint*0.36,clearcoat:0.94,roughness:0.13,metallic:0.35 });
    }
    var floor = Mesh {};
    plane(floor,36,36);
    instance(s,add_mesh(s,floor),at(v(0,-0.997,0)),Material { albedo:v(0.018,0.026,0.053) });
    let angle = (f.time-0.5)*1.14;
    s.camera = Camera { eye:v(6.6*trig::sin(angle),0.51,6.6*trig::cos(angle)),aim:float3_0,fov:22 };
    s.environment = v(0.024,0.037,0.075);
    area_light(s,v(-2.2,3.9,3.6),float3_0,v(0,1,0),1.9,3.1,v(226,213,181));
    area_light(s,v(4,2,2),float3_0,v(0,1,0),2.2,3.3,v(121,113,139));
    directional(s,v(-0.2,-0.92,0.47),5,v(2.6,2.4,2.2));
}

fn main() {
    film(Film { title:"Aegis",frames:25,fps:24,render:Render { width:512,height:288,spp:8 },
                params:[Param { "width",0.48,0,1 },Param { "baked",0,0,1 }] },draw);
}
