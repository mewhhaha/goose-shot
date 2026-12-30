import shot from "../src";

// A worker can reserve its band anywhere in the shared list. Every
// individual cell and every face must have a stable candidate order.
fn compare_grids(a: const ShadowGrid&, b: const ShadowGrid&) {
    assert(a.planar && b.planar && a.size > 0 && a.size == b.size);
    assert(a.blockers.len >= 4096 && a.blockers.len == b.blockers.len);
    assert(a.local.len > 0 && a.local.len == b.local.len);
    for &face,i in a.local {
        assert(a.unoccluded[i] == b.unoccluded[i]);
        let other .= b.local[i].indices;
        assert(face.indices.len == other.len);
        for id,j in face.indices { assert(id == other[j]); }
    }
    assert(a.list.len == b.list.len && a.bins.len == b.bins.len);
    for &cell,i in a.bins {
        let other .= b.bins[i];
        assert(cell.far == other.far && cell.end-cell.first == other.end-other.first);
        for id,j in a.list[cell.first..cell.end] { assert(id == b.list[other.first+j]); }
    }
}

fn compare_occlusion() {
    var s = Scene {};
    var wall = Mesh {};
    plane(wall,12,12);
    instance(s,add_mesh(s,wall),Transform {},Material {});
    var bead = Mesh {};
    uv_sphere(bead,0.7,52,23);
    let id = add_mesh(s,bead);
    instance(s,id,at(v(0,0.9,0)),Material {});
    instance(s,id,at(v(-2.2,0.81,-0.65)),Material {});
    var w = World {};
    bake(w,s);
    var tree = Tree {};
    build_tree(tree,w);
    var grid = ShadowGrid {};
    var serial = ShadowGrid {};
    for pos in [v(2.7,3.8,1.3),v(3,0.91,2),v(0,-2.1,3)] {
        // Change resolution and light direction between builds. Include
        // a partial last band and a two-hemisphere fallback.
        let size: i64 = if pos.y > 3.0 { 253 } else { 96 };
        shadow_grid(grid,w,pos,size,true,4);
        if grid.planar {
            shadow_grid(serial,w,pos,size);
            compare_grids(grid,serial);
        }
        var lit = 0;
        var reduced = 0;
        for &f,i in w.facets {
            if grid.size == 0 { continue; }
            let compact = i < grid.local.len && grid.local[i].indices.len > 0;
            if compact {
                assert(!grid.unoccluded[i]);
                reduced += 1;
            }
            let a = w.vertices[f.idx.x].p;
            let b = w.vertices[f.idx.y].p;
            let c = w.vertices[f.idx.z].p;
            for k in 4 {
                let center = (a+b+c)/3.0;
                let p = if k == 0 { center } else { lerp(center,[a,b,c][k-1],0.85) };
                let hit = trace(tree,pos,p-pos,0.99999,i as i32,true);
                if grid.unoccluded[i] { assert(hit.id < 0); }
                else { assert(blocked(grid,p,i as i32) == (hit.id >= 0)); }
            }
            if grid.unoccluded[i] { lit += 1; }
        }
        if pos.y > 3.0 { assert(lit > 100 && reduced > 100); }
        if !grid.planar { assert(grid.local.len == 0); }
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

// The fifth possible occluder must discard the whole local list. Reuse
// the same grid in both directions so stale entries are also detected.
fn receiver_lists() {
    var grid = ShadowGrid {};
    var w = World {};
    for count in [1,2,3,1,0] {
        var scene = Scene {};
        var mesh = Mesh {};
        plane(mesh,8,8);
        // Keep the receiver off the far supporting plane of the scene.
        rectangle(mesh,v(0,-1,0),v(1,0,0),v(0,0,-1));
        for i in count {
            rectangle(mesh,v(i-2,1,1.5),v(0.25,0,0),v(0,0,-0.25));
        }
        instance(scene,add_mesh(scene,mesh),Transform {},Material {});
        bake(w,scene);
        shadow_grid(grid,w,v(0,4,0),64);
        assert(grid.planar && grid.size > 0);
        let expected = if count > 2 { 0 } else { count*2 };
        assert(grid.local[0].indices.len == expected);
        assert(grid.unoccluded[0] == (count == 0));
        // A span can enter and leave the same blocker. Its mask must
        // agree with individual probes for both local lists and grid bins.
        let lamp = Light { center: grid.origin, intensity: v(1,1,1) };
        let cam = view(Camera { eye: float3_0, aim: v(0,0,1) },17,1);
        let samples = [Visible { 1.0,0 }; 17];
        let row = v(-1.97,0,1.54)*(4.0/3.0);
        let step = v(1.0/6.0,0,0);
        let probe = shadow_probe(grid);
        let lit = span_visibility(probe,0,cam,lamp,0.0,row,step,samples[..]);
        for j in 17 {
            let p = row + step*j;
            assert(((lit & (1 << j)) == 0) == blocked(grid,p,0));
        }
        for i in 3 {
            let p = v(i-1.97,0,1.54)*(4.0/3.0);
            assert(blocked(grid,p,0) == (i < count));
            assert(blocked(grid,p,-1) == (i < count));
        }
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
    prepare_energy(lut);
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
    // Reverse the panel. Both direct panel samples and reflected paths
    // must use the same emission convention and solid-angle PDF.
    s.lights.clear();
    area_light(s,v(0,0,2),v(0,0,4),v(0,1,0),2,2,rgb(12.5663706));
    render(s,cfg,out);
    assert(out[0] == float3_0);
    s.lights.clear();
    area_light(s,v(0,0,2),v(0,0,4),v(0,1,0),2,2,rgb(12.5663706),true);
    render(s,cfg,out);
    assert(abs(out[0].x-expected) < 0.005);
    cfg.bounces = 1;
    render(s,cfg,out);
    assert(abs(out[0].x-expected) < 0.0003);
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

// A zero at the first corner is part of the linear combination. Adding
// an unused map routes the same untextured scene through general shading.
fn partial_normals() {
    var s = Scene {};
    var m = Mesh {};
    panel(m);
    m.normals[0] = float3_0;
    for &n in m.normals[1..] { n = unit(v(1,0,1)); }
    instance(s,add_mesh(s,m),Transform {}, Material { albedo: float3_1, ior: 1.0 });
    point_light(s,v(0,0,3),rgb(28.27433388));
    s.camera = Camera { eye: v(0,0,3), aim: float3_0, fov: 25 };
    var once: float3[>..] = [];
    var generic: float3[>..] = [];
    let cfg = Render { width: 41, height: 41, spp: 1, jobs: 1, interpolate: false };
    assert(validate(s)=="");
    render(s,cfg,once);
    pattern_texture(s,Pattern { kind: PatternKind.Noise });
    render(s,cfg,generic);
    var err: f32 = 0.0;
    for p,i in once { err = max(err,abs(p.x-generic[i].x)); }
    assert(err < 0.000001);
}

// The reflected panel straddles the geometric tangent at a 45 degree
// tilt. Where a BSDF sample cannot contribute, the light sample must
// keep all its weight. Compare both estimators over the panel.
fn terminal(normal: float3, rough: f32) {
    var s = Scene {};
    var m = Mesh {};
    panel(m);
    instance(s,add_mesh(s,m),Transform {}, Material { albedo: float3_1, metallic: 1.0, roughness: rough });
    let wo = v(0,0,1);
    let wi = normal*(2.0*dot(normal,wo)) - wo;
    let pos = v(-0.2, -0.18, 0);
    area_light(s,pos+wi*2.0,pos,v(0,1,0),1.6,1.6,rgb(8.042477));
    s.environment = float3_0;
    let count = 8192;
    var w = World {};
    var tree = Tree {};
    var grid = ShadowGrid {};
    var lut = Energy {};
    var shaders = Shading {};
    let cfg = Render { width: 1, height: 1, spp: count, bounces: 1 };
    prepare(s,cfg,w,tree,grid,lut,shaders);
    let pt = SamplePoint {pos,normal,float2_0,wo,true};
    let f = shaders.finishes[0];
    let lob = lobes(s.materials[0],f,dot(normal,wo));
    var reference: f64 = 0.0;
    var actual: f64 = 0.0;
    for sample in count {
        reference += direct(shaders.lights, tree,grid,lut,f,pt,0,wo,lob,false,55,sample,count).x;
        actual += radiance(s,w,tree,grid,lut,shaders,cfg,pt,0,wo,55,sample).x;
    }
    assert(reference/count > 0.90 && abs(reference-actual)/count < 0.01);
}

fn grazing_metal() {
    var s = Scene {};
    var m = Mesh {};
    panel(m);
    instance(s,add_mesh(s,m),Transform {},Material { albedo: float3_0, metallic: 1.0, roughness: 0.3 });
    point_light(s,v(-2.8,0,1.0),rgb(24));
    s.camera = Camera { eye: v(2.8,0,1), aim: float3_0, fov: 25 };
    var out: float3[>..] = [];
    let cfg = Render { width: 3, height: 3, spp: 1 };
    render(s,cfg,out);
    let fast = out[4].x;
    pattern_texture(s,Pattern { kind: PatternKind.Noise });
    render(s,cfg,out);
    assert(fast > 9.0 && abs(fast-out[4].x) < 0.0001);
}

// A black conductor still has grazing reflection, even with no base
// color. Near a head-on view the sampling proxy can be tiny. The lobe
// probabilities and the density used by the estimator must agree.
fn black_metal_weights() {
    let m = Material { albedo: float3_0, metallic: 1.0, roughness: 0.3 };
    let look = finish(m);
    for nv in [1.0 as f32,0.99,0.95,0.6,0.01] {
        let w = lobes(m,look,nv);
        assert(w.glass == 0.0 && w.diffuse == 0.0 && w.coat == 0.0);
        assert(abs(w.base-1.0) < 0.000001);
        let full = visible_pdf(nv,0.75,look.a2);
        assert(abs(density(w,look,nv,0.5,0.75)-full) < 0.000001);
    }
    let dark = Material { albedo: float3_0, ior: 1.0 };
    let matte = finish(dark);
    let d = lobes(dark,matte,1.0);
    assert(d.diffuse == 1.0 && d.base == 0.0 && d.coat == 0.0);
    let glass = Material { albedo: float3_1, ior: 1.0, transmission: 1.0 };
    let clear = finish(glass);
    let g = lobes(glass,clear,1.0);
    assert(g.glass == 1.0 && g.base + g.diffuse + g.coat == 0.0);
    // An index-matched substrate can still reflect through a top coat.
    var coated = glass;
    coated.clearcoat = 0.5;
    let film = finish(coated);
    let mix = lobes(coated,film,1.0);
    assert(abs(mix.glass-0.98) < 0.000001 && abs(mix.coat-0.02) < 0.000001);
    assert(mix.base == 0.0 && mix.diffuse == 0.0);
}

fn main() {
    black_metal_weights();
    grazing_metal();
    partial_normals();
    terminal(unit(v(0.5,0,0.8660254)),0.24);
    terminal(unit(v(0.70710678,0,0.70710678)),0.24);
    terminal(unit(v(0.8660254,0,0.5)),0.24);
    compare_occlusion();
    receiver_lists();
    test_glass();
    test_lighting();
    print("lighting tests passed");
}
