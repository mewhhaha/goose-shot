import shot from "../src";
import os;

let DEST = "build/tests/chunks-data";

fn library(tree: chunks::Prototype) {
    var p = species::pine(24);
    p.spokes = 4;
    p.twigs = 2;
    p.clusters = 4;
    var wood = Mesh {};
    var leaves = Mesh {};
    var plant = species::Tree {};
    assert(species::grow(wood,leaves,plant,p,species::Stage.Mature,species::Detail.Reduced) == "");
    var s = Scene {};
    instance(s,add_mesh(s,wood),Transform {},Material { albedo: v(0.31,0.15,0.06) });
    instance(s,add_mesh(s,leaves),Transform {},Material { albedo: v(0.095,0.33,0.16) });
    assert(save_scene(s,str(DEST,"/asset-21.glb")) == "");
    let camera = s.camera;
    assert(chunks::capture(s,str(DEST,"/asset-21.png"),tree) == "" && camera == s.camera);
    var small = tree;
    small.card_size = 1;
    assert(chunks::capture(s,str(DEST,"/invalid.png"),small) != "");
    var stone = Mesh {};
    var info = rock::Info {};
    assert(rock::build(stone,info,rock::Profile { levels: 2 }) == "");
    assert(save_mesh(stone,str(DEST,"/asset-22.glb")) == "");
    var patch = Mesh {};
    var stems = grass::Clump {};
    let seed = grass::Patch { count: 16 };
    assert(grass::grow(patch,stems,seed,3) == "");
    var blades = Scene {};
    let mat,err = grass::material(blades,seed);
    assert(err == "");
    let id = add_mesh(blades,patch);
    instance(blades,id,Transform { scale: float3_1*1.5 },mat);
    var binding = wind::Binding {};
    var bundle = wind::Bundle {};
    assert(wind::bind_grass(binding,stems,patch));
    assert(wind::register(bundle,blades,id,binding) == "");
    assert(wind::save(bundle,blades,wind::Field {},str(DEST,"/asset-23")) == "");
}

fn seams(f: const terrain::Field&) {
    let a = biome::Tile { 0,0,17,17 };
    let b = biome::Tile { 16,0,17,17 };
    var fine = Mesh {};
    var coarse = Mesh {};
    var idx: i32[>..] = [];
    assert(chunks::build(fine,idx,f,a,false) == "");
    assert(chunks::build(coarse,idx,f,b,true) == "");
    assert(fine.faces.len == 512 && coarse.faces.len == 216);
    let at_a = chunks::origin(f.grid,a);
    let at_b = chunks::origin(f.grid,b);
    var count = 0;
    var area: f32 = 0;
    for face in coarse.faces {
        let v0 = coarse.positions[face.x];
        let normal = cross(coarse.positions[face.y]-v0,coarse.positions[face.z]-v0);
        assert(normal.y > 0);
        area += normal.y*0.5;
    }
    assert(abs(area-144) < 0.0001);
    for p,i in coarse.positions {
        if p.x == 0 {
            let j = 17*count+16;
            assert(p+at_b == fine.positions[j]+at_a && coarse.normals[i] == fine.normals[j]);
            assert(abs(coarse.uvs[i].y-fine.uvs[j].y) < 0.000001);
            count++;
        }
    }
    assert(count == 17);
    for i in 129 {
        let p = float2 { -18,-12+i*12.0/128 };
        let ground,ok = terrain::sample(f,p);
        let y,found = chunks::height(coarse,idx,f.grid,b,p);
        assert(ok && found && abs(ground.height-y) < 0.000001);
    }
    for i in 2048 {
        let xz = float2 { -18+12*uniform((i*2) as u32),-12+12*uniform((i*2+1) as u32) };
        let y,ok = chunks::height(coarse,idx,f.grid,b,xz);
        assert(ok && is_finite(y));
    }
    assert(chunks::build(coarse,idx,f,biome::Tile { 0,0,8,8 },true) != "");
}

fn main() {
    var f = terrain::Field {};
    let g = terrain::Grid { 81,33,v(-30,1.25,-12),float2 { 0.75,0.75 } };
    let layout = chunks::Layout { world_x_mm: 1000000000123, world_z_mm: -2500000000007 };
    assert(terrain::build(f,g,terrain::Relief { seed: 777, amplitude: 1.65, wavelength: 7 }) == "");
    seams(f);
    let models = [
        chunks::Prototype { id: 21, layer: ecology::Layer.Tree, card_size: 8, card_y: 3.35,
                            collider: v(0.32,3.8,0.32), center: v(0,1.9,0) },
        chunks::Prototype { id: 22, layer: ecology::Layer.Rock, collider: v(1.6,1.1,1.35) },
        chunks::Prototype { id: 23, layer: ecology::Layer.Grass, wind: true },
    ];
    var instances: ecology::Placement[>..] = [];
    for z in 2 {
        for x in 5 {
            for model,i in models {
                var point = float2 { -28+x*12+i*3,-5+z*12-i*2 };
                if i == 0 && x == 1 && z == 1 { point = float2 { -18,0 }; }
                if i == 2 && x == 4 && z == 1 { point = float2 { 30,12 }; }
                let ground,ok = terrain::sample(f,point);
                assert(ok);
                let xf = Transform { v(point.x,ground.height,point.y),spin(v(0,1,0),0.54),float3_1*0.92 };
                instances.push(ecology::Placement { 9007199254740993+instances.len,model.id,model.layer,xf,0 });
            }
        }
    }
    var a = biome::Atlas {};
    assert(biome::build(a,f,[biome::Layer { "trail" },biome::Layer { name: "grass",variation: 0.9 }]) == "");
    let palette = [biome::Surface { v(0.35,0.21,0.11),0.72 },biome::Surface { v(0.09,0.35,0.075),0.88 }];
    assert(make_dir(DEST));
    library(models[0]);
    assert(chunks::save(DEST,chunks::Layout { cells: 5 },f,models,instances,a) != "");
    assert(chunks::save(DEST,layout,f,models[..2],instances,a) != "");
    let old = instances[1];
    instances[1].id = instances[0].id;
    assert(chunks::save(DEST,layout,f,models,instances,a) != "");
    instances[1] = old;
    instances[1].transform.translation.x = -31;
    assert(chunks::save(DEST,layout,f,models,instances,a) != "");
    instances[1] = old;
    instances[2].transform.scale = v(2,1,1);
    assert(chunks::save(DEST,layout,f,models,instances,a) == "wind placements require positive uniform scale");
    // The static rock allows distinct axis scales. Grass uses a 2× placement
    // on top of a 1.5× prototype, exercised by the Godot batch test.
    instances[1].transform.scale = v(2,1,1);
    instances[2].transform.scale = float3_1*2;
    assert(chunks::save(DEST,layout,f,models,instances,a,palette) == "");
    var probes: u8[>..] = [];
    probes.append("[");
    for i in 4 {
        for offset in [-0.01 as f32,0.0,0.01] {
            let x = -18+12*i+offset;
            let surface,found = terrain::sample(f,float2 { x,-6 });
            assert(found);
            if probes.len > 1 { probes.push(','); }
            format(probes,"[",x,",",surface.height,",-6]");
        }
    }
    probes.append("]\n");
    assert(write_file_atomic(str(DEST,"/checks.json"),probes));
    print("10 tiles, 512 near and 216 far triangles per tile, 30 placements");
}
