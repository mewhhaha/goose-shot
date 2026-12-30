// CPU film and Godot wind rig use one displacement program.
// --bundle build/breeze exports the rest GLB and the live vertex stage.
import shot from "../../src";
import os;

fn leafy(m: Mesh&, origin: float3, extent: float3, width: f32) {
    let edge = unit(cross(extent,v(0,0,1)));
    let normal = unit(cross(edge,extent));
    let base = m.positions.len;
    for row in 11 {
        let t: f32 = row/10.0;
        let crest = trig::sin(t*PI);
        let point = origin+extent*t+v(0,0.12*crest,0.063*crest);
        let w = width*(0.012+crest);
        for col in [-1,0,1] {
            let p = point+edge*(w*col)-normal*(w*abs(col)*0.46);
            let n = unit(normal+edge*(col*0.46));
            mesh_vertex(m,p,n,float2 { (col+1)*0.5,t });
        }
        if row > 0 { mesh_strip(m,base+3*row-3,base+3*row,2); }
    }
}

fn fern(m: Mesh&) {
    let path = [v(0,0,0),v(-0.027,0.29,0),v(0.029,0.67,0.03),v(0.006,1.02,0.02),v(0.015,1.29,0)];
    let stem = spline(path,5,false);
    sweep(m,stem,0.021,12,true);
    for j in 9 {
        let side: f32 = if j%2 == 0 { -1 } else { 1 };
        let z: f32 = if j%3 == 0 { -0.22 } else { 0.19 };
        let extent = v(side*(0.66-0.046*j),0.105+0.026*j,z);
        let origin = stem[3+2*j];
        leafy(m,origin,extent,0.146-0.008*j);
    }
    leafy(m,path[3],v(-0.072,0.56,-0.05),0.095);
}

fn sway(s: Scene&, strength: f32) -> i32 {
    var g = shader::Graph {};
    let vertex = shader::op(g,shader::Op.Position);
    let height = shader::op(g,shader::Op.Y,vertex);
    let scale = shader::scalar(g,0.625);
    let t = shader::op(g,shader::Op.Multiply,height,scale);
    let h = shader::op(g,shader::Op.Saturate,t);
    let weight = shader::op(g,shader::Op.Multiply,h,h);
    let clock = shader::op(g,shader::Op.Time);
    let rate = shader::scalar(g,TAU);
    let angle = shader::op(g,shader::Op.Multiply,clock,rate);
    let wave = shader::op(g,shader::Op.Sin,angle);
    let influence = shader::op(g,shader::Op.Multiply,weight,wave);
    let wind = shader::input(g,shader::Parameter { "strength",shader::Kind.Scalar,rgb(0.42) });
    let gain = shader::op(g,shader::Op.Multiply,influence,wind);
    let axis = shader::vector(g,v(1,0,0.45));
    g.outputs.offset = shader::op(g,shader::Op.Multiply,gain,axis);
    let program,err = shader::compile(s,g);
    assert(err == "");
    let value = shader::Parameter { "strength",shader::Kind.Scalar,rgb(strength) };
    let link,issue = shader::vertex(s,program,[value]);
    assert(issue == "");
    link
}

fn pigment(s: Scene&) -> i32 {
    var g = shader::Graph {};
    let point = shader::op(g,shader::Op.Position);
    let height = shader::op(g,shader::Op.Y,point);
    let rate = shader::scalar(g,0.66);
    let t = shader::op(g,shader::Op.Multiply,height,rate);
    let deep = shader::color(g,v(0.006,0.093,0.084));
    let leaf = shader::input(g,shader::Parameter { "tip",shader::Kind.Color,v(0.43,0.78,0.061) });
    g.outputs.color = shader::ramp(g,t,deep,leaf);
    let program,err = shader::compile(s,g);
    assert(err == "");
    program
}

fn build(s: Scene&, seconds: f32, strength: f32, rest: bool) -> i32 {
    var plant = Mesh {};
    fern(plant);
    let wind = sway(s,strength);
    if !rest {
        for &p,i in plant.positions {
            let moved,n,err = shader::deform(s,wind,p,plant.normals[i],seconds);
            assert(err == "");
            p = moved;
            plant.normals[i] = n;
        }
    }
    let surface = pigment(s);
    instance(s,add_mesh(s,plant),Transform {},Material { albedo:v(0.14,0.46,0.09),roughness:0.66 });
    add_node(s,-1,Transform {},"Fern",0);
    assert(shader::bind(s,0,surface) == "");
    var pot = Mesh {};
    let profile = [float2 { 0,-0.49 },float2 { 0.261,-0.49 },float2 { 0.312,-0.436 },
                   float2 { 0.375,-0.04 },float2 { 0.375,0.021 },float2 { 0.326,0.021 },
                   float2 { 0.326,-0.05 },float2 { 0,-0.05 }];
    lathe_profile(pot,profile,32,55,true);
    instance(s,add_mesh(s,pot),Transform {},Material { albedo:v(0.65,0.181,0.063),roughness:0.52 });
    var rim = Mesh {};
    ring(rim,0.325,0.389,0.069,0.012,48);
    instance(s,add_mesh(s,rim),Transform {},Material { albedo:v(0.93,0.64,0.33),roughness:0.43 });
    var soil = Mesh {};
    cylinder(soil,0.329,0.06,48,true);
    instance(s,add_mesh(s,soil),at(v(0,-0.028,0)),Material { albedo:v(0.062,0.025,0.014),roughness:0.88 });
    s.camera = Camera { eye:v(0.96,1.27,5),aim:v(0,0.55,0),ortho_height:2.43 };
    s.environment = v(0.036,0.072,0.114);
    area_light(s,v(-2,3.8,2),float3_0,v(0,1,0),1.8,1.6,v(179,164,143));
    area_light(s,v(3,2,2),float3_0,v(0,1,0),2.1,2.4,v(107,128,168));
    wind
}

fn draw(s: Scene&, f: Frame) { build(s,f.time,f.param("strength"),false); }

fn main() {
    let a = args();
    if a.len == 3 && a[1] == "--bundle" {
        var s = Scene {};
        let wind = build(s,0,0.47,true);
        let err = godot::save(s,a[2],[godot::Vertex { 0,wind,0.95 }]);
        if err.len > 0 { fail(err); }
        return;
    }
    film(Film { title:"Breeze",frames:25,fps:24,render:Render { width:316,height:336,spp:8 },
                params:[Param { "strength",0.47,0,0.8 }] },draw);
}
