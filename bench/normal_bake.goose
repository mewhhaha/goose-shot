// Compass relief, baked to the two triangles of a plain panel.
import shot from "../src";

fn raised(x: f32) -> f32 {
    let a = clamp(x,0.0,1.0);
    return a*a*(3-2*a);
}

fn rose(x: f32,y: f32) -> f32 {
    let r = sqrt(x*x+y*y);
    let rim = raised((0.022-abs(r-0.393))/0.015)*0.015+raised((0.009-abs(r-0.446))/0.007)*0.006;
    let cardinals = max(0.0,1-max(abs(x),abs(y))/0.362-min(abs(x),abs(y))/0.095);
    let a = abs(x+y)*0.707107;
    let b = abs(x-y)*0.707107;
    let diagonals = max(0.0,1-max(a,b)/0.28-min(a,b)/0.068);
    let angle = trig::atan2(y,x);
    let ticks = raised((0.016-abs(r-0.338))/0.012)*raised((trig::cos(24*angle)-0.58)/0.41);
    let center = 0.051+sqrt(max(0.0,0.055*0.055-r*r));
    let star = max(0.073*cardinals,0.055*diagonals);
    return rim+max(max(ticks*0.012,star),center*raised((0.064-r)/0.013));
}

fn relief(m: Mesh&, count: i64) {
    let stride = count+1;
    let d: f32 = 0.001;
    for j in stride {
        for i in stride {
            let u = (i as f32)/count;
            let v0 = (j as f32)/count;
            let x = u-0.5;
            let y = v0-0.5;
            let dx = rose(x-d,y)-rose(x+d,y);
            let dy = rose(x,y-d)-rose(x,y+d);
            let normal = normalize(v(dx,dy,2*d));
            mesh_vertex(m,v(x,y,rose(x,y)),normal,float2 { u,v0 });
        }
        if j > 0 { mesh_strip(m,(j-1)*stride,j*stride,count); }
    }
}

fn main() {
    var high = Mesh {};
    relief(high,192);
    var low = Mesh {};
    panel(low);
    var result = normal_bake::Result {};
    let cfg = normal_bake::Settings { width: 256,height: 256,outward: 0.14,inward: 0.03 };
    assert(normal_bake::project(result,high,low,cfg) == "");
    assert(result.stats.missed == 0);
    print("Baked ",high.faces.len," triangles to ",low.faces.len," with ",result.stats.hits," hits");
    var s = Scene {};
    let id,err = texture_linear(s,256,256,result.pixels);
    assert(err == "");
    let brass = Material { albedo: v(0.79,0.448,0.135),roughness: 0.37,metallic: 0.9 };
    var baked = brass;
    baked.normal_texture = id;
    instance(s,add_mesh(s,low),Transform {},baked);
    assert(save_scene(s,"build/compass.glb") == "");
    s.instances[0].transform = at(v(0.575,0,0));
    instance(s,add_mesh(s,high),at(v(-0.575,0,0)),brass);
    var back = Mesh {};
    rounded_box(back,v(1.07,1.07,0.082),0.032,4);
    let back_id = add_mesh(s,back);
    for x in [-0.575 as f32,0.575] {
        instance(s,back_id,at(v(x,0,-0.045)),Material { albedo: v(0.053,0.032,0.022),roughness: 0.42,metallic: 0.68 });
    }
    var floor = Mesh {};
    plane(floor,160,160);
    instance(s,add_mesh(s,floor),at(v(0,-0.535,0)),Material { albedo: v(0.07,0.105,0.128),roughness: 0.79 });
    let target = v(0,0,0);
    s.camera = Camera { eye: v(1.2,2.4,8),aim: target,ortho_height: 1.33 };
    s.environment = v(0.3,0.37,0.48);
    area_light(s,v(-2.2,2,2.1),target,v(0,1,0),2.2,2.8,v(23,21,19));
    area_light(s,v(2.2,2.3,0.7),target,v(0,1,0),2,2.5,v(17,21,29));
    area_light(s,v(2.3,0,2.8),target,v(0,1,0),0.4,3,v(28,32,39));
    area_light(s,v(0,0.7,4.7),v(0,-0.2,0),v(0,1,0),5,2,v(28,32,39));
    let spec = Render { width: 680,height: 344,spp: 32,bounces: 1,jobs: 2 };
    var color: float3[>..] = [];
    render(s,spec,color);
    assert(save_frame("build/normal_bake.png",spec,Grade { denoise: 0.65 },color) == "");
}
