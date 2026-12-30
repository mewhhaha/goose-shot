// Tread. Same sole, depth and motion above two closed trays.
import shot from "../../src";
import tread from "../../studies";

var left = granular::State {};
var right = granular::State {};

fn board(s: Scene&, center: float3, size: float3, r: f32, finish: i32) {
    var m = Mesh {};
    rounded_box(m,size,r,3);
    instance(s,add_mesh(s,m),at(center),finish);
}

fn tray(s: Scene&, offset: float3, cold: bool) {
    let edge = add_material(s,Material { albedo:v(0.014,0.049,0.076),roughness:0.31,clearcoat:0.3 });
    let label = add_material(s,Material { albedo:if cold { v(0.12,0.56,0.71) } else { v(0.84,0.39,0.066) },
                                       roughness:0.3,metallic:0.3 });
    board(s,offset+v(0,0.004,0),v(0.412,0.016,0.412),0.004,edge);
    for side in [-1,1] {
        board(s,offset+v(0.202*side,0.037,0),v(0.012,0.074,0.416),0.003,edge);
        board(s,offset+v(0,0.037,0.202*side),v(0.398,0.074,0.012),0.003,edge);
        board(s,offset+v(0.201*side,0.074,0),v(0.004,0.001,0.396),0.0004,label);
        board(s,offset+v(0,0.074,0.201*side),v(0.402,0.001,0.004),0.0004,label);
    }
    board(s,offset+v(0,0.046,0.208),v(0.084,0.023,0.002),0.001,label);
    for i in -3..4 {
        let h: f32 = if i == 0 { 0.015 } else { 0.009 };
        board(s,offset+v(i*0.01,0.057-h*0.5,0.209),v(0.002,h,0.001),0.0003,edge);
    }
}

fn base(m: Mesh&, foot: granular::Pad, top: f32) {
    var points: float3[>..] = [];
    let r = foot.radius;
    for y in [foot.lift,top] {
        for corner in 4 {
            let sx = if corner == 0 || corner == 3 { 1 } else { -1 };
            let sz = if corner < 2 { -1 } else { 1 };
            for i in 6 {
                let t: f32 = (corner+0.2*i)*1.57079633;
                let x = sx*(foot.half.x-r)+r*trig::cos(t);
                let z = sz*(foot.half.y-r)-r*trig::sin(t);
                points.push(v(foot.center.x+x,y,foot.center.y+z));
            }
        }
    }
    loft(m,points[..],24,LoftOptions { cap:true });
}

struct Section { y: f32, width: f32, toe: f32, back: f32, taper: f32 = 0 }

fn shell(m: Mesh&, sections: const Section[:], closed: bool = true) {
    var points: float3[>..] = [];
    for section in sections {
        for i in 48 {
            let t: f32 = i*(6.28318530718/48.0);
            let u = 0.5-0.5*trig::sin(t);
            let x = section.width*trig::cos(t)*(1-section.taper*u);
            points.push(v(x,section.y,lerp(section.toe,section.back,u)));
        }
    }
    loft(m,points[..],48,LoftOptions { cap:closed });
}

fn shoe(s: Scene&, state: const granular::State&, offset: float3) {
    let k = state.pose;
    let rotation = spin(v(0,1,0),3.14159265+k.yaw);
    let at0 = offset+v(-k.origin.x,k.origin.y,-k.origin.z);
    let transform = Transform { at0,rotation };
    let rubber = add_material(s,Material { albedo:v(0.016,0.024,0.034),roughness:0.67 });
    let brass = add_material(s,Material { albedo:v(0.89,0.55,0.17),roughness:0.3,metallic:0.8 });
    let amber = add_material(s,Material { albedo:v(0.65,0.135,0.022),roughness:0.52,clearcoat:0.13 });
    let cord = add_material(s,Material { albedo:v(0.99,0.73,0.26),roughness:0.72 });
    var outsole = Mesh {};
    for piece,i in state.pads {
        base(outsole,piece,if i < 3 { 0.03+0.0001*i } else { 0.011 });
    }
    instance(s,add_mesh(s,outsole),transform,rubber);
    var leather = Mesh {};
    shell(leather,[Section { 0.028,0.056,-0.139,0.135,0.2 },
                   Section { 0.036,0.061,-0.141,0.136,0.2 },
                   Section { 0.058,0.06,-0.137,0.135,0.23 },
                   Section { 0.072,0.055,-0.118,0.135,0.18 },
                   Section { 0.084,0.049,-0.065,0.134,0.12 },
                   Section { 0.097,0.047,-0.024,0.132,0.08 },
                   Section { 0.117,0.046,-0.001,0.131 },
                   Section { 0.154,0.05,0.005,0.135 }]);
    instance(s,add_mesh(s,leather),transform,amber);
    var cuff = Mesh {};
    shell(cuff,[Section { 0.143,0.049,0.002,0.135 },
                Section { 0.146,0.054,-0.001,0.14 },
                Section { 0.171,0.054,0.003,0.14 },
                Section { 0.175,0.049,0.008,0.135 },
                Section { 0.172,0.042,0.015,0.128 },
                Section { 0.161,0.039,0.018,0.125 },
                Section { 0.159,0.038,0.02,0.123 }]);
    instance(s,add_mesh(s,cuff),transform,rubber);
    var welt = Mesh {};
    shell(welt,[Section { 0.03,0.062,-0.142,0.138,0.2 },
                Section { 0.034,0.063,-0.143,0.139,0.2 },
                Section { 0.037,0.062,-0.142,0.138,0.2 }],false);
    instance(s,add_mesh(s,welt),transform,cord);
    var laces = Mesh {};
    var stud = Mesh {};
    sphere(stud,0.005,1);
    let eyelet = add_mesh(s,stud);
    let anchors = [v(0.027,0.080,-0.065),v(0.027,0.086,-0.044),v(0.026,0.096,-0.022),
                   v(0.025,0.109,-0.001),v(0.024,0.129,0.009),v(0.024,0.145,0.014)];
    for side in [-1,1] {
        for point,i in anchors {
            let x = point*v(side,1,1);
            instance(s,eyelet,at(at0+rotate(rotation,x)),brass);
            if i+1 == anchors.len { continue; }
            let y = anchors[i+1]*v(-side,1,1);
            let bow = if i < 2 { v(0,0.010,-0.004) } else { v(0,0.005,-0.012) };
            let path = spline([x,(x+y)*0.5+bow*(1+0.12*side),y],4,false);
            sweep(laces,path[..],0.0026,8,false);
        }
    }
    instance(s,add_mesh(s,laces),transform,cord);
}

fn bed(s: Scene&, f: Frame, state: granular::State&, cold: bool) {
    let heap = f.param("heap") >= 0.5;
    let fine = f.param("fine") >= 0.5;
    var plan = granular::Plan {};
    let c = tread::build(plan,cold,heap,fine);
    let report = granular::solve(state,plan,c,f.time);
    assert(report.status == granular::Status.Ok);
    let offset = v(if cold { 0.222 } else { -0.222 },0,0);
    tray(s,offset,cold);
    var m = Mesh {};
    assert(granular::surface(m,state) == granular::Status.Ok);
    for &cell,i in state.cells {
        let packed = (granular::packing(cell)/c.material.compaction) as f32;
        let tint = if cold { v(0.44,0.68,0.82) } else { v(0.80,0.73,0.68) };
        let color = lerp(float3_1,tint,packed);
        assert(paint_vertex(m,i,float4 { color.x,color.y,color.z,1 }));
    }
    let pigment = if cold { v(0.78,0.88,0.96) } else { v(0.85,0.49,0.18) };
    let grain = pattern_texture(s,Pattern { PatternKind.Noise,rgb(0.63),float3_1,rgb(470),float3_0,25 });
    let finish = Material { albedo:pigment,roughness:0.86,texture:grain };
    instance(s,add_mesh(s,m),Transform { offset,spin(v(0,1,0),3.14159265) },finish);
    if !heap { shoe(s,state,offset); }
}

fn draw(s: Scene&, f: Frame) {
    bed(s,f,left,false);
    bed(s,f,right,true);
    var floor0 = Mesh {};
    plane(floor0,6,6);
    instance(s,add_mesh(s,floor0),at(v(0,-0.004,0)),Material { albedo:v(0.032,0.069,0.10),roughness:0.5 });
    let aim = v(0,0.061,0);
    s.camera = Camera { eye:v(0,0.96,0.55),aim:aim,ortho_height:0.535,aspect:1.9 };
    directional(s,v(0.78,-0.60,-0.33),5.4,v(4.30,3.80,3.35));
    directional(s,v(-0.62,-0.58,0.38),10,v(0.59,0.78,1.05));
    area_light(s,v(0.14,0.64,0.38),aim,v(0,1,0),0.63,0.21,v(0.73,0.92,1.37));
    s.environment = v(0.15,0.193,0.217);
}

fn main() {
    film(Film { title:"Tread",frames:73,fps:24,render:Render { width:608,height:320,spp:8,jobs:2 },
          params:[Param { "heap",0,0,1 },Param { "fine",0,0,1 }],grade:Grade { denoise:0.72 } },draw);
}
