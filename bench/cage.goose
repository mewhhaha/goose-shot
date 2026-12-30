import shot from "../src";

fn model(s: Scene&, mode: i64) {
    var m = cage::Model {};
    var selected = cage::Selection {};
    let start = cage::Section { v(0,0,0),0.45 };
    let end = cage::Section { v(0.19,2.4,0),0.54 };
    if mode < 2 {
        let middle = cage::Section { v(0,1.43,0),0.66 };
        assert(cage::tube(m,[start,middle,end]) == "");
        assert(cage::cut(m,selected,cage::Pair { 0,12 },0.24) == "");
        if mode == 1 { assert(cage::slide(m,selected,0.82) == ""); }
    } else {
        assert(cage::tube(m,[start,cage::Section { v(0,0.7,0),0.56 }]) == "");
        assert(cage::tube(m,[cage::Section { v(0.07,1.71,0),0.63 },end]) == "");
        var other = cage::Selection {};
        assert(cage::select_loop(selected,m,cage::Pair { 12,13 }) == "");
        assert(cage::select_loop(other,m,cage::Pair { 24,25 }) == "");
        var faces: i64[>..] = [];
        assert(cage::bridge(m,faces,selected,other,2) == "");
        for i in 12 { selected.edges.push(cage::Pair { 12+i,24+(i+2)%12 }); }
        selected.edges.append(other.edges);
    }
    var surface = Mesh {};
    var map = cage::RenderMap {};
    assert(cage::triangulate(surface,map,m) == "");
    var wires = Mesh {};
    var selection = Mesh {};
    var mark: bool[>..] = [];
    mark.resize(m.edges.len,false);
    for p in selected.edges { mark[cage::find(m,p)] = true; }
    for e,i in m.edges {
        let segment = [m.points[e.a],m.points[e.b]];
        if mark[i] { sweep(selection,segment,0.022,6,true); }
        else { sweep(wires,segment,0.009,5,true); }
    }
    let place = at(v((mode-1)*1.95,0,0));
    instance(s,add_mesh(s,surface),place,Material { albedo: v(0.035,0.11,0.19), roughness: 0.57 });
    instance(s,add_mesh(s,wires),place,Material { albedo: v(0.41,0.67,0.74), emission: v(0.05,0.1,0.12) });
    instance(s,add_mesh(s,selection),place,Material { albedo: v(1,0.39,0.035), emission: v(0.85,0.16,0.01) });
}

fn main() {
    var s = Scene {};
    for mode in 3 { model(s,mode); }
    var floor = Mesh {};
    plane(floor,42,42);
    instance(s,add_mesh(s,floor),at(v(0,-0.01,0)),Material { albedo: v(0.18,0.23,0.265), roughness: 0.78 });
    let target = v(0,1.15,0);
    s.camera = Camera { eye: v(1.75,4.35,12),aim: target,ortho_height: 3.64 };
    s.environment = v(0.18,0.23,0.34);
    area_light(s,v(-3,4.5,4),target,v(0,1,0),2.2,2.8,v(104,95,85));
    area_light(s,v(3.2,4.9,-1.7),target,v(0,1,0),2.2,2.5,v(51,72,97));
    area_light(s,v(3.2,2.6,4),target,v(0,1,0),3.2,2.9,v(47,56,69));
    let cfg = Render { width: 720,height: 392,spp: 16,bounces: 1,jobs: 2 };
    var color: float3[>..] = [];
    render(s,cfg,color);
    assert(save_frame("build/cage.png",cfg,Grade { denoise: 0.47 },color) == "");
}
