import shot from "../src";
import crest from "../studies";

fn close(got: float3, expected: float3) { assert(distance(got,expected) < 0.00001); }

fn pixel(s: const Scene&, x: f32, y: f32, object: i32 = 0) -> SamplePoint {
    let t = s.instances[object].transform;
    let n = unit(rotate(t.rotation,v(0,0,1)/t.scale));
    let p = rotate(t.rotation,v(x,y,0)*t.scale)+t.translation;
    SamplePoint { p,n,float2_0,n,true,float2_0,float4_1,false,object }
}

fn panel_scene(s: Scene&) {
    var quad = Mesh {};
    rectangle(quad,v(-0.25,0,0),v(0.5,0,0),v(0,1,0));
    rectangle(quad,v( 0.25,0,0),v(0.5,0,0),v(0,1,0));
    let mesh = add_mesh(s,quad);
    let id = add_material(s,Material { albedo:v(0.1,0.2,0.3),roughness:0.65,metallic:0.2 });
    instance(s,mesh,Transform {},id);
    instance(s,mesh,at(v(0,0,-0.01)),id);
    s.camera = Camera { eye:v(0,0,2),aim:float3_0,ortho_height:1 };
}

fn sorting() {
    var s = Scene {};
    panel_scene(s);
    var p = decal::Projector { receiver:0,id:9,opacity:0.5,paint:decal::Paint { color:v(1,0,0),color_mix:1 } };
    assert(decal::place(s,p) == "");
    assert(decal::place(s,p) != "");
    p.id = 3;
    p.paint.color = v(0,1,0);
    assert(decal::place(s,p) == "");
    p.order = -1;
    p.id = 17;
    p.paint.color = v(0,0,1);
    assert(decal::place(s,p) == "");
    assert(s.decals[0].id == 17 && s.decals[1].id == 3 && s.decals[2].id == 9);
    let a0 = pixel(s,0,0);
    let a1 = pixel(s,0,0,1);
    close(sample_material(s,s.materials[0],a0).albedo,v(0.5125,0.275,0.1625));
    close(sample_material(s,s.materials[0],a1).albedo,s.materials[0].albedo);
    assert(s.instances[0].material == s.instances[1].material && s.materials.len == 1);
    p.order = 1;
    p.id = 3;
    p.paint.color = float3_1;
    assert(decal::place(s,p,true) == "" && s.decals[2].id == 3);
    p.edge = 2;
    assert(decal::place(s,p,true) != "" && s.decals[2].edge == 0);
    var invalid = p;
    invalid.edge = 0;
    invalid.mask = 0;
    assert(decal::project(s,invalid,a0).weight == 0);
    assert(decal::remove(s,0,9) && !decal::remove(s,0,9));
    let a,e = texture_rgba(s,1,1,[255,255,255,64],false);
    assert(e == "");
    p.edge = 0.1;
    p.opacity = 1;
    p.mask = a;
    p.channel = ScalarChannel.Alpha;
    p.receiver = 1;
    assert(decal::place(s,p) == "");
    let center = decal::project(s,p,pixel(s,0,0,1));
    assert(abs(center.weight-64.0/255) < 1e-6);
    assert(abs(decal::project(s,p,pixel(s,0.45,0,1)).weight-center.weight*0.5) < 1e-6);
    assert(validate(s) == "");
    var selection = Scene {};
    assert(impostor::subject(selection,s,[1]) == "");
    assert(selection.decals.len == 1 && selection.decals[0].receiver == 0);
    assert(validate(selection) == "");
    assert(save_scene(s,"build/live-decals.glb") != "");
    clear_scene(s);
    assert(s.decals.len == 0);
}

// Exact contact at a hard edge or a depth limit should remain visible
// after the receiver and projector take separate round trips to world.
fn boundaries() {
    var s = Scene {};
    panel_scene(s);
    let sample = pixel(s,0.25,0);
    for k in [1e-35 as f32,1e-18,1.0,1e18,1e35] {
        let p = decal::Projector { receiver:0,outward:v(0,0,k),up:v(0,k,0),
            paint:decal::Paint {normal:v(0.6*k,0,0.8*k),normal_mix:1} };
        let h = decal::project(s,p,sample);
        assert(h.weight == 1 && abs(h.uv.x-0.75) < 1e-6);
        close(decal::detail(s,p.paint,h,Transform {},sample.n,sample.n),v(0.6,0,0.8));
    }
    for sign in [1.0 as f32,-1.0] {
        for angle in 36 {
            let t = Transform { translation:v(2,-1,0.4),rotation:spin(unit(v(2,1,-1)),angle*0.17453293),
                                scale:v(sign*2,0.6,1.1) };
            s.instances[0].transform = t;
            let center = v(0.18,-0.11,0);
            let pt = pixel(s,center.x,center.y);
            let seed = decal::Projector { receiver:0,size:float2 { 0.2,0.38 },behind:0.02,ahead:0.01,
                paint:decal::Paint { normal:v(0.6,0.4,0.8),normal_mix:1 } };
            let p,e = decal::picked(s,seed,pt.p,pt.g,rotate(t.rotation,v(0,1,0)));
            assert(e == "");
            for d in [v(0.1,0,0),v(-0.1,0,0),v(0,0.19,0),v(0,-0.19,0),v(0,0,0.01),v(0,0,-0.02)] {
                var point = pt;
                point.p = rotate(t.rotation,(center+d)*t.scale)+t.translation;
                let hit = decal::project(s,p,point);
                assert(hit.weight == 1 && hit.uv.x >= 0 && hit.uv.x <= 1 && hit.uv.y >= 0 && hit.uv.y <= 1);
                let mapped = decal::detail(s,p.paint,hit,t,pt.n,pt.n);
                close(mapped,rotate(t.rotation,unit(v(0.6*sign,-0.4,0.8))));
                point.p = rotate(t.rotation,(center+d*1.001)*t.scale)+t.translation;
                assert(decal::project(s,p,point).weight == 0);
            }
        }
    }
}

fn projection() {
    var s = Scene {};
    panel_scene(s);
    for sign in [1.0 as f32,-1.0 as f32] {
        let t = Transform { translation:v(2,-1,0.4),rotation:spin(unit(v(2,1,-1)),0.9),scale:v(sign*2,0.6,1.1) };
        s.instances[0].transform = t;
        let pt = pixel(s,0.18,-0.11);
        let seed = decal::Projector { receiver:0,id:18,cutoff_deg:45,behind:0.02,ahead:0.01,size:float2 { 0.2,0.38 } };
        let p,e = decal::picked(s,seed,pt.p,pt.g,rotate(t.rotation,v(0,1,0)));
        assert(e == "");
        close(p.center,v(0.18,-0.11,0));
        close(p.outward,v(0,0,1));
        let h = decal::project(s,p,pixel(s,0.23,-0.015));
        assert(h.weight == 1 && length(h.uv-float2 { 0.75,0.25 }) < 1e-5);
        assert(decal::project(s,p,pixel(s,0,0)).weight == 0);
        var q = pt;
        q.p -= pt.n*0.024;
        assert(decal::project(s,p,q).weight == 0);
        q.p = pt.p+pt.n*0.012;
        assert(decal::project(s,p,q).weight == 0);
        q.p = pt.p-pt.n*0.001;
        q.g = -pt.g;
        assert(decal::project(s,p,q).weight == 0);
        q.g = unit(rotate(t.rotation,v(1,0,0.75)/t.scale));
        assert(decal::project(s,p,q).weight == 0);
        q.g = pt.g;
        q.front = false;
        assert(decal::project(s,p,q).weight == 0);
        s.instances[0].transform = Transform { translation:v(6,1,9),rotation:spin(v(1,0,0),0.63) };
        assert(decal::project(s,p,pixel(s,0.18,-0.11)).weight == 1);
    }
}

fn passes() {
    var s = Scene {};
    panel_scene(s);
    point_light(s,v(0,0,2),rgb(4));
    let color,e = texture_linear(s,2,1,[v(0.1,0.7,1),v(0.9,0.2,1)]);
    let mask,r = texture_linear(s,2,1,[v(0,1,0),v(0,1,0)]);
    let detail,n = texture_linear(s,1,1,[v(0.8,0.7,0.9)]);
    assert(e == "" && r == "" && n == "");
    let paint = decal::Paint { color_mix:1,color_map:color,normal_mix:1,normal_map:detail,
        emission:v(0,0.4,1),emission_mix:0.5,metallic:0.8,metallic_mix:1 };
    let p = decal::Projector { receiver:0,id:2,size:float2 { 0.5,0.5 },paint:paint,mask:mask,channel:ScalarChannel.Green };
    let finger = decal::Projector { receiver:0,id:4,center:v(0.35,0,0),size:float2 { 0.10,0.60 },
        paint:decal::Paint { roughness:0.09,roughness_mix:1 } };
    assert(decal::place(s,p) == "" && decal::place(s,finger) == "");
    var cfg = Render { width:100,height:100,spp:1 };
    var image: float3[>..] = [];
    let left = 50*100+49;
    let right = left+1;
    for sign in [1.0 as f32,-1.0 as f32] {
        let mark = if sign > 0 { 5085 } else { 5014 };
        s.instances[0].transform.scale.x = sign;
        for filtered in [false,true] {
            cfg.filter_gloss = filtered;
            cfg.pass = Pass.Albedo;
            render(s,cfg,image);
            close(0.5*(image[left]+image[right]),v(0.5,0.45,1));
            close(image[mark],s.materials[0].albedo);
            close(image[5004],s.materials[0].albedo);
            assert((image[right].x-image[left].x)*sign > 0.02);
            cfg.pass = Pass.Normal;
            render(s,cfg,image);
            let world = unit(v(0.6*sign,-0.4,0.8));
            close(image[left]*2-float3_1,world);
            close(image[mark],v(0.5,0.5,1));
            close(image[5004],image[mark]);
            cfg.pass = Pass.Roughness;
            render(s,cfg,image);
            close(image[left],rgb(0.65));
            close(image[mark],rgb(0.09));
            close(image[5004],rgb(0.65));
            cfg.pass = Pass.Metallic;
            render(s,cfg,image);
            close(image[left],rgb(0.8));
            close(image[mark],rgb(0.2));
            cfg.pass = Pass.Beauty;
            render(s,cfg,image);
            var frame = layers::Frame {};
            assert(layers::render(frame,s,cfg) == "");
            close(image[left],frame.beauty[left]);
            close(frame.normal[left],world);
            close(frame.emission[left],v(0,0.2,0.5));
            close(frame.emission[mark],float3_0);
        }
    }
}

fn reflection() {
    // The camera looks at a mirror. A second panel, behind the eye, is
    // black apart from the emitter painted on its front face.
    var s = Scene {};
    var quad = Mesh {};
    panel(quad);
    let mesh = add_mesh(s,quad);
    instance(s,mesh,Transform {},Material { albedo:float3_1,metallic:1,roughness:0 });
    instance(s,mesh,Transform { translation:v(0,0,3),rotation:spin(v(0,1,0),3.14159265) },Material { albedo:float3_0 });
    let p = decal::Projector { receiver:1,size:float2 { 0.4,0.5 },
        paint:decal::Paint { emission:v(1,0.3,0.1),emission_mix:1 } };
    assert(decal::place(s,p) == "");
    s.camera = Camera { eye:v(0,0,2),aim:float3_0,ortho_height:0.90 };
    s.environment = float3_0;
    var image: float3[>..] = [];
    let cfg = Render { width:31,height:31,spp:4,bounces:2 };
    render(s,cfg,image);
    let a = image[480];
    assert(a.x > 0.7 && abs(a.y-0.3*a.x) < 1e-5 && image[470].x < 0.1);
    assert(decal::remove(s,1,0));
    render(s,cfg,image);
    assert(image[480] == float3_0);
}

fn curved() {
    var s = Scene {};
    crest::shield(s,Transform {},192);
    s.camera = Camera { eye:v(0,0,3),aim:float3_0,ortho_height:2.1 };
    let base = s.materials[0];
    let cfg = Render { width:128,height:128,spp:1,pass:Pass.Albedo };
    var image: float3[>..] = [];
    var front: float3[>..] = [];
    render(s,cfg,front);
    // The white belly crosses the disconnected central UV columns.
    let left = 84*128+63;
    assert(front[left].x > 0.95);
    close(front[left],front[left+1]);
    let rotation = spin(v(0,1,0),0.46);
    let pivot = v(3,0.2,0.9);
    s.instances[0].transform = Transform { pivot,rotation };
    s.camera.eye = pivot+rotate(rotation,v(0,0,3));
    s.camera.aim = pivot;
    render(s,cfg,image);
    var common = 0;
    for color,i in front {
        if color == float3_0 { continue; }
        assert(distance(image[i],color) < 0.001);
        common++;
    }
    assert(common > 11000);
    // An offset of only 55 mm separates the rear face. Keep it
    // unpainted even though the depth limit is 230 mm.
    s.camera.eye = pivot+rotate(rotation,v(0,0,-3));
    render(s,cfg,image);
    for c in image { if c != float3_0 { close(c,base.albedo); } }
    print("verified ",common," painted receiver pixels under rigid motion");
}

fn cached() {
    var s = Scene {};
    panel_scene(s);
    s.camera.ortho_height = 0;
    s.camera.fov = 24;
    point_light(s,v(0,0,2),rgb(7));
    let cfg = Render { width:27,height:27,spp:1 };
    var w = World {};
    var tree = Tree {};
    var grid = ShadowGrid {};
    var shaders = Shading {};
    var cache = frame_cache::State { w,tree,grid,shaders };
    var image: float3[>..] = [];
    var fresh: float3[>..] = [];
    for step in 4 {
        if step == 1 {
            let paint = decal::Paint { color:v(1,0,0),color_mix:1 };
            assert(decal::place(s,decal::Projector { receiver:0,paint:paint }) == "");
        }
        if step == 2 { s.decals[0].paint.color = v(0,1,0); }
        if step == 3 { assert(decal::remove(s,0,0)); }
        render_sample(cache,s,cfg,image,Window {},true,false);
        render(s,cfg,fresh);
        for c,i in fresh { close(image[i],c); }
        let c = image[364];
        if step == 1 { assert(c.x > c.y); }
        if step == 2 { assert(c.y > c.x); }
    }
}

fn main() {
    sorting();
    projection();
    boundaries();
    passes();
    reflection();
    curved();
    cached();
    print("verified sorted projectors, transformed picks, shared receivers, masks, seams, finish passes and mirror rays");
}
