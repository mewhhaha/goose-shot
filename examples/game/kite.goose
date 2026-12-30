// One white material, split painted folds and an alpha bend mask.
// Run with --pass vertex-alpha to see the flexible edges and tail.
import shot from "../../src";

fn corner(m: Mesh&, p: float3, c: float3, mask: f32) {
    mesh_vertex(m,p,v(0,0,1),float2_0);
    assert(paint_vertex(m,m.positions.len-1,float4 { c.x,c.y,c.z,mask }));
}

fn paper(m: Mesh&, a: float3, b: float3, c: float3, ca: float3, cb: float3, cc: float3,
         low: f32 = 0, high: f32 = 1) {
    let n = m.positions.len;
    corner(m,a,ca,low);
    corner(m,b,cb,high);
    corner(m,c,cc,high);
    let g = unit(cross(b-a,c-a));
    let sign: f32 = if g.z < 0 { -1 } else { 1 };
    for k in 3 { m.normals[n+k] = g*sign; }
    if g.z < 0 { mesh_face(m,n,n+2,n+1); }
    else { mesh_face(m,n,n+1,n+2); }
}

fn kite(m: Mesh&, time: f32) {
    let cream = v(1,0.82,0.44);
    let gold = v(1,0.44,0.034);
    let flame = v(0.94,0.067,0.046);
    let wine = v(0.39,0.014,0.069);
    let mint = v(0.08,0.88,0.69);
    let sea = v(0.004,0.31,0.37);
    let ink = v(0.008,0.041,0.135);
    let p = [v(0,1.34,0),v(-0.9,0.52,0),v(0,-0.48,0),v(0.9,0.52,0)];
    let base = [flame,sea,gold,mint];
    let border = [wine,ink,flame,sea];
    let center = v(0,0.52,0.18);
    for i in 4 {
        let a = p[i];
        let b = p[(i+1)%4];
        let mid = (a+b)*0.5+v(0,0,-0.06);
        let x = lerp(center,a,0.83);
        let y = lerp(center,b,0.83);
        let h = lerp(center,mid,0.63);
        paper(m,center,x,h,cream,base[i],base[i]*0.55,0,0.72);
        paper(m,center,h,y,base[i],border[i],base[i],0,0.72);
        paper(m,x,mid,h,border[i],cream,base[i],0.72,1);
        paper(m,h,mid,y,gold,cream,border[i],0.72,1);
        paper(m,x,a,mid,ink,border[i],base[i],0.83,1);
        paper(m,y,mid,b,ink,base[i],border[i],0.83,1);
    }
    var a = p[2];
    let width = v(0.008,0,0);
    for i in 42 {
        let t: f32 = (i+1)/42.0;
        let b = p[2]+v(t*0.52*trig::sin(5.1*t-time),-0.91*t,0);
        paper(m,a-width,b-width,b+width,cream,gold,cream,0.7,1);
        paper(m,a-width,b+width,a+width,cream,gold,cream,0.7,1);
        if i%10 == 4 {
            let bow = base[i/10];
            let knot = b+v(0,0,0.024);
            for r in [-1,1] {
                let left = knot+v(0.13*r,0.048,0.01);
                let right = knot+v(0.145*r,-0.095,-0.015);
                paper(m,knot,left,right,cream,bow,bow*0.6,0.7,1);
            }
        }
        a = b;
    }
}

fn draw(s: Scene&, f: Frame) {
    var cloth = Mesh {};
    kite(cloth,f.time*TAU);
    let tilt = spin(v(0,0,1),-0.23+0.07*trig::sin(f.time*TAU));
    instance(s,add_mesh(s,cloth),Transform { rotation:tilt },Material { albedo:float3_1,roughness:0.87 });
    s.camera = Camera { eye:v(0,0,4),aim:float3_0,ortho_height:3.2 };
    s.environment = v(0.016,0.031,0.068);
    directional(s,v(-0.3,-0.4,-1),0,rgb(3.55));
}

fn main() {
    film(Film { title:"Painted paper",frames:24,fps:24,render:Render { width:384,height:384,spp:8 } },draw);
}
