import shot from "../src";
import .elbow_form;

fn center(m: const cage::Model&, row: i64) -> float3 {
    var p = float3_0;
    for i in elbow::sides { p += m.points[row*elbow::sides+i]; }
    return p/elbow::sides;
}

fn cuffs(s: Scene&, m: const cage::Model&, xf: Transform) {
    var dark = Mesh {};
    var trim = Mesh {};
    for index in 2 {
        let row: i64 = if index == 0 { 0 } else { m.points.len/elbow::sides-1 };
        let p = center(m,row);
        let q = center(m,if index == 0 { row+1 } else { row-1 });
        let n = normalize(q-p);
        let r = length(m.points[row*elbow::sides]-p);
        sweep(dark,[p-n*0.04,p+n*0.115],r+0.024,36,true);
        sweep(trim,[p+n*0.044,p+n*0.075],r+0.028,36,false);
    }
    instance(s,add_mesh(s,dark),xf,Material { albedo: v(0.031,0.043,0.072),roughness: 0.39,metallic: 0.6 });
    instance(s,add_mesh(s,trim),xf,Material { albedo: v(0.95,0.55,0.137),roughness: 0.3,metallic: 0.62 });
}

fn show(s: Scene&, base: const cage::Model&, stack: const multires::Stack&, x: f32, baked: bool) {
    var sleeve = Mesh {};
    let xf = at(v(x,0,0));
    var finish = Material { albedo: v(0.59,0.344,0.185),roughness: 0.53 };
    if baked {
        var result = normal_bake::Result {};
        elbow::game(sleeve,result,base,stack);
        let id,err = texture_linear(s,256,512,result.pixels);
        assert(err == "");
        finish.normal_texture = id;
        finish.uv_sets.normal = 1;
        var game = Scene {};
        let map,issue = texture_linear(game,256,512,result.pixels);
        assert(issue == "");
        var mat = finish;
        mat.normal_texture = map;
        instance(game,add_mesh(game,sleeve),Transform {},mat);
        assert(save_scene(game,"build/elbow-game.glb") == "");
    } else {
        var fine = cage::Model {};
        var map = cage::RenderMap {};
        assert(multires::evaluate(fine,base,stack,3) == "");
        assert(cage::triangulate(sleeve,map,fine) == "");
    }
    instance(s,add_mesh(s,sleeve),xf,finish);
    cuffs(s,base,xf);
}

fn main() {
    var base = cage::Model {};
    var stack = multires::Stack {};
    elbow::build(base,stack);
    elbow::ridge(stack,base);
    elbow::support(stack,base);
    var s = Scene {};
    show(s,base,stack,-2.36,false);
    elbow::reshape(base);
    elbow::bend(base);
    let path = "build/elbow.mres";
    assert(multires::save(stack,base,path) == "");
    var reload = cage::Model {};
    var data = multires::Stack {};
    assert(multires::load(data,reload,path) == "");
    show(s,reload,data,-0.98,false);
    show(s,reload,data,1.32,true);
    var floor = Mesh {};
    plane(floor,160,160);
    instance(s,add_mesh(s,floor),at(v(0,-1.66,0)),Material { albedo: v(0.117,0.159,0.18),roughness: 0.83 });
    let target = v(0,0,0);
    s.camera = Camera { eye: v(-0.2,1.3,10),aim: target,ortho_height: 3.95 };
    s.environment = v(0.18,0.22,0.27);
    area_light(s,v(-3.7,4.2,2.4),target,v(0,1,0),1.6,2.7,v(117,106,91));
    area_light(s,v(3.2,4.9,-1.7),target,v(0,1,0),2.2,2.5,v(51,72,97));
    area_light(s,v(3.1,2.8,3),target,v(0,1,0),3,3,v(31,35,39));
    area_light(s,v(1.3,0.5,4.7),v(0,-0.2,0),v(0,1,0),4,2,v(44,49,61));
    area_light(s,v(5.2,1.3,0.6),target,v(0,1,0),1.4,2.4,v(28,38,53));
    let cfg = Render { width: 774,height: 470,spp: 32,bounces: 1,jobs: 2 };
    var color: float3[>..] = [];
    render(s,cfg,color);
    assert(save_frame("build/multires.png",cfg,Grade { denoise: 0.53 },color) == "");
}
