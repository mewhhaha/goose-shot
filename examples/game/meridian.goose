// Two dials on velvet. Turn the grain on the right without rotating the hands.
import shot from "../../src";

fn down(t: f32) -> float3 { v(-trig::sin(t),0,-trig::cos(t)) }

fn draw(s: Scene&, f: Frame) {
    var roll = Mesh {};
    rounded_box(roll,v(12,0.46,0.97),0.21,12);
    let bed = add_mesh(s,roll);
    let cloth = add_material(s,Material { albedo:v(0.06,0.005,0.029),roughness:0.91,
        sheen_color:v(0.66,0.11,0.29)*f.param("fuzz"),sheen_roughness:0.62 });
    let up = v(0,1,0);
    for j in -5..6 {
        let d = down(0.26)*j;
        instance(s,bed,Transform { translation:d-up*0.23,rotation:spin(up,0.26) },cloth);
    }
    var dial = Mesh {};
    cylinder(dial,0.51,0.12,112,true);
    var rim = Mesh {};
    ring(rim,0.505,0.579,0.166,0.017,96);
    var lip = Mesh {};
    torus(lip,0.489,0.007,96,10);
    var index = Mesh {};
    box(index,v(0.024,0.009,0.066));
    var hand = Mesh {};
    rounded_box(hand,v(0.032,0.014,0.38),0.006,2);
    var pivot = Mesh {};
    cylinder(pivot,0.038,0.042,32,true);
    var tab = Mesh {};
    torus(tab,0.101,0.017,40,8);
    let disk = add_mesh(s,dial);
    let bezel = add_mesh(s,rim);
    let line = add_mesh(s,lip);
    let tick = add_mesh(s,index);
    let pointer = add_mesh(s,hand);
    let pin = add_mesh(s,pivot);
    let hold = add_mesh(s,tab);
    let gold = add_material(s,Material { albedo:v(0.97,0.53,0.19),roughness:0.26,metallic:0.91 });
    let ink = add_material(s,Material { albedo:v(0.014,0.018,0.032),roughness:0.34,metallic:0.6 });
    let coral = add_material(s,Material { albedo:v(0.92,0.045,0.01),roughness:0.3 });
    for side,i in [-1,1] {
        let center = v(0.626*side,0,-0.109*side);
        let turn: f32 = if i == 0 { 0.41 } else { -0.32 };
        let face = Material { albedo:v(0.09,0.41,0.53),roughness:0.24,metallic:0.94,
            anisotropy:f.param("grain"),anisotropy_rotation:i*f.param("angle") };
        instance(s,disk,at(center+up*0.065),face);
        instance(s,bezel,at(center+up*0.083),gold);
        instance(s,line,at(center+up*0.126),ink);
        instance(s,hold,at(center+up*0.084+down(turn)*0.661),gold);
        for j in 60 {
            let a: f32 = turn+j*TAU/60;
            let large = j%5 == 0;
            let scale = if large { float3_1 } else { v(0.33,1,0.36) };
            let pos = center+up*0.13+down(a)*(if large { 0.433 } else { 0.456 });
            instance(s,tick,Transform { pos,spin(up,a),scale },if j == 0 { coral } else { gold });
        }
        for j in 3 {
            let a = turn+[-1.09 as f32,0.98,3.4][j];
            let h = [0.131 as f32,0.17,0.145][j];
            let size = [v(1.33,1,0.82),float3_1,v(0.35,0.7,1.29)][j];
            let pos = center+up*(0.14+0.016*j)+down(a)*h;
            instance(s,pointer,Transform { pos,spin(up,a),size },if j == 2 { coral } else { gold });
        }
        instance(s,pin,at(center+up*0.169),ink);
        instance(s,pin,Transform { translation:center+up*0.19,scale:rgb(0.45) },gold);
    }
    s.camera = Camera { eye:v(0,3.6,2.37),aim:v(0,0.05,0),fov:21 };
    s.environment = v(0.19,0.247,0.39);
    area_light(s,v(-2,3.2,1.4),float3_0,up,1.7,2.5,v(107,89,80));
    area_light(s,v(2.5,1.3,1),float3_0,up,1.8,2.4,v(42,57,79));
    area_light(s,v(0,2.1,-1.34),float3_0,up,1.8,0.22,v(19,22,27));
    point_light(s,v(0.96,2,-1.37),rgb(2.7));
}

fn main() {
    film(Film { title:"Meridian",frames:1,fps:24,render:Render { width:640,height:360,spp:8 },
        params:[Param { "grain",0.86,0,1 },Param { "angle",PI/2,-PI,PI },Param { "fuzz",1,0,1 }] },draw);
}
