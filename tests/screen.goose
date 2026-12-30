import shot from "../src";

fn shift(p: const screen::Pixel&, e: const screen::Effect&) -> float3,bool {
    assert(p.seconds == 0.125 && p.width == 6 && p.height == 3);
    if e.name == "east" { return screen::color(p,1,0),true; }
    if e.name == "down" { return screen::color(p,0,1),true; }
    if e.name == "identity" { return screen::color(p),true; }
    return float3_0,false;
}

fn surface_probe(p: const screen::Pixel&, e: const screen::Effect&) -> float3,bool {
    let z = screen::depth(p);
    let n = screen::normal(p);
    if z > 0 { assert(abs(z-2.0) < 0.00001 && n == v(0,0,1)); }
    else { assert(n == float3_0); }
    return v(z,n.z,screen::color(p).x),true;
}

fn surface_buffers() {
    // The film reuses its beauty setup. The center probe needs normals
    // even on an emissive scene, and must leave the lens cache intact.
    var s = Scene {};
    var m = Mesh {};
    panel(m);
    instance(s,add_mesh(s,m),Transform {},Material { emission:rgb(0.37) });
    s.camera = Camera { eye:v(0,0,2),aim:float3_0,aperture:0.1 };
    let cfg = Render { width:27,height:19,spp:4,bounces:1 };
    let area = Window { 1,1,25,17 };
    var plan = screen::Plan {};
    assert(screen::bind(plan,[screen::Effect { name:"probe",normals:true }],[screen::Stage { "probe" }]) == "");
    var world = World {};
    var tree = Tree {};
    var grid = ShadowGrid {};
    var shaders = Shading {};
    var cache = frame_cache::State { world,tree,grid,shaders };
    var reference: float3[>..] = [];
    var image: float3[>..] = [];
    render(s,cfg,reference,area);
    assert(screen::apply(s,cfg,plan,0,area,reference,surface_probe) == "");
    assert(reference[0].x == 0 && reference[reference.len/2].x > 0);
    for i in 2 {
        let change = render_sample(cache,s,cfg,image,area,true,false);
        assert(i == 0 || change == frame_cache::Change.Unchanged);
        assert(screen::apply_with_cache(cache,true,s,cfg,plan,0,area,image,surface_probe) == "");
        assert(shaders.emission_only && shaders.offsets.len == 0 && image == reference);
    }
}

fn main() {
    surface_buffers();
    var s = Scene {};
    let east = screen::Effect { name:"east",radius:1 };
    let down = screen::Effect { name:"down",radius:1 };
    let identity = screen::Effect { name:"identity",inputs:[screen::toggle("active",true),screen::scalar("gain",0.5)] };
    let effects = [east,down,identity];
    var plan = screen::Plan {};
    let cfg = Render { width:6,height:3,spp:1 };
    let full = Window { 0,0,6,3 };
    var image: float3[>..] = [];
    for i in 18 { image.push(rgb(i)); }
    assert(screen::check([east,down,east]) == "screen pass east registered twice");
    assert(screen::bind(plan,effects,[screen::Stage { "missing" }]) == "screen pass missing is not registered");
    assert(screen::bind(plan,effects,[screen::Stage { "identity",[screen::toggle("gain",false)] }]) ==
           "screen pass identity wrong type for gain");
    assert(screen::bind(plan,effects,[screen::Stage { "identity",[screen::scalar("other",1)] }]) ==
           "screen pass identity unknown input other");
    let a = screen::Stage { "east" };
    let b = screen::Stage { "down" };
    let c = screen::Stage { "identity" };
    assert(screen::bind(plan,effects,[c]) == "");
    let baseline = screen::signature(93,plan);
    assert(screen::apply(s,cfg,plan,0.125,full,image,shift) == "");
    for value,i in image { assert(value == rgb(i)); }
    let override = screen::Stage { "identity",[screen::scalar("gain",2)] };
    assert(screen::bind(plan,effects,[override]) == "");
    assert(screen::signature(93,plan) != baseline && plan.stages[0].inputs[1].value.x == 2);
    assert(identity.inputs[1].value.x == 0.5);
    assert(screen::bind(plan,effects,[a,b,c]) == "");
    assert(plan.margin == 2 && !plan.depth && !plan.normals);
    let order = screen::signature(93,plan);
    assert(screen::apply(s,cfg,plan,0.125,full,image,shift) == "");
    for pixel,i in image {
        let expected = 6*min(i/6+1,2)+min(i%6+1,5);
        assert(pixel == rgb(expected));
    }
    assert(screen::bind(plan,effects,[b,a,c]) == "");
    assert(screen::signature(93,plan) != order);
    // Opposite edges, an unaligned interior crop and an even-length chain.
    let target = Window { 2,1,1,1 };
    let area = expand_window(target,6,3,2);
    image.clear();
    for y in area.height { for x in area.width { image.push(rgb(y*6+x)); } }
    assert(screen::bind(plan,effects,[a,a]) == "");
    assert(screen::apply(s,cfg,plan,0.125,target,image,shift) == "");
    assert(image.len == 1 && image[0] == rgb(10));
    assert(screen::apply(s,cfg,plan,0.125,target,image,shift) == "screen input does not cover the requested margins");
    assert(screen::bind(plan,effects,[screen::Stage { name:"east",enabled:false }]) == "");
    assert(plan.margin == 0 && plan.stages.len == 0);
    assert(screen::apply(s,cfg,plan,0.125,target,image,shift) == "" && image[0] == rgb(10));
    print("screen binding, typed controls, image edges, crop halos, order, identity and resume signatures passed");
}
