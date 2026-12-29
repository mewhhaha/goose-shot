// Bake an architectural district into the same flat, indexed input as
// the pottery study. Neither renderer times geometry generation. This
// layout yields 46,577 vertices and 59,774 triangles. Omit the second
// output path to skip the 640x360 Goose Shot preview.
//   ./scripts/build bench/scenes/skyline.goose
//   build/skyline --allow-files . -- build/skyline.mesh build/skyline.png
//   python3 bench/compare.py --mesh build/skyline.mesh --size 1920x1080 --trials 7
import fixture from "..";
import shot from "../../src";
import binary;
import os;

struct Kit { cube: i32, soft: i32, column: i32, globe: i32, dome: i32, arch: i32 }

fn shapes(s: Scene&) -> Kit {
    var cube = Mesh {};
    box(cube,float3_1);
    var soft = Mesh {};
    rounded_box(soft,float3_1,0.055,2);
    var column = Mesh {};
    cylinder(column,0.5,1.0,24,true);
    var globe = Mesh {};
    uv_sphere(globe,0.5,24,12);

    // The drum and dome share one silhouette. Split the cornice normals.
    var dome = Mesh {};
    var profile: float2[>..] = [];
    profile.append([float2 { 0,0 }, float2 { 0.5,0 }, float2 { 0.5,0.065 },
                    float2 { 0.465,0.065 }, float2 { 0.465,0.19 }, float2 { 0.488,0.19 },
                    float2 { 0.488,0.24 }]);
    for i in 12 {
        let angle: f32 = 1.570796327*i/12;
        profile.push(float2 { 0.45*trig::cos(angle),0.24+0.76*trig::sin(angle) });
    }
    profile.push(float2 { 0,1.0 });
    lathe_profile(dome,profile,36,32,true);
    var arch = Mesh {};
    var arc: float3[>..] = [];
    for i in 21 {
        let a: f32 = 3.141592654*i/20;
        arc.push(v(0.5*trig::cos(a),0.5*trig::sin(a),0));
    }
    sweep(arch,arc,0.076,10,false);
    return Kit { add_mesh(s,cube), add_mesh(s,soft), add_mesh(s,column),
                 add_mesh(s,globe), add_mesh(s,dome), add_mesh(s,arch) };
}

fn part(s: Scene&, mesh: i32, center: float3, scale: float3) {
    instance(s,mesh,Transform { translation: center, scale: scale },Material {});
}

let plaza: f32 = 0.72;

fn arcade(s: Scene&, k: Kit) {
    var floor = Mesh {};
    plane(floor,12,13);
    instance(s,add_mesh(s,floor),at(v(0,0,-1.5)),Material {});
    part(s,k.cube,v(0,0.35,-1.55),v(5.55,0.70,4.0));
    var deck = Mesh {};
    rounded_box(deck,v(5.67,0.094,4.77),0.016,2);
    instance(s,add_mesh(s,deck),at(v(0,0.673,-1.185)),Material {});
    part(s,k.cube,v(0,0.618,1.05),v(5.585,0.035,0.245));
    for i in 10 {
        let x: f32 = (i-4.5)*0.60;
        part(s,k.column,v(x,0.185,1.115),v(0.112,0.37,0.112));
        part(s,k.cube,v(x,0.039,1.115),v(0.184,0.078,0.186));
        part(s,k.cube,v(x,0.331,1.115),v(0.165,0.058,0.177));
        if i < 9 {
            part(s,k.arch,v(x+0.3,0.35,1.115),v(0.60,0.58,1.47));
        }
    }
    // A broad stair connects the elevated street to the lower garden.
    for i in 9 {
        let h: f32 = 0.08*(9-i);
        part(s,k.cube,v(0,h*0.5,1.246+0.092*i),v(0.96,h,0.092));
    }
}

fn tree(s: Scene&, k: Kit, p: float3, size: f32) {
    part(s,k.column,p+v(0,0.35*size,0),v(0.12,0.7,0.12)*size);
    part(s,k.globe,p+v(0,0.72*size,0),v(0.62,0.76,0.62)*size);
}

fn rotunda(s: Scene&, k: Kit, p: float3, span: f32, h: f32) {
    let drum = h-0.56*span;
    part(s,k.column,p+v(0,drum*0.5,0),v(span*0.72,drum,span*0.72));
    for i in 12 {
        let angle: f32 = 6.283185307*i/12;
        let offset = v(trig::cos(angle),0,trig::sin(angle))*(0.422*span);
        part(s,k.column,p+offset+v(0,0.5*drum,0),v(0.093*span,drum,0.093*span));
    }
    part(s,k.dome,p+v(0,drum,0),v(span,0.56*span,span));
    part(s,k.globe,p+v(0,h+0.018,0),v(0.068,0.095,0.068));
}

fn tower(s: Scene&, k: Kit, p: float3, span: f32, h: f32, tiers: i64) {
    // Setbacks and projecting ledges create many short receiver spans.
    let rise = 0.51*h/tiers;
    let base_height = h-0.51*h;
    part(s,k.soft,p+v(0,base_height*0.5,0),v(span,base_height,span));
    for i in tiers {
        let w = span*(0.9-0.42*i/tiers);
        let y = base_height+rise*i;
        part(s,k.cube,p+v(0,y+0.014,0),v(w+0.07,0.036,w+0.07));
        part(s,k.soft,p+v(0,y+rise*0.5,0),v(w,rise,w));
    }
    for i in 4 {
        let x: f32 = (i-1.5)*0.212*span;
        part(s,k.cube,p+v(x,base_height*0.49,0.5*span),v(0.052*span,0.95*base_height,0.044));
    }
}

fn district(s: Scene&) {
    let k = shapes(s);
    arcade(s,k);
    // Each number is the full height above the promenade. A zero leaves
    // an open garden, preserving sight lines through to the next street.
    let heights = [
        [1.01 as f32,1.44,1.21,1.63,1.48,1.13],
        [1.31 as f32,0.91,1.79,1.06,1.53,0.79],
        [0.83 as f32,1.10,0.60,0.0,0.87,1.17],
        [0.59 as f32,0.0,0.55,0.0,0.65,0.48]
    ];
    for row,j in heights {
        for h,i in row {
            let p = v((i-2.5)*0.917,plaza,-3.02+0.972*j);
            if h == 0.0 {
                tree(s,k,p+v(-0.177,0,0.093),0.433);
                tree(s,k,p+v(0.118,0,-0.067),0.326);
            } else if (i+j*2)%4 == 0 || (j == 1 && i == 2) {
                rotunda(s,k,p,0.765,h);
            } else {
                tower(s,k,p,if j == 3 { 0.692 } else { 0.739 },h,if h > 1 { 3 } else { 2 });
            }
        }
    }
    for side in [-1.0 as f32,1.0] {
        for i in 6 {
            let x = side*(0.764+0.355*i);
            tree(s,k,v(x,0,1.344),if i%2 == 0 { 0.398 } else { 0.333 });
            tree(s,k,v(side*(0.667+0.392*i),plaza,0.813),0.307);
        }
    }
}

fn write_mesh(w: const World&, path: const u8[:]) {
    var data: u8[>..] = [];
    binary::write_u32le(data,w.vertices.len as u32);
    binary::write_u32le(data,(w.facets.len*3) as u32);
    for &vert in w.vertices {
        for x in [vert.p.x,vert.p.y,vert.p.z,vert.n.x,vert.n.y,vert.n.z,vert.uv.x,vert.uv.y] {
            binary::write_f32le(data,x);
        }
    }
    for &face in w.facets {
        binary::write_i32le(data,face.idx.x);
        binary::write_i32le(data,face.idx.y);
        binary::write_i32le(data,face.idx.z);
    }
    if !write_file(path,data) { fail("unable to write mesh"); }
}

fn main() {
    let a = args();
    if a.len < 2 || a.len > 3 { fail("usage: skyline OUTPUT.mesh [PREVIEW.png]"); }
    if a.len == 3 && a[1] == a[2] { fail("the preview needs a separate path"); }
    var scene = Scene {};
    district(scene);
    let error = validate(scene);
    if error.len != 0 { fail(error); }
    var world = World {};
    bake(world,scene);
    write_mesh(world,a[1]);
    print(world.vertices.len," vertices, ",world.facets.len," triangles");
    if a.len == 3 {
        // Read back the serialized vertices via the benchmark's own loader.
        var shot = Scene {};
        fixture(shot,a[1],false);
        let cfg = Render {};
        var pixels: float3[>..] = [];
        render(shot,cfg,pixels);
        let err = save_frame(a[2],cfg,Grade {},pixels);
        if err.len > 0 { fail(err); }
    }
}
