import shot from "../src";

// Two differently coloured layers. Source-over predicts 1/2 red, 1/4
// green and 1/4 sky, even when both layers have the same UVs.
fn check(s: Scene&) {
    assert(s.materials[0].alpha_blend && !s.materials[0].alpha_mask && !s.materials[0].double_sided);
    assert(s.materials[1].alpha_blend && s.materials[1].double_sided);
    s.environment = v(0,0,1);
    s.camera = Camera { eye:v(0,0,2),aim:float3_0,ortho_height:1 };
    var cfg = Render { width:48,height:48,spp:64,jobs:1 };
    var p: float3[>..] = [];
    var a: f32[>..] = [];
    var q: float3[>..] = [];
    var b: f32[>..] = [];
    render_covered(s,cfg,p,a);
    cfg.jobs = 3;
    render_covered(s,cfg,q,b);
    assert(p == q && a == b);
    render(s,cfg,q);
    var mean = float3_0;
    for c,i in q {
        mean += c;
        assert(abs(p[i].x+p[i].y-a[i]) < 0.0001);
        assert(length(c-p[i]-s.environment*(1-a[i])) < 0.0001);
    }
    mean /= q.len;
    assert(length(mean - v(0.5,0.25,0.25)) < 0.012);
    // Shadow rays use independent crossings too. A single pick uses
    // the 50% contour. The red card is invisible from behind.
    var w = World {};
    bake(w,s);
    var tree = Tree {};
    build_tree(tree,w);
    prepare_masks(tree,w,s);
    var blocked = 0;
    let eye = v(0.1,0,2);
    let dir = v(0,0,-1);
    for k in 16384 {
        if trace(tree,eye,dir,4,-1,true,1e-6,k).id >= 0 { blocked++; }
    }
    assert(abs(blocked-12288) < 225);
    assert(trace(tree,eye,dir,4,-1,false).id >= 0);
    assert(trace(tree,v(0.1,0,-0.5),-dir,4,-1,false).id < 0);
    s.camera.eye = v(0,0,-2);
    render(s,cfg,q);
    for c in q { assert(c.x == 0); }
}

// Filtering out a different object must not perturb which samples belong
// to this card. Depth always reports the centre ray at the 50% contour.
fn check_layers() {
    var s = Scene {};
    s.camera = Camera { eye:v(0,0,2),aim:float3_0,ortho_height:1 };
    var card = Mesh {};
    rectangle(card,float3_0,v(2,0,0),v(0,2,0));
    let id = add_mesh(s,card);
    let alpha = Material { alpha:0.25,alpha_blend:true,double_sided:true };
    instance(s,id,at(v(20,0,0)),alpha);
    instance(s,id,Transform {},alpha);
    add_node(s,-1,s.instances[0].transform,"Distant",0);
    add_node(s,-1,s.instances[1].transform,"Target",1);
    for ns in [1,4,64] {
        var cfg = Render { width:48,height:48,spp:ns,jobs:1 };
        var layer = layers::Frame {};
        var solo = layers::Frame {};
        assert(layers::render(layer,s,cfg) == "");
        let matte = layers::Passes {false,false,false,false,true,false};
        assert(layers::render(solo,s,cfg,matte,Window {},false,"Target") == "");
        assert(layer.coverage == solo.coverage);
        s.instances[1].transform.translation.z = 0.000001;
        var moved = layers::Frame {};
        assert(layers::render(moved,s,cfg) == "");
        assert(layer.coverage == moved.coverage);
        s.instances[1].transform.translation.z = 0;
        cfg.pass = Pass.Depth;
        var pixels: float3[>..] = [];
        render(s,cfg,pixels);
        for p,i in pixels { assert(p.x == layer.depth[i] && p.x == 0); }
    }

    var color = sprite::Sheet {};
    var normal = sprite::Sheet {};
    var depth = sprite::Sheet {};
    var sheets = impostor::OctBake { color,normal,depth };
    let config = impostor::Octahedral { grid:3,size:17,spp:256 };
    assert(impostor::bake_oct(sheets,s,[1],config) == "");
    var high = 0;
    for i in color.pixels.len/4 { high = max(high,color.pixels[4*i+3] as i64); }
    assert(high >= 56 && high <= 104);

    // Shoot through the internal diagonal and a point off the edge.
    // Two incident triangles represent a single 50% crossing in both cases.
    s.materials[1].alpha = 0.5;
    var w = World {};
    bake(w,s);
    var tree = Tree {};
    build_tree(tree,w);
    prepare_masks(tree,w,s);
    for x in [0.0,0.1] {
        var blocked = 0;
        for k in 16384 {
            if trace(tree,v(x as f32,0,2),v(0,0,-1),4,-1,true,1e-6,k).id >= 0 { blocked++; }
        }
        assert(abs(blocked-8192) < 280);
    }

    // The light diagnostic samples partial shadows even for point lights.
    let z = v(0,0,1);
    let lamp = v(0,0,2);
    point_light(s,lamp,float3_1);
    area_light(s,lamp,float3_0,v(0,1,0),0.2,0.2,float3_1);
    directional(s,-z,0,float3_1);
    directional(s,-z,2,float3_1);
    let point = SamplePoint { -z,z,float2_0,z,true };
    let m = Material {};
    var reports: inspect::LightReport[>..] = [];
    let swatch = texture::factors(m);
    assert(inspect::probe_lights(reports,s,w,tree,m,swatch,point,-1,z,z,z,7) == "");
    assert(reports.len == 4);
    for r in reports { assert(r.tested == 64 && r.visible > 16 && r.visible < 48); }
}

fn main() {
    check_layers();
    var s = Scene {};
    var card = Mesh {};
    rectangle(card,float3_0,v(2,0,0),v(0,2,0));
    let back = add_mesh(s,card);
    for i in 4 { assert(paint_vertex(card,i,float4 { 1,1,1,0.625 })); }
    let front = add_mesh(s,card);
    let map, err = texture_rgba(s,1,1,[255,255,255,128]);
    assert(err == "");
    instance(s,front,Transform {},Material {
        albedo:float3_0,emission:v(1,0,0),alpha:0.8,alpha_blend:true
    });
    instance(s,back,at(v(0,0,-1)),Material {
        albedo:float3_0,emission:v(0,1,0),texture:map,emission_texture:map,
        unlit_base:true,alpha_blend:true,double_sided:true
    });
    check(s);
    for path in ["build/blend.glb","build/blend.gltf"] {
        assert(save_scene(s,path) == "");
        var other = Scene {};
        assert(load_scene(other,path) == "");
        check(other);
    }
    s.materials[0].alpha_mask = true;
    assert(save_scene(s,"build/blend.glb") != "");
    print("blended coverage, independent shadows and round trips passed");
}
