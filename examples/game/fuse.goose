// A repair drone with a contact outline and a timed damage flash.
// Reverse the two stages with --set reverse=1 to keep the ink dark.
import shot from "../../src";

fn stylize(p: const screen::Pixel&, effect: const screen::Effect&) -> float3,bool {
    let source = screen::color(p);
    if effect.name == "outline" {
        let n = screen::normal(p);
        let z = screen::depth(p);
        let limit: f32 = max(effect.inputs[0].value.x,12.5/p.height);
        let ink = effect.inputs[1].value;
        for offset in [-1,1] {
            for axis in 2 {
                let x = if axis == 0 { offset } else { 0 };
                let y = if axis == 0 { 0 } else { offset };
                let d = screen::depth(p,x,y);
                let angle = dot(n,screen::normal(p,x,y));
                if (d > z+limit && z > 0) || (d == 0 && z > 0) || (angle < 0.43 && d*z > 0) {
                    return ink,true;
                }
            }
        }
        return source,true;
    }
    if effect.name == "flash" {
        let z = screen::depth(p);
        if z <= 0 { return source,true; }
        let x: f32 = (p.x+0.5-p.width*0.5)/p.height;
        let y: f32 = (p.y+0.5-p.height*0.5)/p.height;
        let falloff = max(0.0,1.0-3.1*(x*x+y*y));
        let seconds = p.seconds-0.5;
        let gain = max(0.0,1.0-abs(seconds)*4.0)*effect.inputs[0].value.x;
        let level = 0.14+0.6*max(0.0,dot(screen::normal(p),v(0,0,1)));
        return source+v(1.0,0.12,0.026)*(gain*level*falloff),true;
    }
    return float3_0,false;
}

fn shell(s: Scene&, center: float3, size: float3, bevel: f32, paint: i32) {
    var m = Mesh {};
    rounded_box(m,size,bevel,4);
    instance(s,add_mesh(s,m),at(center),paint);
}

fn draw(s: Scene&, f: Frame) {
    let blue = add_material(s,Material { albedo:v(0.019,0.29,0.519),roughness:0.33,clearcoat:0.23 });
    let mint = add_material(s,Material { albedo:v(0.44,0.85,0.74),roughness:0.48 });
    let ink = add_material(s,Material { albedo:v(0.006,0.017,0.049),roughness:0.3 });
    let steel = add_material(s,Material { albedo:v(0.17,0.23,0.32),roughness:0.44,metallic:0.72 });
    let yellow = add_material(s,Material { albedo:v(1,0.46,0.018),roughness:0.45,metallic:0.25 });
    let glow = add_material(s,Material { albedo:v(0.047,0.97,0.83),emission:v(0.045,2.1,1.45) });
    let height = 0.058*trig::cos(TAU*f.time);
    let offset = v(0,height,0);
    shell(s,v(0,0.36,0)+offset,v(1.45,0.89,0.89),0.212,blue);
    shell(s,v(0,0.34,0.352)+offset,v(1.28,0.71,0.274),0.132,mint);
    shell(s,v(0,0.34,0.449)+offset,v(1.162,0.593,0.186),0.091,ink);
    shell(s,v(0,-0.36,0)+offset,v(0.942,0.648,0.704),0.158,mint);
    shell(s,v(0,-0.328,0.33)+offset,v(0.447,0.25,0.144),0.063,blue);
    for j in 3 {
        shell(s,v((j-1)*0.103,-0.328,0.4)+offset,v(0.062,0.125,0.04),0.017,if j == 2 { ink } else { yellow });
    }
    var speaker = Mesh {};
    cylinder(speaker,0.218,0.19,32,true);
    let ear = add_mesh(s,speaker);
    var bead = Mesh {};
    sphere(bead,0.1,2);
    let lens = add_mesh(s,bead);
    let turn = spin(v(0,0,1),PI*0.5);
    for side in [-1,1] {
        let x: f32 = side;
        shell(s,v(x*0.22,0.37,0.55)+offset,v(0.096,0.232,0.044),0.021,glow);
        let center = v(x*0.723,0.361,0)+offset;
        instance(s,ear,Transform { translation:center,rotation:turn },steel);
        instance(s,lens,at(center+v(x*0.074,0,0)),yellow);
        shell(s,v(x*0.593,-0.37,0)+offset,v(0.244,0.294,0.378),0.098,steel);
        shell(s,v(x*0.663,-0.538,0.073)+offset,v(0.32,0.352,0.46),0.103,yellow);
        shell(s,v(x*0.287,-0.818,0)+offset,v(0.225,0.417,0.231),0.049,steel);
        shell(s,v(x*0.287,-0.978,0.055),v(0.465,0.249,0.62),0.084,blue);
    }
    var antenna = Mesh {};
    sweep(antenna,[v(-0.385,0.704,-0.07),v(-0.486,1.064,-0.064)],0.032,12,true);
    instance(s,add_mesh(s,antenna),at(offset),steel);
    instance(s,lens,at(offset+v(-0.486,1.064,-0.064)),yellow);
    var floor = Mesh {};
    plane(floor,36,36);
    instance(s,add_mesh(s,floor),at(v(0,-1.102,0)),Material { albedo:v(0.132,0.163,0.27) });
    s.camera = Camera { eye:v(2.24,1.32,4.14),aim:float3_0,ortho_height:2.86 };
    s.environment = v(0.112,0.167,0.31);
    point_light(s,v(-2,3.8,4),v(116,109,91));
    directional(s,v(-0.76,-0.42,0.48),2,v(1.7,2.2,3.7));
    let outline = screen::Stage { name:"outline",enabled:f.param("outline") > 0 };
    let pulse = screen::Stage { name:"flash",inputs:[screen::scalar("gain",f.param("gain"))],
                                enabled:f.param("flash") > 0 };
    if f.param("reverse") > 0 { s.screen_passes.append([pulse,outline]); }
    else { s.screen_passes.append([outline,pulse]); }
}

fn main() {
    let chain = [
        screen::Effect { name:"outline",radius:1,depth:true,normals:true,
                         inputs:[screen::scalar("depth",0.086),screen::tint("ink",v(0.006,0.009,0.035))] },
        screen::Effect { name:"flash",depth:true,normals:true,inputs:[screen::scalar("gain",1.15)] },
    ];
    film_with_passes(Film { title:"Fuse",frames:25,fps:24,render:Render { width:352,height:288,spp:8 },
        params:[Param { "gain",1.15,0,4 },Param { "outline",1,0,1 },Param { "flash",1,0,1 },Param { "reverse",0,0,1 }] },
        chain,draw,stylize);
}
