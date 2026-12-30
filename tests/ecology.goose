import shot from "../src";

fn valley(f: terrain::Field&, a: biome::Atlas&) {
    let g = terrain::Grid { 129,129,v(-64,0,-64) };
    assert(terrain::build(f,g) == "");
    var wet: f32[>..] = [];
    var trail: f32[>..] = [];
    for &h,i in f.heights {
        let x: f32 = i%129-64;
        let z: f32 = i/129-64;
        h = x*0.05;
        wet.push(if x < 10 { 1 } else { 0 });
        trail.push(if abs(z+15) <= 1 { 1 } else { 0 });
    }
    let forest = biome::Layer { name: "Forest", moisture: biome::Band { 0.6,1,0 } };
    let meadow = biome::Layer { "Meadow" };
    assert(biome::build(a,f,[forest,meadow],wet,[],trail) == "");
}

fn options() -> ecology::Prototype[9] {
    [
        ecology::Prototype { 10,ecology::Layer.Tree,1,0,0.32,2.7,0.92 },
        ecology::Prototype { 11,ecology::Layer.Tree,3,0,0.24,2.5,0.88 },
        ecology::Prototype { 12,ecology::Layer.Shrub,1,-1,0.3 },
        ecology::Prototype { 13,ecology::Layer.Fern,1,-1,0.09 },
        ecology::Prototype { 14,ecology::Layer.Flower,1,1,0.07 },
        ecology::Prototype { 15,ecology::Layer.Mushroom,1,-1,0.05 },
        ecology::Prototype { 16,ecology::Layer.Deadwood,1,0,0.22 },
        ecology::Prototype { 17,ecology::Layer.Rock,1,-1,0.22,0,0,-0.06,1 },
        ecology::Prototype { 18,ecology::Layer.Grass,1,-1,0.08 },
    ]
}

fn rules() -> ecology::Rule[8] {
    [
        ecology::Rule { layer: ecology::Layer.Shrub,attempts: 350,spacing: 1.5,max_shade: 0.6 },
        ecology::Rule { layer: ecology::Layer.Tree,attempts: 1100,spacing: 2.9,min_scale: 0.8,max_scale: 1.1 },
        ecology::Rule { layer: ecology::Layer.Deadwood,attempts: 280,spacing: 1.8 },
        ecology::Rule { layer: ecology::Layer.Mushroom,attempts: 2800,spacing: 0.18,near_wood: 2.5 },
        ecology::Rule { layer: ecology::Layer.Rock,attempts: 200,spacing: 0.9 },
        ecology::Rule { layer: ecology::Layer.Grass,attempts: 2700,spacing: 0.3,shade_response: -1 },
        ecology::Rule { layer: ecology::Layer.Fern,attempts: 1300,spacing: 0.4,min_shade: 0.2 },
        ecology::Rule { layer: ecology::Layer.Flower,attempts: 480,spacing: 0.15,
                        cluster: 5,spread: 1.25,max_shade: 0.08 },
    ]
}

fn check_counts(p: const ecology::Patch&, config: const ecology::Rule[:]) {
    var total = 0;
    for rule in config {
        let s = ecology::counts(p,rule.layer);
        assert(s.attempted == rule.attempts && s.placed > 0);
        assert(s.attempted == s.placed+s.edited+s.masked+s.excluded+s.steep+s.crowded+
               s.light+s.unsupported+s.sparse);
        total += s.placed+s.authored;
    }
    assert(total == p.placements.len);
    assert(ecology::counts(p,ecology::Layer.Tree).masked > 0);
    assert(ecology::counts(p,ecology::Layer.Fern).light > 0);
    assert(ecology::counts(p,ecology::Layer.Grass).sparse > 0);
    assert(ecology::counts(p,ecology::Layer.Mushroom).unsupported > 0);
    assert(ecology::counts(p,ecology::Layer.Flower).excluded > 0);
}

fn inspect(p: const ecology::Patch&) {
    var trees: float2[>..] = [];
    var wood: float2[>..] = [];
    var oak = 0;
    var pine = 0;
    var meadow = 0;
    var edge = 0;
    for q in p.placements {
        let t = q.transform;
        let xz = float2 { t.translation.x,t.translation.z };
        assert(abs(xz.y+15) > 1 && abs(xz.x-17) > 1.4);
        assert(length(xz-float2 { -22,14 }) > 3);
        if q.layer == ecology::Layer.Tree {
            assert(xz.x < 10);
            if q.prototype == 10 { oak += 1; } else { pine += 1; }
            if abs(xz.x) < 1 { edge += 1; }
            for other in trees { assert(length(other-xz) >= 2.9); }
            trees.push(xz);
        }
        if q.layer == ecology::Layer.Deadwood { wood.push(xz); }
        if q.layer == ecology::Layer.Fern { assert(q.shade >= 0.2); }
        if q.layer == ecology::Layer.Flower {
            assert(xz.x >= 9 && q.shade <= 0.08);
            meadow += 1;
        }
        if q.layer == ecology::Layer.Mushroom {
            var supported = false;
            for log in wood { if length(log-xz) <= 2.5 { supported = true; break; } }
            assert(supported);
        }
        if q.layer == ecology::Layer.Rock {
            assert(abs(t.translation.y-(xz.x*0.05-0.06)) < 0.00001);
            assert(length(rotate(t.rotation,v(0,1,0))-normalize(v(-0.05,1,0))) < 0.00001);
        }
    }
    assert(pine > 2*oak && oak > 30 && meadow > 60 && edge > 0);
}

fn tiled(f: const terrain::Field&, a: const biome::Atlas&, all: const ecology::Patch&,
         zones: const ecology::Zone[:], edits: const ecology::Edit[:]) {
    let pool = options();
    let config = rules();
    var lookup = dictionary<i64,i64> {};
    for q,i in all.placements { assert(lookup.insert(q.id,i)); }
    var seen = dictionary<i64,bool> {};
    var part = ecology::Patch {};
    var attempts: i64[8] = [0;8];
    // Reverse the row traversal and request tiles independently.
    for index in [3,0,2,1] {
        let tile = biome::Tile { 64*(index%2),64*(index/2),65,65 };
        assert(ecology::generate(part,f,a,pool,config,79,zones,edits,tile) == "");
        for s,i in part.stats { attempts[i] += s.attempted; }
        for q in part.placements {
            assert(seen.insert(q.id,true));
            let hit = lookup.get(q.id);
            if hit { assert(q == all.placements[hit]); }
            else { assert(false); }
            if q.id == 9000000 { assert(index == 3); }
        }
    }
    assert(seen.count == all.placements.len);
    for s,i in all.stats { assert(s.attempted == attempts[i]); }
}

fn main() {
    var f = terrain::Field {};
    var a = biome::Atlas {};
    valley(f,a);
    let pool = options();
    let config = rules();
    let path = ecology::Zone { float2 { 17,-64 },float2 { 17,64 },1.4 };
    let clear = ecology::Zone { float2 { -22,14 },float2 { -22,14 },3 };
    let zones = [path,clear];
    var p = ecology::Patch {};
    var q = ecology::Patch {};
    assert(ecology::generate(p,f,a,pool,config,79,zones) == "");
    check_counts(p,config);
    inspect(p);
    tiled(f,a,p,zones,[]);
    assert(ecology::generate(q,f,a,pool,config[..7],79,zones) == "");
    var trees = 0;
    for item in q.placements {
        if item.layer == ecology::Layer.Tree {
            assert(p.placements[trees] == item);
            trees += 1;
        }
    }
    assert(trees == ecology::counts(p,ecology::Layer.Tree).placed);
    let removed = p.placements[0].id;
    let moved = p.placements[1].id;
    let edits = [
        ecology::Edit { removed },
        ecology::Edit { moved,11,at(v(-2,1,32)) },
        ecology::Edit { 9000000,10,at(float3_0) },
    ];
    assert(ecology::generate(q,f,a,pool,config,79,zones,edits) == "");
    assert(q.placements[0].id == moved && q.placements[0].transform == edits[1].transform);
    assert(q.placements[1].id == 9000000 && q.placements[1].authored);
    for item in q.placements { assert(item.id != removed); }
    check_counts(q,config);
    tiled(f,a,q,zones,edits);
    let rule = ecology::Rule { layer: ecology::Layer.Tree,attempts: 320,spacing: 1000 };
    assert(ecology::generate(q,f,a,pool,[rule]) == "");
    let stats = ecology::counts(q,ecology::Layer.Tree);
    assert(stats.attempted == 320 && stats.placed == 1 && stats.crowded > 0);
    assert(ecology::generate(q,f,a,pool,[rule,rule]) != "");
    assert(ecology::generate(q,f,a,pool,[rule],1,[],[],biome::Tile { 0,0,129,129 },319) != "");
    assert(ecology::generate(q,f,a,pool,[rule],1,[],[edits[0],edits[0]]) != "");
    assert(q.placements.len == 1);
    var s = Scene {};
    var m = Mesh {};
    box(m,float3_1);
    let id = q.placements[0].prototype;
    let one = ecology::Binding { id,add_mesh(s,m),add_material(s,Material {}) };
    let two = ecology::Binding { id,add_mesh(s,m),0 };
    let bad,err = ecology::instantiate(s,q,[]);
    assert(err != "" && s.instances.len == 0);
    let spare = ecology::Binding { 42,two.mesh,0 };
    let n,ok = ecology::instantiate(s,q,[one,spare,two]);
    assert(ok == "" && n == 2 && s.instances[0].transform == s.instances[1].transform);
    assert(s.instances[0].mesh == one.mesh && s.instances[1].mesh == two.mesh);
    // A partial atlas must fail before replacing the previous placements.
    a.weights.clear();
    assert(ecology::generate(q,f,a,pool,[rule]) != "");
    assert(q.placements.len == 1 && q.placements[0].prototype == id);
}
