// Frame 0 contains both map tiles. Frames 1 and 2 isolate each tile
// without changing the lens, world origin, pixel scale or lighting.
import shot from "../../src";

fn paint(color: float3) -> Material {
    return Material { albedo: color, roughness: 0.8, emission: color*0.15 };
}

fn timber(s: Scene&, cube: i32, p: float3, size: float3, color: float3, roll: f32 = 0.0) {
    instance(s,cube,Transform { p,spin(v(0,0,1),roll),size },paint(color));
}

fn pine(s: Scene&, cube: i32, crown: i32, base: float3, scale: f32) {
    timber(s,cube,base+v(0,0.22,0)*scale,v(0.10,0.44,0.10)*scale,v(0.27,0.10,0.04));
    for shade,i in [v(0.012,0.17,0.15),v(0.03,0.32,0.23),v(0.13,0.48,0.26)] {
        let k = scale*(1.0-0.18*i);
        instance(s,crown,Transform { translation: base+v(0,0.21+0.25*i,0)*scale,scale: rgb(k) },paint(shade));
    }
}

fn lodge(s: Scene&, cube: i32, p: float3) {
    let oak = v(0.32,0.13,0.045);
    let cream = v(0.98,0.74,0.37);
    let slate = v(0.13,0.095,0.12);
    timber(s,cube,p+v(0,0.23,0),v(0.74,0.46,0.68),cream);
    timber(s,cube,p+v(0,0.45,0),v(0.84,0.06,0.78),oak);
    for side in [-1,1] {
        timber(s,cube,p+v(side*0.34,0.23,0.34),v(0.055,0.46,0.04),oak);
        for row in 5 {
            let d = 0.05+row*0.094;
            timber(s,cube,p+v(side*d,0.785-d*0.78,0),v(0.155,0.061,0.85),
                   v(0.83,0.12,0.045)*(1.0-0.048*row),-side*0.662);
        }
        timber(s,cube,p+v(0.38,0.25,side*0.17),v(0.035,0.22,0.17),oak);
        timber(s,cube,p+v(0.402,0.25,side*0.17),v(0.018,0.16,0.12),slate);
        timber(s,cube,p+v(0.414,0.25,side*0.17),v(0.01,0.16,0.02),cream);
    }
    for i in 8 {
        timber(s,cube,p+v(0,0.48+0.04*i,0),v(0.73-0.09*i,0.04,0.68),cream);
    }
    timber(s,cube,p+v(0,0.17,0.356),v(0.207,0.34,0.056),oak);
    timber(s,cube,p+v(0.06,0.17,0.395),v(0.03,0.035,0.025),cream);
    timber(s,cube,p+v(0,0.04,0.44),v(0.32,0.075,0.15),slate);
    timber(s,cube,p+v(0.2,0.71,-0.19),v(0.13,0.42,0.14),slate);
    timber(s,cube,p+v(0.2,0.92,-0.19),v(0.17,0.065,0.18),oak);
}

fn draw(s: Scene&, f: Frame) {
    let target = v(0,0.19,0);
    s.camera = Camera { eye: target+v(5,5,5),aim: target,ortho_height: 3.64 };
    directional(s,v(-0.4,-1,-0.18),0.7,v(3.8,3.55,3.12));
    directional(s,v(0.32,-0.5,-1),0,v(0.46,0.59,0.81));
    s.environment = v(0.026,0.052,0.092);
    var brick = Mesh {};
    box(brick,float3_1);
    let cube = add_mesh(s,brick);
    var foliage = Mesh {};
    lathe(foliage,[float2 { 0,0 },float2 { 0.36,0 },float2 { 0,0.68 }],8);
    let crown = add_mesh(s,foliage);
    var stone = Mesh {};
    sphere(stone,1,1);
    let pebble = add_mesh(s,stone);
    for side,i in [-1,1] {
        if f.number != 0 && f.number != i+1 { continue; }
        let base = v(side,0,0);
        timber(s,cube,base-v(0,0.179,0),v(2,0.182,2),v(0.38,0.20,0.115));
        timber(s,cube,base-v(0,0.044,0),v(2,0.088,2),v(0.39,0.60,0.165));
        timber(s,cube,base+v(0,0,0.31),v(2,0.009,0.31),v(0.91,0.64,0.29));
        for j in 8 {
            let q = base+v((j-3.5)*0.245,0.005,0.31+0.028*(trig::sin(j*3.0) as f32));
            timber(s,cube,q,v(0.222,0.016,0.18+0.035*(trig::cos(j*1.6) as f32)),v(0.93,0.80,0.55));
        }
        for j in 7 {
            let q = base+v((j-3)*0.25,0,0.74+0.13*(trig::sin(j*1.8) as f32));
            let size: f32 = 0.045+0.024*(j%3);
            instance(s,pebble,Transform { translation: q,scale: v(1.34,1,1)*size },paint(v(0.32,0.40,0.45)));
            timber(s,cube,q+v(0.1,0.045,0),v(0.022,0.09,0.022),v(0.05,0.32,0.065));
            timber(s,cube,q+v(0.1,0.1,0),rgb(0.058),v(1,0.58,0.02));
        }
        if side < 0 {
            pine(s,cube,crown,v(-1.57,0,-0.38),0.96);
            pine(s,cube,crown,v(-0.98,0,-0.63),1.19);
            pine(s,cube,crown,v(-0.46,0,-0.22),0.72);
        } else {
            lodge(s,cube,v(1.23,0,-0.36));
            pine(s,cube,crown,v(0.42,0,-0.58),0.74);
        }
    }
}

fn main() {
    film(Film { title: "Pine crossing",frames: 3,fps: 1,
                render: Render { width: 640,height: 400,spp: 8,jobs: 4 } },draw);
}
