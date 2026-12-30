// The valley is a repeatable content build. All meters, Y up. Export
// the same reusable geometry in the full and streamed configurations.
import shot from "../src";
import os;

let SEED: u32 = 6347;
let GUST = wind::Field { direction: float2 { 1,-0.23 }, origin: float2 { -22,5 },
                         seed: SEED, speed: 5, width: 10, strength: 0.26, loop_seconds: 10 };
let TREE = ecology::Layer.Tree;
let ROCK = ecology::Layer.Rock;
let GRASS = ecology::Layer.Grass;
let FLOWER = ecology::Layer.Flower;

fn routes(road: corridor::Route&, river: corridor::Route&, edit: bool) {
    var trail: corridor::Knot[>..] = [];
    let points = [
        v(-22,1.35,6.8),v(-18,1.45,7.3),v(-14,1.36,if edit { 8.8 } else { 6.9 }),
        v(-10,1.3,6.5),v(-6,1.22,5.6),v(-2,1.2,5),v(1,1.2,5),v(9,1.2,5),
        v(13,1.4,5),v(17,1.7,6.5),v(22,2.1,7.2),
    ];
    for p,i in points { trail.push(corridor::Knot { p,1.9,0.035,0.93,0.35,i == 6 }); }
    let at_road,road_err = corridor::build(road,trail,corridor::Kind.Road,12,0.2);
    if road_err != "" { print("road ",at_road," ",road_err); }
    assert(road_err == "");
    var channel: corridor::Knot[>..] = [];
    for p in [v(1,0.98,-25),v(2.5,0.88,-17),v(6.5,0.72,-10),v(5,0.55,-2),
              v(5,0.44,4),v(5.3,0.36,10),v(1,0.27,18),v(-1,0.21,25)] {
        channel.push(corridor::Knot { p,4.2,0.42,1.85,0.62 });
    }
    let at_river,err = corridor::build(river,channel,corridor::Kind.Stream,12,0.1);
    if err != "" { print("stream ",at_river," ",err); }
    assert(err == "");
}

fn hill(x: f32, z: f32) -> f32 { trig::exp2(-x*x-z*z) }

fn terrain_base(f: terrain::Field&) {
    let g = terrain::Grid { 97,97,v(-24,1.1,-24),float2 { 0.5,0.5 } };
    let relief = terrain::Relief { seed: SEED, amplitude: 0.62, wavelength: 7, octaves: 5 };
    assert(terrain::build(f,g,relief) == "");
    for &h,i in f.heights {
        let x: f32 = (i%97)*0.5-24;
        let z: f32 = (i/97)*0.5-24;
        h += 5.2*hill((x+14)/9,(z+16)/7.5)+3.6*hill((x-17)/8,(z+13)/9);
        h += 2.8*hill((x+5)/13,(z-22)/6)+1.2*hill((x-21)/5,(z-8)/9);
        if x >= -0.5 && x <= 10.5 && z >= 3 && z <= 7 { h = 1.17; }
    }
    var samples: erosion::Sample[>..] = [];
    let report,err = erosion::solve(f,samples,erosion::Model { seed: SEED,steps: 16,thermal_steps: 3 },[],48);
    assert(err == "" && report.rain > 0);
}

fn byte(x: f32) -> u8 { floor(clamp(x,0.0,1.0)*255+0.5) as u8 }

fn paint(folder: const u8[:], f: terrain::Field&, a: biome::Atlas&, road: const corridor::Route&,
         river: const corridor::Route&) {
    var trail: corridor::Sample[>..] = [];
    var stream: corridor::Sample[>..] = [];
    assert(corridor::carve(f,trail,road) == "");
    assert(corridor::carve(f,stream,river) == "");
    let layers = [
        biome::Layer { name: "trail", strength: 0 },
        biome::Layer { name: "gravel", water: biome::Band { 0,0.65,0.6 } },
        biome::Layer { name: "rock", slope: biome::Band { 29,90,10 } },
        biome::Layer { name: "moss", strength: 0.57, variation: 0.92 },
        biome::Layer { name: "meadow" },
    ];
    var shore: f32[>..] = [];
    var exclusion: f32[>..] = [];
    var strokes: biome::Paint[>..] = [];
    var mask: u8[>..] = [];
    for t,i in trail {
        let s = stream[i];
        let path = t.blend*(1-s.blend);
        if path > 0 { strokes.push(biome::Paint { i,0,path }); }
        let clear = max(t.exclusion,s.exclusion);
        exclusion.push(clear);
        shore.push(max(s.edge,0.0));
        mask.push(byte(path));
        mask.push(byte(s.blend));
        mask.push(byte(clear));
    }
    assert(save_rgb(str(folder,"/path-mask.png"),97,97,mask,false) == "");
    assert(biome::build(a,f,layers,[],shore,exclusion,strokes,4,SEED,4) == "");
}

fn reserve(zones: ecology::Zone[>..]&, route: const corridor::Route&) {
    for s,i in route.stations {
        if i == 0 { continue; }
        let p = route.stations[i-1].knot.position;
        zones.push(ecology::Zone { corridor::xz(p),corridor::xz(s.knot.position),s.knot.width*0.5+0.06 });
    }
}

fn sow(f: const terrain::Field&, a: const biome::Atlas&, patch: ecology::Patch&,
       road: const corridor::Route&, stream: const corridor::Route&) {
    let types = [
        ecology::Prototype { id: 1, layer: TREE, clearance: 0.68, canopy: 2, shade: 0.9 },
        ecology::Prototype { id: 2, layer: TREE, clearance: 0.55, canopy: 1.6, shade: 0.8 },
        ecology::Prototype { id: 3, layer: ROCK, clearance: 0.62, align: 0.55 },
        ecology::Prototype { id: 4, layer: GRASS, clearance: 0.15, lift: -0.05, align: 0.9 },
        ecology::Prototype { id: 5, layer: ROCK, weight: 0, clearance: 1.8 },
        ecology::Prototype { id: 6, layer: FLOWER, clearance: 0.1, align: 0.35 },
    ];
    let rules = [
        ecology::Rule { layer: TREE, attempts: 125, spacing: 2.7, min_scale: 0.72, max_scale: 1.12 },
        ecology::Rule { layer: ROCK, attempts: 190, cluster: 3, spread: 1.35, min_scale: 0.34, max_scale: 1.2 },
        ecology::Rule { layer: GRASS, attempts: 4800, cluster: 6, spread: 1.25, shade_response: -0.45,
                        max_slope: 42, min_scale: 0.74, max_scale: 1.24 },
        ecology::Rule { layer: FLOWER, attempts: 300, cluster: 5, spread: 0.9, max_slope: 24,
                        min_scale: 0.8, max_scale: 1.2 },
    ];
    var zones: ecology::Zone[>..] = [];
    reserve(zones,road);
    reserve(zones,stream);
    // Hand-seat an exposed ledge above the east bank. The stable IDs
    // reserve space before the surrounding layers resolve competition.
    var pins: ecology::Edit[>..] = [];
    for pt,i in [v(12,0,-6),v(14,0,-7.3),v(15.7,0,-8.6),v(12.5,0,-9.6)] {
        let ground,ok = terrain::sample(f,corridor::xz(pt));
        assert(ok);
        let t = Transform { v(pt.x,ground.height+0.25,pt.z),spin(v(0,1,0),0.38+0.12*i),float3_1*(1.08+0.1*i) };
        pins.push(ecology::Edit { 777001+i,5,t });
    }
    for station,i in stream.stations {
        if i%2 == 0 || uniform(SEED+678+(i as u32)) < 0.18 { continue; }
        let size = 0.28+0.52*uniform((SEED+(i as u32)));
        let side: f32 = if uniform(SEED+123+(i as u32)) < 0.47 { -1 } else { 1 };
        let direction = float2 { -station.tangent.y,station.tangent.x };
        let point = corridor::xz(station.knot.position)+direction*(side*(2.28+size*0.88+uniform(SEED+412+(i as u32))*0.84));
        let ground,inside = terrain::sample(f,point);
        let path,ok = corridor::query(road,point);
        if !inside || !ok || path.edge < 1.3 { continue; }
        let t = Transform { v(point.x,ground.height,point.y),spin(v(0,1,0),0.74*i),float3_1*size };
        pins.push(ecology::Edit { 778001+i,3,t });
    }
    assert(ecology::generate(patch,f,a,types,rules,SEED,zones,pins) == "");
    for p in patch.placements {
        let xz = ecology::location(p.transform);
        let trail,found = corridor::query(road,xz);
        let bank,ok = corridor::query(stream,xz);
        assert(found && ok && trail.edge > 0.05 && bank.edge > 0.05);
    }
}

fn grove(folder: const u8[:], info: chunks::Prototype, var profile: species::Profile, tint: float3) {
    profile.spokes = 4;
    profile.twigs = 3;
    profile.clusters = 6;
    profile.bud_spacing = 0.92;
    profile.leaf_length *= 1.55;
    profile.leaf_width *= 2.0;
    var bark = Mesh {};
    var leaves = Mesh {};
    var tree = species::Tree {};
    assert(species::grow(bark,leaves,tree,profile,species::Stage.Mature,species::Detail.Reduced) == "");
    var s = Scene {};
    let id0 = add_mesh(s,bark);
    let id1 = add_mesh(s,leaves);
    instance(s,id0,Transform {},Material { albedo: v(0.18,0.073,0.035), roughness: 0.78 });
    instance(s,id1,Transform {},Material { albedo: tint,roughness: 0.86 });
    var a = wind::Binding {};
    var b = wind::Binding {};
    assert(wind::bind_bark(a,tree,bark) && wind::bind_leaves(b,tree,leaves));
    var bundle = wind::Bundle {};
    assert(wind::register(bundle,s,id0,a) == "" && wind::register(bundle,s,id1,b) == "");
    let path = str(folder,"/asset-",info.id);
    assert(wind::save(bundle,s,GUST,path,[0.65 as f32,0.65]) == "");
    assert(chunks::capture(s,str(path,".png"),info,192) == "");
}

fn grass_model(folder: const u8[:]) {
    let p = grass::Patch { seed: SEED,count: 12,radius: float2 { 0.41,0.34 },height: 0.72,
                           width: 0.044,root_tint: v(0.05,0.078,0.013),tip_tint: v(0.51,0.53,0.11) };
    var m = Mesh {};
    var stems = grass::Clump {};
    assert(grass::grow(m,stems,p,3) == "");
    var s = Scene {};
    let mat,err = grass::material(s,p);
    assert(err == "");
    let id = add_mesh(s,m);
    instance(s,id,Transform {},mat);
    var b = wind::Binding {};
    var bundle = wind::Bundle {};
    assert(wind::bind_grass(b,stems,m) && wind::register(bundle,s,id,b) == "");
    assert(wind::save(bundle,s,GUST,str(folder,"/asset-4")) == "");
}

fn stone(folder: const u8[:], id: i64, size: float3, tint: float3) {
    var m = Mesh {};
    var info = rock::Info {};
    let p = rock::Profile { seed: SEED,size: size,levels: if id == 5 { 4 } else { 2 },boxiness: 0.89 };
    assert(rock::build(m,info,p) == "");
    var s = Scene {};
    instance(s,add_mesh(s,m),Transform {},Material { albedo: tint, roughness: 0.83 });
    assert(save_scene(s,str(folder,"/asset-",id,".glb")) == "");
}

fn flowers(folder: const u8[:]) {
    var stem = Mesh {};
    sweep(stem,[v(0,-0.05,0),v(0.05,0.42,0.01),v(-0.02,0.86,0)],0.012,4,true);
    var head = Mesh {};
    uv_sphere(head,0.096,5,3);
    var s = Scene {};
    instance(s,add_mesh(s,stem),Transform {},Material { albedo: v(0.097,0.18,0.03) });
    let bloom = add_mesh(s,head);
    let yellow = add_material(s,Material { albedo: v(1,0.56,0.035) });
    for i in 5 {
        let a: f32 = i*1.256637;
        let center = v(-0.02,0.86,0)+v(trig::cos(a),0,trig::sin(a))*0.075;
        instance(s,bloom,Transform { center,spin(v(0,1,0),-a),v(1,0.5,0.72) },yellow);
    }
    assert(save_scene(s,str(folder,"/asset-6.glb")) == "");
}

fn bridge(folder: const u8[:], river: const corridor::Route&) {
    var water = Mesh {};
    assert(corridor::ribbon(water,river,1.75) == "");
    assert(save_mesh(water,str(folder,"/water.glb")) == "");
    var s = Scene {};
    var cube = Mesh {};
    box(cube,float3_1);
    let wood = add_mesh(s,cube);
    let plank = add_material(s,Material { albedo: v(0.39,0.2,0.071),roughness: 0.79 });
    let light = add_material(s,Material { albedo: v(0.49,0.27,0.109),roughness: 0.75 });
    let dark = add_material(s,Material { albedo: v(0.2,0.092,0.045),roughness: 0.74 });
    let iron = add_material(s,Material { albedo: v(0.09,0.11,0.14),metallic: 0.77 });
    for i in 32 {
        let p = v(1.125+i*0.25,1.14,5);
        let width = 2.4+0.07*uniform(i as u32);
        let xf = Transform { p,floatq_identity,v(0.24,0.12,width) };
        instance(s,wood,xf,if i%3 == 0 { light } else { plank });
    }
    for side in [-1,1] {
        let z = 5+side*1.08;
        for i in 5 {
            let x = 1+2*i;
            instance(s,wood,Transform { v(x,1.0,z),floatq_identity,v(0.16,2.1,0.16) },dark);
            instance(s,wood,Transform { v(x,2.065,z),floatq_identity,v(0.18,0.05,0.18) },iron);
        }
        instance(s,wood,Transform { v(5,1.91,z),floatq_identity,v(8.15,0.097,0.11) },plank);
        instance(s,wood,Transform { v(5,1.56,z),floatq_identity,v(8.15,0.059,0.06) },light);
        instance(s,wood,Transform { v(5,1.03,z),floatq_identity,v(8.15,0.15,0.21) },dark);
    }
    assert(save_scene(s,str(folder,"/bridge.glb")) == "");
}

fn line(out: u8[>..]&, f: const terrain::Field&, route: const corridor::Route&, road: bool) {
    out.push('[');
    for station,i in route.stations {
        if i > 0 { out.push(','); }
        var p = station.knot.position;
        if road {
            let ground,ok = terrain::sample(f,corridor::xz(p));
            assert(ok);
            p.y = if p.x >= 1 && p.x <= 9 { 1.2 } else { ground.height };
        }
        format(out,"[",p.x,",",p.y,",",p.z,"]");
    }
    out.push(']');
}

fn settings(folder: const u8[:], f: const terrain::Field&, road: const corridor::Route&,
            river: const corridor::Route&, edit: bool) {
    var data: u8[>..] = [];
    format(data,"{\"version\":1,\"seed\":",SEED,",\"edited\":",edit,",\"trail_radius\":0.95,",
           "\"stream_radius\":2.1,\"deck\":{\"size\":[8,0.12,2.4],\"center\":[5,1.14,5]},\"trail\":");
    line(data,f,road,true);
    data.append(",\"seam\":[");
    for x,i in [-0.01 as f32,0.0,0.01] {
        let ground,found = terrain::sample(f,float2 { x,5 });
        assert(found);
        if i > 0 { data.push(','); }
        format(data,"[",x,",",ground.height,",5]");
    }
    data.append("],\"stream\":");
    line(data,f,river,false);
    data.append(",\"views\":{\"near\":{\"eye\":[-5.45,2.95,3.1],\"aim\":[5,1.77,4.4]},");
    data.append("\"far\":{\"eye\":[4,23,27.8],\"aim\":[3,1,3]}}}\n");
    assert(write_file_atomic(str(folder,"/route.json"),data));
    var sky = Scene {};
    var rig = daylight::Rig {};
    let day = daylight::Cycle { elevation: 52,bearing: -149, arc: 130, irradiance: v(1.76,1.58,1.29),
                                sky_strength: 0.62, haze: 0.34, ground: v(0.35,0.42,0.33) };
    assert(daylight::setup(sky,rig,day,14.75,256) == "");
    assert(daylight::save(sky,rig,str(folder,"/valley"),
           daylight::Haze { half_distance: 185, half_height: 14 }) == "");
}

fn main() {
    let a = args();
    assert(a.len == 2 || (a.len == 3 && a[2] == "edit"));
    let folder = a[1];
    let edit = a.len == 3;
    assert(make_dir(folder));
    var road = corridor::Route {};
    var river = corridor::Route {};
    routes(road,river,edit);
    var f = terrain::Field {};
    terrain_base(f);
    var atlas = biome::Atlas {};
    paint(folder,f,atlas,road,river);
    var patch = ecology::Patch {};
    sow(f,atlas,patch,road,river);
    let models = [
        chunks::Prototype { 1,TREE,v(0.36,3.7,0.36),v(0,1.85,0),7.8,2.66,true },
        chunks::Prototype { 2,TREE,v(0.3,4,0.3),v(0,2,0),8.4,3.26,true },
        chunks::Prototype { 3,ROCK,v(1.04,0.74,0.85) },
        chunks::Prototype { id: 4,layer: GRASS,wind: true },
        chunks::Prototype { 5,ROCK,v(3.55,1.37,2.18) },
        chunks::Prototype { 6,FLOWER },
    ];
    grove(folder,models[0],species::oak(SEED),v(0.19,0.36,0.048));
    grove(folder,models[1],species::pine(SEED+1),v(0.028,0.145,0.081));
    stone(folder,3,v(1.3,0.93,1.1),v(0.25,0.26,0.235));
    stone(folder,5,v(4.3,1.7,2.8),v(0.37,0.28,0.22));
    grass_model(folder);
    flowers(folder);
    bridge(folder,river);
    settings(folder,f,road,river,edit);
    let materials = [
        biome::Surface { v(0.48,0.272,0.115),0.84 },
        biome::Surface { v(0.33,0.312,0.243),0.77 },
        biome::Surface { v(0.27,0.235,0.21),0.86 },
        biome::Surface { v(0.087,0.145,0.035),0.92 },
        biome::Surface { v(0.257,0.32,0.085),0.9 },
    ];
    assert(chunks::save(folder,chunks::Layout { cells: 48 },f,models,patch.placements,atlas,materials) == "");
    for item in models {
        var count = 0;
        for p in patch.placements { if p.prototype == item.id { count++; } }
        assert(count > 0);
        print("asset ",item.id,"  ",count," instances");
    }
}
