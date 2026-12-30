import shot from "../src";

fn mass(r: erosion::Report) {
    let water = r.rain-r.water_retained-r.water_lost;
    let rock = r.eroded-r.deposited-r.suspended-r.sediment_lost;
    assert(abs(water) < 1e-10*max(1.0,r.rain));
    assert(abs(rock) < 1e-10*max(1.0,r.eroded));
}

fn level() {
    var f = terrain::Field {};
    assert(terrain::build(f,terrain::Grid { 8,5,v(0,7,0) }) == "");
    var samples: erosion::Sample[>..] = [];
    let closed = erosion::Model { boundary: erosion::Boundary.Closed, thermal_steps: 3 };
    let report,err = erosion::solve(f,samples,closed);
    assert(err == "" && report.eroded == 0 && report.water_lost == 0 && report.rain > 0);
    mass(report);
    for s,i in samples {
        assert(f.heights[i] == 7 && s.direction == float2_0 && s.runoff == 0);
        assert(s.water == s.rain && s.rain > 0);
    }
    let old = samples[0];
    let wet,b = erosion::solve(f,samples,erosion::Model { seed: 2, flow: 1 });
    assert(b == "" && wet.water_lost > 0 && wet.sediment_lost == 0 && wet.eroded == 0);
    mass(wet);
    assert(samples[0].rain != old.rain && samples[0].water == 0 && samples[9].water > 0);
    assert(erosion::bytes(8,5) == 3840 && erosion::bytes(-1,4) == 0);
    let unchanged = samples[0];
    let tiny,c = erosion::solve(f,samples,closed,[],4,3839);
    let invalid,d = erosion::solve(f,samples,erosion::Model { pickup: 2 });
    let bad,e = erosion::solve(f,samples,closed,[1,1]);
    assert(c != "" && d != "" && e != "" && samples[0] == unchanged && f.heights[0] == 7);
}

fn incline() {
    var f = terrain::Field {};
    let g = terrain::Grid { 18,9,float3_0,float2 { 0.5,2 } };
    assert(terrain::build(f,g) == "");
    var mask: f32[>..] = [];
    for &h,i in f.heights {
        h = (17-i%18)*0.3;
        mask.push(if i%18 == 5 { 1 } else { 0 });
    }
    var samples: erosion::Sample[>..] = [];
    let p = erosion::Model { steps: 24, rain: 0.003, flow: 1, settling: 0.32 };
    let r,err = erosion::solve(f,samples,p,mask,4);
    assert(err == "" && r.eroded > 0 && r.deposited > 0 && r.sediment_lost > 0 && r.suspended > 0);
    assert(r.exchanged > 0);
    mass(r);
    var total: f64 = 0;
    for s,i in samples {
        let start: f32 = (17-i%18)*0.3;
        total += (f.heights[i] as f64)-start;
        if i%18 != 17 { assert(s.direction == float2 { 1,0 }); }
        if mask[i] == 1 { assert(f.heights[i] == start && s.eroded == 0 && s.deposited == 0); }
    }
    assert(abs(total+r.suspended+r.sediment_lost-r.rounding) < 1e-8);
    assert(samples[16].runoff > samples[0].runoff);
}

fn valley(f: terrain::Field&) {
    assert(terrain::build(f,terrain::Grid { 17,15 }) == "");
    // Every sample descends to the central channel and then the south outlet.
    for &h,i in f.heights { h = abs(i%17-8)*0.7+(14-i/17)*0.12; }
}

fn watershed() {
    var f = terrain::Field {};
    var other = terrain::Field {};
    valley(f);
    valley(other);
    var samples: erosion::Sample[>..] = [];
    var baseline: erosion::Sample[>..] = [];
    let p = erosion::Model { steps: 36, rain: 0.002, flow: 1, thermal_steps: 3, talus: 0.6 };
    let all,a = erosion::solve(f,baseline,p);
    let tile,b = erosion::solve(other,samples,p,[],5);
    assert(a == "" && b == "" && all.exchanged == 0 && tile.exchanged > 0);
    mass(all);
    mass(tile);
    assert(all.water_lost == tile.water_lost && all.rain == tile.rain);
    assert(all.sediment_lost == tile.sediment_lost && all.eroded == tile.eroded);
    let outlet = 14*17+8;
    assert(all.water_lost > 0 && abs(samples[outlet].runoff-all.water_lost) < 1e-10);
    for s,i in baseline {
        assert(samples[i] == s && f.heights[i] == other.heights[i]);
        if i != outlet { assert(s.runoff < samples[outlet].runoff); }
    }
    valley(other);
    let r,c = erosion::solve(other,samples,p,[],1);
    assert(c == "" && r.exchanged >= tile.exchanged);
    for s,i in baseline { assert(samples[i] == s && f.heights[i] == other.heights[i]); }
}

fn thermal() {
    var f = terrain::Field {};
    assert(terrain::build(f,terrain::Grid { 5,5 }) == "");
    f.heights[12] = 4;
    var samples: erosion::Sample[>..] = [];
    var mask: f32[>..] = [];
    mask.resize(25,0);
    mask[7] = 1;
    let p = erosion::Model { steps: 0, thermal_steps: 14, talus: 0.5 };
    let r,err = erosion::solve(f,samples,p,mask,2);
    assert(err == "" && r.rain == 0 && r.eroded > 0 && r.suspended == 0);
    assert(f.heights[7] == 0 && f.heights[12] < 4 && f.heights[12] > 0);
    mass(r);
    var sum: f64 = 0;
    for h in f.heights { sum += h; }
    assert(abs(sum-r.rounding-4) < 1e-9);
    mask[12] = 1;
    let peak = f.heights[12];
    let again,b = erosion::solve(f,samples,p,mask);
    assert(b == "" && f.heights[12] == peak);
}

fn elevation_rounding() {
    // At large elevations the bed can lose a small flux even in float64.
    var f = terrain::Field {};
    assert(terrain::build(f,terrain::Grid { 3,3,v(0,1.0e15,0) }) == "");
    f.heights[4] = 2.0e15;
    var samples: erosion::Sample[>..] = [];
    let r,err = erosion::solve(f,samples,erosion::Model { steps: 1 });
    assert(err == "" && r.eroded > 0 && r.deposited == 0);
    mass(r);
    for h,i in f.heights { assert(h == (if i == 4 { 2.0e15 as f32 } else { 1.0e15 as f32 })); }
    assert(abs(r.rounding-r.eroded) < 1e-10);
}

fn main() {
    level();
    incline();
    watershed();
    thermal();
    elevation_rounding();
}
