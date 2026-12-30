// Rebuild both editable projects, export a flex animation for each and
// render the reimported game mesh beside the original control surface.
import shot from "../src";
import .pinna_finish;

fn roll(t: f32) -> floatq { spin(v(0,1,0),t) }

fn stand(s: Scene&, x: f32) {
    var base = Mesh {};
    cylinder(base,0.584,0.128,64,true);
    instance(s,add_mesh(s,base),at(v(x,-1.684,0)),Material { albedo:v(0.083,0.132,0.161),roughness:0.37 });
    var band = Mesh {};
    cylinder(band,0.587,0.021,64,true);
    instance(s,add_mesh(s,band),at(v(x,-1.668,0)),Material { albedo:v(0.82,0.467,0.178),metallic:0.66 });
}

fn show_cage(s: Scene&, m: const cage::Model&, xf: Transform, full: bool) {
    var surface = Mesh {};
    var map = cage::RenderMap {};
    pinna::checked(cage::triangulate(surface,map,m,true));
    let color = if full { v(0.31,0.655,0.623) } else { v(0.839,0.39,0.179) };
    instance(s,add_mesh(s,surface),xf,Material { albedo:color,roughness:0.56 });
    var wire = Mesh {};
    var joint = Mesh {};
    for e in m.edges {
        let path = [m.points[e.a],m.points[e.b]];
        let row = e.a/pinna::SIDES;
        if (full && row >= 4 && row <= 6 && row == e.b/pinna::SIDES) || (!full && e.second < 0) {
            sweep(joint,path,0.017,7,true);
        } else { sweep(wire,path,0.008,5,true); }
    }
    instance(s,add_mesh(s,wire),xf,Material { albedo:v(0.021,0.045,0.061),roughness:0.42 });
    instance(s,add_mesh(s,joint),xf,Material { albedo:v(0.974,0.313,0.043),emission:v(0.157,0.029,0.017) });
}

fn show_sculpt(s: Scene&, world: const World&, tree: const Tree&, high: const Mesh&, xf: Transform) {
    instance(s,add_mesh(s,high),xf,Material { albedo:v(0.834,0.314,0.145),roughness:0.61 });
    var wire = Mesh {};
    for section in elbow::profile() {
        var path: float3[>..] = [];
        var guide = retopo::Guide {};
        pinna::trace(guide,world,tree,section,48);
        for p in guide.samples { path.push(p.p+p.normal*0.004); }
        path.push(path[0]);
        sweep(wire,path,0.0095,6,false);
    }
    instance(s,add_mesh(s,wire),xf,Material { albedo:v(0.998,0.83,0.57),emission:v(0.12,0.075,0.038) });
}

fn studio(s: Scene&, path: const u8[:]) {
    var floor = Mesh {};
    cyclorama(floor,24,9,-3.6,1.17,16);
    instance(s,add_mesh(s,floor),at(v(0,-1.748,0)),Material { albedo:v(0.052,0.104,0.153),roughness:0.71 });
    let focus = v(0,-0.01,0);
    s.camera = Camera { eye:v(0,1.33,10.2),aim:focus,ortho_height:4.03 };
    s.environment = v(0.29,0.35,0.438);
    area_light(s,v(-3.3,3.8,3.8),focus,v(0,1,0),2.6,2.4,v(113,99,77));
    area_light(s,v(3.38,4.2,-1.8),focus,v(0,1,0),1.9,1.7,v(84,101,146));
    area_light(s,v(3.6,1.14,3.2),focus,v(0,1,0),3.14,2.8,v(33,43,52));
    area_light(s,v(-0.2,0.21,4.96),focus,v(0,1,0),5.36,2.93,v(27,30,42));
    let cfg = Render { width:936,height:480,spp:36,bounces:1,jobs:2 };
    var color: float3[>..] = [];
    render(s,cfg,color);
    pinna::checked(save_frame(path,cfg,Grade { denoise:0.56 },color));
}

fn export_arm(m: cage::Model&, stack: const multires::Stack&, bent: cage::Model&, stem: const u8[:]) {
    let ratio = pinna::flex(bent,m,stack);
    print(stem," control ",m.faces.len," quads, minimum projected area ratio ",ratio);
    pinna::artwork(m);
    pinna::artwork(bent);
    pinna::checked(multires::save(stack,m,str(stem,".mres")));
    var low = Mesh {};
    var curves: rig::Delta[>..] = [];
    var result = normal_bake::Result {};
    var layout = unwrap::Layout {};
    pinna::transfer(low,curves,result,layout,m,bent,stack);
    print("Baked ",result.stats.hits," hits and ",result.stats.missed," misses, ",layout.charts.len,
          " chart, max stretch ",layout.peak,", game ",low.faces.len," triangles");
    let path = str(stem,".glb");
    pinna::publish(path,low,curves,result);
}

fn process(sculpted: bool, display: bool) {
    let name = if sculpted { "clay" } else { "polygon" };
    let stem = str("build/pinna-",name);
    var m = cage::Model {};
    var half = cage::Model {};
    var high = Mesh {};
    var world = World {};
    var tree = Tree {};
    if sculpted {
        var clay0 = clay::Session {};
        pinna::sculpt(clay0,high);
        pinna::checked(clay::save(clay0,str(stem,".clay")));
        pinna::checked(retopo::reference(world,tree,high));
        let report = pinna::guides(m,world,tree);
        print("Remesh ",high.faces.len," triangles, sample peak ",report.max_deviation," RMS ",report.rms_deviation);
    } else { pinna::polygon(m,half); }
    var stack = multires::Stack {};
    pinna::layers(stack,m,world,tree);
    var bent = cage::Model {};
    export_arm(m,stack,bent,stem);
    if !display { return; }
    let path = str(stem,".glb");
    var s = Scene {};
    pinna::checked(load_scene_at(s,path,0,1.0));
    let turn = roll(0.27);
    s.instances[0].transform = Transform { v(1.6,0,0),turn };
    let first: f32 = -3.09;
    if sculpted {
        let xf = Transform { v(first,-0.023,0),roll(0.47),rgb(0.8) };
        show_sculpt(s,world,tree,high,xf);
    } else {
        show_cage(s,half,Transform { v(first-0.058,0,0),roll(0.84) },false);
    }
    show_cage(s,m,Transform { v(-1.748,0,0),roll(0.285) },true);
    var smooth = cage::Model {};
    pinna::checked(multires::evaluate(smooth,bent,stack,3));
    var surface = Mesh {};
    var map = cage::RenderMap {};
    pinna::checked(cage::triangulate(surface,map,smooth));
    instance(s,add_mesh(s,surface),Transform { v(-0.492,0,0),turn },
             Material { albedo:v(0.826,0.739,0.568),roughness:0.475 });
    for x in [first,-1.748,-0.492,1.6] { stand(s,x); }
    studio(s,str(stem,".png"));
}

fn main() {
    let a = args();
    if a.len == 2 && a[1] == "widen" {
        for stem in ["build/pinna-polygon","build/pinna-clay"] {
            var m = cage::Model {};
            var stack = multires::Stack {};
            pinna::checked(multires::load(stack,m,str(stem,".mres")));
            pinna::widen(m);
            var bent = cage::Model {};
            export_arm(m,stack,bent,str(stem,"-wide"));
        }
        return;
    }
    if a.len > 1 && (a.len != 2 || a[1] != "assets") { fail("expected assets, widen or no arguments"); }
    process(false,a.len == 1);
    process(true,a.len == 1);
}
