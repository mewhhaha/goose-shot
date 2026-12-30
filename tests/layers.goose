import shot from "../src";

fn prop(s: Scene&, mesh: const Mesh&, pose: Transform, finish: Material, node: const u8[:], label: const u8[:]) {
    let material = add_material(s,finish);
    instance(s,add_mesh(s,mesh),pose,material);
    if node.len > 0 {
        add_node(s,-1,pose,node,s.instances.len-1);
        assert(name_material(s,material,label) == "");
    }
}

fn stage(s: Scene&, extra: bool = false, named: bool = true) {
    s.camera = Camera { eye: v(0,0,5),aim: float3_0,ortho_height: 2.2 };
    if extra {
        var distant = Mesh {};
        box(distant,float3_1);
        prop(s,distant,at(v(20,0,0)),Material {},"Other \"Ω\"","A\\B");
    }
    var rear = Mesh {};
    sphere(rear,0.78,2);
    prop(s,rear,at(v(-0.33,0.10,-0.18)),Material { albedo: v(0.55,0.18,0.015),emission: v(2.4,0.24,0.03) },
         if named { "Pear" } else { "" },"Glow");
    var front = Mesh {};
    rounded_box(front,v(0.94,1.34,0.25),0.11,4);
    let pose = Transform { translation: v(0.48,-0.12,1.24),rotation: spin(v(0,0,1),-0.18) };
    prop(s,front,pose,Material { albedo: v(0.05,0.34,0.58),emission: v(0.01,0.03,0.05) },
         if named { "Slate" } else { "" },"Ceramic");
    point_light(s,v(-1.5,2.5,4),rgb(84));
}

fn parity(f: const layers::Frame&, s: const Scene&, var cfg: Render) {
    var pixels: float3[>..] = [];
    var alpha: f32[>..] = [];
    if cfg.transparent {
        render_covered(s,cfg,pixels,alpha,f.area);
        for a,i in alpha { assert(abs(a-f.coverage[i]) < 0.000001); }
    } else { render(s,cfg,pixels,f.area); }
    for p,i in pixels { assert(p == f.beauty[i]); }
    cfg.pass = Pass.Depth;
    render(s,cfg,pixels,f.area);
    for p,i in pixels { assert(p == rgb(f.depth[i])); }
    cfg.pass = Pass.Normal;
    render(s,cfg,pixels,f.area);
    for p,i in pixels { assert(length(2*p-rgb(f.coverage[i])-f.normal[i]) < 0.000003); }
    cfg.pass = Pass.Emission;
    render(s,cfg,pixels,f.area);
    for p,i in pixels { assert(p == f.emission[i]); }
    cfg.pass = Pass.Object;
    render(s,cfg,pixels,f.area);
    // Reconstruct the standalone debug palette from the actual matte ranks.
    for p,i in pixels {
        var debug = float3_0;
        var sum: f32 = 0;
        var previous: f32 = 1;
        for rank in f.object_ranks {
            let item = f.objects[i*f.object_ranks+rank];
            assert(item.y <= previous);
            previous = item.y;
            sum += item.y;
            if item.y == 0 { assert(item.x == 0); continue; }
            let back = item.x == layers::id("Pear");
            assert(back || item.x == layers::id("Slate"));
            let material = if back { layers::id("Glow") } else { layers::id("Ceramic") };
            var found = false;
            for j in f.material_ranks {
                if f.materials[i*f.material_ranks+j] == (float2 { material,item.y }) { found = true; }
            }
            assert(found);
            debug += object_color(if back { 0 } else { 1 })*item.y;
        }
        assert(abs(sum-f.coverage[i]) < 0.000001);
        assert(length(debug-p) < 0.000003);
    }
}

fn anonymous() {
    var a = Scene {};
    var b = Scene {};
    stage(a,false,false);
    stage(b,true,false);
    var first = layers::Frame {};
    var next = layers::Frame {};
    let cfg = Render { width: 43,height: 33,spp: 1 };
    assert(layers::render(first,a,cfg) == "");
    assert(layers::render(next,b,cfg) == "");
    var covered = 0;
    for x,i in first.objects {
        if x.y != 0 { covered++; }
        assert(x == next.objects[i] && first.materials[i] == next.materials[i]);
    }
    assert(covered > 100);
    var wax = Material { subsurface:0.85,subsurface_radius:rgb(0.01) };
    var s = Scene {};
    add_material(s,Material {});
    add_material(s,wax);
    wax.subsurface_radius = rgb(0.05);
    add_material(s,wax);
    add_material(s,Material { transmission:1 });
    add_material(s,Material { transmission:1,rough_transmission:true });
    var names = layers::Names {};
    var manifest: u8[>..] = [];
    assert(layers::material_names(names,manifest,s) == "");
    assert(names.ids[3] != names.ids[4]);
    assert(names.ids[0] != names.ids[1] && names.ids[1] != names.ids[2]);
}

fn mapped_surface() {
    var s = Scene {};
    stage(s);
    s.camera.ortho_height = 0;
    s.camera.aperture = 0.1;
    s.camera.focus = 3;
    let texels: u8[16] = [255,170,50,255,255,130,50,0,255,170,40,0,255,180,40,255];
    let mask,issue = texture_rgba(s,2,2,texels);
    assert(issue == "");
    let normal,problem = texture_linear(s,1,1,[v(0.7,0.3,1)]);
    assert(problem == "");
    s.materials[1].texture = mask;
    s.materials[1].alpha_mask = true;
    s.materials[1].normal_texture = normal;
    s.materials[0].emission_texture = mask;
    var cfg = Render { width: 75,height: 57,spp: 7,jobs: 3,seed: 43,transparent: true };
    var f = layers::Frame {};
    assert(layers::render(f,s,cfg) == "");
    parity(f,s,cfg);
    cfg.spp = 4;
    cfg.jobs = 4;
    s.lights.clear();
    assert(layers::render(f,s,cfg) == "");
    parity(f,s,cfg);
    cfg.shade_block = 4;
    cfg.balanced_preview = true;
    var mattes = layers::Frame {};
    assert(layers::render(f,s,cfg) == "");
    assert(layers::render(mattes,s,cfg,layers::Passes { beauty:false }) == "");
    assert(f.coverage == mattes.coverage && f.objects == mattes.objects && f.materials == mattes.materials);
    assert(f.normal == mattes.normal && f.emission == mattes.emission && f.depth == mattes.depth);
    s.nodes.clear();
    let parent = add_node(s,-1,Transform {},"Group");
    for &item,i in s.instances { add_node(s,parent,item.transform,"",i); }
    assert(layers::render(f,s,cfg) == "");
    for a,i in f.coverage {
        let rank = f.objects[i*f.object_ranks];
        if a != 0 { assert(rank.x == layers::id("Group")); }
        assert(rank.y == a && f.objects[i*f.object_ranks+1] == float2_0);
    }
}

fn limits() {
    var s = Scene {};
    s.camera = Camera { eye: v(0,0,5),aim: float3_0,ortho_height: 1 };
    for x,i in [-0.375,-0.125,0.25] {
        var m = Mesh {};
        rectangle(m,float3_0,v(if i < 2 { 0.24 } else { 0.49 },0,0),v(0,2,0));
        prop(s,m,at(v(x as f32,0,0)),Material {},["One","Two","Three"][i],"Same");
    }
    var f = layers::Frame {};
    let cfg = Render { width: 1,height: 1,spp: 4 };
    assert(layers::render(f,s,cfg) == "");
    assert(f.objects.len == 3 && f.objects[0].y == 0.5 && f.objects[2].y == 0.25);
    assert(f.materials[0] == (float2 { layers::id("Same"),1 }));
    assert(f.materials[1] == float2_0);
    assert(layers::render(f,s,cfg,layers::Passes { pairs: 1 }) != "");
    assert(f.objects.len == 3 && f.objects[0].y == 0.5);
    assert(layers::render(f,s,cfg,layers::Passes { pairs: 0 }) != "");
    assert(layers::render(f,s,cfg,layers::Passes { pairs: 9 }) != "");
    assert(layers::render(f,s,cfg,layers::Passes { false,false,false,false,false,false }) != "");
    assert(layers::render(f,s,cfg,layers::Passes {},Window { 1,0,1,1 }) != "");
    assert(layers::render(f,s,Render { width: 4096,height: 4096 }) != "");
    assert(layers::render(f,s,Render { spp: 0 }) != "");
    assert(layers::save(f,"build/tests/layers.png") != "");
    f.objects.clear();
    assert(layers::save(f,"build/tests/layers-incomplete.exr") != "");
    s.nodes[0].parent = 0;
    assert(layers::render(f,s,cfg) != "");
}

fn main() {
    assert(layers::name_hash("Cube")==0xa8fce865);
    assert(layers::name_hash("Material")==0x3913209d);
    assert(layers::converted(0x00001000)==0x00801000);
    assert(layers::converted(0xff800000)==0xff000000);
    var s = Scene {};
    stage(s);
    var f = layers::Frame {};
    var cfg = Render { width: 161,height: 113,spp: 16,jobs: 3,seed: 77,transparent: true };
    assert(layers::render(f,s,cfg) == "");
    assert(layers::save(f,"build/tests/layers.exr") == "");
    parity(f,s,cfg);
    var b = Scene {};
    stage(b,true);
    cfg.jobs = 1;
    assert(layers::render(f,b,cfg) == "");
    assert(layers::save(f,"build/tests/layers-insert.exr") == "");
    let crop = Window { 18,9,92,81 };
    assert(layers::render(f,s,cfg,layers::Passes {},crop) == "");
    assert(layers::save(f,"build/tests/layers-crop.exr") == "");
    cfg.jobs = 2;
    cfg.width = 83;
    cfg.height = 63;
    cfg.spp = 4;
    cfg.transparent = false;
    s.camera.ortho_height = 0;
    s.camera.aperture = 0.15;
    s.camera.focus = 4;
    assert(layers::render(f,s,cfg) == "");
    parity(f,s,cfg);
    cfg.spp = 1;
    assert(layers::render(f,s,cfg) == "");
    parity(f,s,cfg);
    let auxiliary = layers::Passes { false,false,true,true,false,false };
    assert(layers::render(f,s,cfg,auxiliary) == "");
    assert(f.objects.len == 0 && f.materials.len == 0 && f.beauty.len == 0 && f.depth.len == 0);
    assert(f.normal.len == 83*63 && f.emission.len == 83*63);
    anonymous();
    mapped_surface();
    limits();
    print("multilayer render, lens, crop, stable names, coverage and rank overflow passed");
}
