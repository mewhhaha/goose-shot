import shot from "../src";

fn compare_occlusion() {
    var s = Scene {};
    var wall = Mesh {};
    plane(wall,12,12);
    instance(s,add_mesh(s,wall),Transform {},Material {});
    var bead = Mesh {};
    uv_sphere(bead,0.7,44,21);
    let id = add_mesh(s,bead);
    instance(s,id,at(v(0,0.9,0)),Material {});
    instance(s,id,at(v(-2.2,0.81,-0.65)),Material {});
    var w = World {};
    bake(w,s);
    var tree = Tree {};
    build_tree(tree,w);
    var grid = ShadowGrid {};
    for pos in [v(2.7,3.8,1.3),v(3,0.91,2),v(0,-2.1,3)] {
        shadow_grid(grid,w,pos,96);
        var lit = 0;
        for &f,i in w.facets {
            if grid.size == 0 || !grid.unoccluded[i] { continue; }
            let a = w.vertices[f.idx.x].p;
            let b = w.vertices[f.idx.y].p;
            let c = w.vertices[f.idx.z].p;
            for k in 4 {
                let center = (a+b+c)/3.0;
                let p = if k == 0 { center } else { lerp(center,[a,b,c][k-1],0.85) };
                let hit = trace(tree,pos,p-pos,0.99999,i as i32,true);
                assert(hit.id < 0);
            }
            lit += 1;
        }
        if pos.y > 3.0 { assert(lit > 100); }
        var obscured = 0;
        for i in 4096 {
            let code = (i as u32)*2;
            let p = v(7.0*uniform(code)-3.5,0,6.0*uniform(code+1)-3);
            let d = p-pos;
            let hit = trace(tree,pos,d,0.99999,-1,true);
            if hit.id >= 0 { obscured += 1; }
            if grid.size > 0 { assert(blocked(grid,p,-1) == (hit.id >= 0)); }
        }
        if pos.y > 0.0 { assert(obscured > 50); }
    }
}

fn test_glass() {
    var s = Scene {};
    s.camera = Camera { eye: v(0,0,3), aim: float3_0, fov: 45 };
    s.environment = float3_0;
    var panel = Mesh {};
    rectangle(panel,float3_0,v(2,0,0),v(0,2,0));
    let g = add_mesh(s,panel);
    let tint = v(0.8,0.2,0.9);
    instance(s,g,Transform {},Material { ior: 1.0, transmission: 1.0, albedo: tint });
    let light = v(2,1.5,0.3);
    instance(s,g,at(v(0,0,-1)), Material { emission: light });
    var cfg = Render { width: 61, height: 61, spp: 1 };
    var out: float3[>..] = [];
    render(s,cfg,out);
    assert(out[out.len/2] == float3_0);
    cfg.bounces = 2;
    render(s,cfg,out);
    assert(distance(out[out.len/2],tint*light) < 0.00001);
    s.materials[0].ior = 1.5;
    s.materials[0].roughness = 0.02;
    let m .= s.materials[0];
    let f = finish(m);
    var lut = Energy {};
    prepare_energy(lut,f.rough);
    let n = v(0,0,1);
    let wo = unit(v(1,0,0.4));
    let weights = lobes(m,f,wo.z);
    var events = 0;
    var state: u32 = 3;
    for i in 64 {
        let path = scatter(m,f,lut,weights,n,wo,false,tint,state);
        if path.pdf == 0.0 && path.weight == float3_1 {
            events += 1;
            assert(distance(path.wi,v(-wo.x,wo.y,wo.z)) < 0.00001);
        }
    }
    assert(events > 24);
}

fn test_lighting() {
    // At a diffuse point on axis 2 units from a 2 by 2 square, compare
    // both estimators with dense quadrature over its solid angle.
    var s = Scene {};
    var p = Mesh {};
    panel(p);
    s.camera = Camera { eye: v(0,0,3), aim: float3_0, fov: 0.02 };
    s.environment = float3_0;
    instance(s,add_mesh(s,p),Transform {},Material { albedo: float3_1, ior: 1 });
    area_light(s,v(0,0,2),float3_0,v(0,1,0),2,2,rgb(12.5663706));
    var total = 0.0;
    for y in 128 {
        for x in 128 {
            let a = (x+0.5)/64.0-1.0;
            let b = (y+0.5)/64.0-1.0;
            let d2 = 4.0+a*a+b*b;
            total += 16.0/(PI*d2*d2);
        }
    }
    let expected = total/16384.0;
    var out: float3[>..] = [];
    var cfg = Render { width: 1, height: 1, spp: 1024 };
    render(s,cfg,out);
    assert(abs(out[0].x-expected) < 0.0003);
    cfg.bounces = 2;
    render(s,cfg,out);
    assert(abs(out[0].x-expected) < 0.005);
    // A nearly specular white metal should return the radiance of the
    // panel it reflects. A uniform panel sample alone is unlikely to
    // hit its tiny lobe in a 16-sample exposure.
    s.materials[0] = Material { metallic: 1.0, albedo: float3_1, roughness: 0.04 };
    cfg.bounces = 1;
    cfg.spp = 16;
    var radiance_sum = 0.0;
    for i in 12 {
        cfg.seed = i as u32;
        render(s,cfg,out);
        // A single reflected sample can miss the edge of the source.
        assert(abs(out[0].x-1.0) < 0.075);
        radiance_sum += out[0].x;
    }
    assert(abs(radiance_sum/12.0-1.0) < 0.01);
    // A blocker behind the camera can still hide a reflected panel.
    s.camera.eye = v(0,0,0.6);
    instance(s, 0, at(v(0,0,1.0)), Material {});
    render(s,cfg,out);
    assert(out[0] == float3_0);
}

fn main() {
    compare_occlusion();
    test_glass();
    test_lighting();
    print("lighting tests passed");
}
