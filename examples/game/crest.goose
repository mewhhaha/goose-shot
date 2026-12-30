// A painted crest crosses the split down the middle of the shield.
// Use --set print=0 to lift the polished fingertip from its rim.
import shot from "../../src";
import crest from "../../studies";

fn draw(s: Scene&, f: Frame) {
    let a: f32 = f.number*TAU/48;
    let t = Transform { translation:v(0.12*trig::sin(a),0,0),rotation:spin(v(0,1,0),a) };
    crest::shield(s,t);
    if f.param("print") == 0 { decal::remove(s,0,23); }
    if f.param("paint") == 0 { decal::remove(s,0,11); }
    if (f.param("baked") >= 2 && s.decals.len > 0) || (f.param("baked") >= 1 && f.param("paint") > 0) {
        let issue = if f.param("baked") < 2 { decal::bake(s,0,[11],2048,1024) }
                    else { decal::bake(s,0,[],2048,1024) };
        if issue != "" { fail(issue); }
    }
    crest::trim(s,t);
    var wall = Mesh {};
    rectangle(wall,v(0,0,-1.7),v(8,0,0),v(0,8,0));
    var paper: float3[>..] = [];
    for j in 128 {
        for i in 128 {
            let x: f32 = (i-63.5)/16;
            let y: f32 = (j-63.5)/16;
            let light = max(0.0,1.0-0.18*(sq(x+0.44)+sq(y-0.57)));
            let shadow = clamp(4.0*(sqrt(sq(x-0.06)+sq(y+0.09))-0.88),0.0,1.0);
            paper.push(v(0.006,0.008,0.019)+v(0.046,0.065,0.082)*(light*light*shadow));
        }
    }
    let surface,e = texture_linear(s,128,128,paper);
    assert(e == "");
    instance(s,add_mesh(s,wall),Transform {},Material { albedo:float3_0,ior:1,emission:float3_1,emission_texture:surface });
    s.camera = Camera { eye:v(0,0,4.2),aim:float3_0,ortho_height:2.44 };
    point_light(s,v(-1.65,2.4,2.3),v(50,45,36));
    point_light(s,v(2.42,-1.6,2.36),v(6.7,9.3,12.6));
    point_light(s,v(2.2,2.1,0.43),v(6.9,14,24));
    s.environment = v(0.061,0.101,0.195);
}

fn main() {
    film(Film { title:"Northbound",frames:48,fps:24,render:Render { width:512,height:512,spp:4 },
        params:[Param { "print",1,0,1 },Param { "paint",1,0,1 },Param { "baked",0,0,2 }] },draw);
}
