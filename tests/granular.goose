import shot from "../src";
import tread from "../studies";
import os;
import binary;

fn limits() {
    var p = granular::Plan {};
    var c = granular::Settings {};
    var s = granular::State {};
    let cost = granular::layout(p,c);
    assert(cost.status == granular::Status.Ok && cost.cells == 81*81);
    c.limits.cells = cost.cells-1;
    assert(granular::solve(s,p,c,0).status == granular::Status.GridLimit);
    c.limits.cells++;
    c.limits.bytes = cost.bytes-1;
    assert(granular::solve(s,p,c,0).status == granular::Status.MemoryLimit && !s.ready);
    c.limits.bytes++;
    assert(granular::solve(s,p,c,0).status == granular::Status.Ok);
    c.limits = granular::Limits {};
    assert(granular::solve(s,p,c,-1).status == granular::Status.BadSettings);
    assert(granular::solve(s,p,c,1e8).status == granular::Status.StepLimit);
    c.material.compaction = 1;
    assert(granular::layout(p,c).status == granular::Status.BadSettings);
    c.material = granular::sand();
    c.gravity = 0;
    assert(granular::layout(p,c).status == granular::Status.BadSettings);
    c.gravity = 9.81;
    p.depths.push(0.01);
    assert(granular::layout(p,c).status == granular::Status.BadSettings);
    p.depths.clear();
    p.pours.push(granular::Pour { float2_0,0.001,0.002,0,1 });
    assert(granular::layout(p,c).status == granular::Status.BadPour);
    p.pours[0].radius = 0.01;
    c.limits.steps = 10;
    assert(granular::layout(p,c).status == granular::Status.StepLimit);
    p.pours.clear();
    p.keys.push(granular::Key { 0,v(0,0.07,0) });
    assert(granular::layout(p,c).status == granular::Status.BadMotion);
    p.pads.push(granular::Pad { float2_0,float2 { 0.01,0.02 },0.011 });
    assert(granular::layout(p,c).status == granular::Status.BadMotion);
    p.pads[0].radius = 0.01;
    p.keys.push(p.keys[0]);
    assert(granular::layout(p,c).status == granular::Status.BadMotion);
    p.keys[1] = granular::Key { 1.0/120,v(0.21,0.04,0) };
    assert(granular::solve(s,p,c,0.01).status == granular::Status.StepLimit && !s.ready);
}

fn pulses() {
    // Adding the two times as f32 can leave a fraction of a grain
    // missing after an exact number of ticks.
    for start in 64 {
        for duration in 1..65 {
            let q = granular::Pour { float2_0,0.02,0.0001,start*1.0/120,duration*1.0/120 };
            assert(granular::fraction(q,start+duration,120) == 1);
        }
    }
    // Unequal spacing, a nonzero floor and a clipped kernel at a corner.
    let g = terrain::Grid { 11,7,v(1,2,3),float2 { 0.012,0.02 } };
    var c = granular::Settings { grid:g,depth:0 };
    var s = granular::State {};
    var p = granular::Plan {};
    p.pours.push(granular::Pour { float2 { 1,3 },0.035,0.0001,0.1,0.1 });
    let r = granular::solve(s,p,c,0.09999999);
    assert(r.status == granular::Status.Ok && r.tick == 11 && r.mass == 0);
    assert(granular::solve(s,p,c,0.1).mass == 0);
    let half = granular::solve(s,p,c,0.15);
    assert(half.tick == 18 && abs(half.mass-0.0775) < 1e-12);
    let full = granular::solve(s,p,c,0.2);
    assert(abs(full.mass-0.155) < 1e-12 && full.initial == 0 && full.error < 1e-12);
    assert(abs(full.raised-0.0001) < 1e-12 && full.deficit == 0);
    p.pours[0].volume = 0.0002;
    assert(abs(granular::solve(s,p,c,0.2).mass-0.31) < 1e-12);
    p.pours.clear();
    p.depths.resize(77,0);
    p.depths[38] = 0.12;
    let moving = granular::solve(s,p,c,1.0/120);
    assert(moving.flow > 0 && moving.error < 1e-12 && moving.raised > 0);
    c.gravity = 0.05;
    let slow = granular::solve(s,p,c,1.0/120);
    assert(slow.flow < moving.flow && slow.flow > 0);
    c.material.cohesion = 100;
    let fixed = granular::solve(s,p,c,1.0/120);
    assert(fixed.flow == 0 && fixed.deficit == 0);
    p.depths[38] = 0.03;
    assert(granular::solve(s,p,c,1.0/120).initial == fixed.initial*0.25);
}

fn off_tick() {
    let g = terrain::Grid { 5,5,v(-0.02,0,-0.02),float2 { 0.01,0.01 } };
    var c = granular::Settings { grid:g,depth:0.01,material:granular::snow(),hz:10 };
    var p = granular::Plan {};
    var s = granular::State {};
    p.pads.push(granular::Pad { float2_0,float2 { 0.004,0.004 } });
    p.keys.push(granular::Key { 0,v(0,0.012,0) });
    p.keys.push(granular::Key { 0.15,v(0,-0.001,0) });
    p.keys.push(granular::Key { 0.30,v(0,0.012,0) });
    assert(granular::solve(s,p,c,0.3).status == granular::Status.Blocked);
    p.keys[1].origin.y = 0.007;
    let a = granular::solve(s,p,c,0.3);
    assert(a.status == granular::Status.Ok && abs(a.depth-0.003) < 1e-8);
    // Press and lift during a single tick. Honor both the per-tick
    // budget and the fraction of a concurrent pour at each substep.
    p.keys[1].time = 0.05;
    p.keys[2].time = 0.1;
    p.pours.push(granular::Pour { float2 { -0.02,-0.02 },0.01,1e-7,0.025,0.15 });
    c.limits.substeps = 1;
    assert(granular::solve(s,p,c,0.1).status == granular::Status.StepLimit && !s.ready);
    c.limits.substeps = 2;
    let b = granular::solve(s,p,c,0.1);
    assert(b.status == granular::Status.Ok && b.steps == 2 && abs(b.depth-0.003) < 1e-8);
    assert(abs(b.poured-0.5e-7*c.material.density) < 1e-11 && b.error < 1e-12);
    let end = granular::solve(s,p,c,0.2);
    assert(end.error < 1e-12 && abs(end.poured-1e-7*c.material.density) < 1e-12);
    assert(granular::solve(s,p,c,0.1) == b);
}

fn pad_boundary() {
    let c = granular::Settings {};
    var p = granular::Plan {};
    var s = granular::State {};
    p.pads.push(granular::Pad { float2_0,float2 { 0.025,0.045 } });
    p.keys.push(granular::Key { 0,v(0,0.05,0) });
    for angle in [0.0 as f32,1.57079633,3.14159265,4.71238898] {
        p.keys[0].yaw = angle;
        assert(granular::solve(s,p,c,0).status == granular::Status.Ok);
        var touched = 0;
        for &cell,i in s.cells {
            if cell.layer >= 0 { touched++; }
            assert(cell.layer == s.cells[s.cells.len-1-i].layer);
        }
        assert(touched == 11*19);
    }
}

fn pressure() {
    let g = terrain::Grid { 3,3,v(-0.01,0.2,-0.01),float2 { 0.01,0.01 } };
    var c = granular::Settings { grid:g,depth:0.04 };
    c.material.compaction = 0;
    var s = granular::State {};
    var p = granular::Plan {};
    p.keys.push(granular::Key { 0,v(0,0.23,0) });
    p.pads.push(granular::Pad { float2_0,float2 { 0.006,0.006 },0.002 });
    let r = granular::solve(s,p,c,0);
    assert(r.status == granular::Status.Ok && r.error < 1e-12);
    assert(abs(s.cells[4].depth-0.03) < 1e-7 && r.packed == 0);
    assert(abs(r.deficit-1e-6) < 1e-11 && abs(r.deficit-r.raised) < 1e-13);
    for i in [1,3,5,7] { assert(abs(s.cells[i].depth-0.0425) < 1e-7); }
    for i in [0,2,6,8] { assert(s.cells[i].depth == c.depth); }
    // A flat platen enclosing the entire field has no escape route.
    p.pads[0].half = float2 { 0.1,0.1 };
    assert(granular::solve(s,p,c,0).status == granular::Status.Blocked);
    c.material = granular::snow();
    let crushed = granular::solve(s,p,c,0);
    assert(crushed.status == granular::Status.Ok && crushed.error < 1e-12);
    assert(crushed.raised == 0 && abs(crushed.packed-crushed.deficit) < 1e-13);
    assert(abs(granular::packing(s.cells[4])-0.25) < 1e-6);
    p.keys[0].origin.y = 0.19;
    assert(granular::solve(s,p,c,0).status == granular::Status.Blocked);
    p.keys[0].origin.y = 0.25;
    assert(granular::solve(s,p,c,0).packed == 0);
    // Compare the same compressed column after lift. With hardening
    // the packed wall supports the 1:1 grade. Without it snow slides in.
    p.pads[0].half = float2 { 0.006,0.006 };
    p.keys[0].origin.y = 0.23;
    p.keys.push(granular::Key { 0.1,v(0,0.28,0) });
    let hardened = granular::solve(s,p,c,0.3);
    c.material.hardening = 0;
    let weak = granular::solve(s,p,c,0.3);
    assert(hardened.status == granular::Status.Ok && weak.status == granular::Status.Ok);
    assert(abs(hardened.depth-0.01) < 1e-7 && weak.depth < 0.009);
    assert(abs(hardened.packed-weak.packed) < 1e-12 && weak.error < 1e-12);
}

fn maps() {
    var p = granular::Plan {};
    let c = tread::build(p,true,false);
    var s = granular::State {};
    var f = terrain::Field {};
    var m = Mesh {};
    assert(granular::surface(m,s) == granular::Status.BadSettings);
    assert(granular::solve(s,p,c,2).status == granular::Status.Ok);
    assert(granular::field(f,s,1) == granular::Status.MemoryLimit && f.heights.len == 0);
    assert(granular::field(f,s) == granular::Status.Ok && f.grid == c.grid);
    let ground,ok = terrain::sample(f,float2_0);
    assert(ok && ground.height < 0.045 && mesh_finite(ground.normal));
    assert(granular::surface(m,s,1) == granular::Status.MemoryLimit && m.positions.len == 0);
    assert(granular::surface(m,s) == granular::Status.Ok);
    let width = f.grid.columns;
    let height = f.grid.rows;
    assert(m.faces.len == 2*(width-1)*(height-1) && m.positions.len == width*height);
    for q,i in m.positions {
        assert(q.y == f.heights[i] && abs(length_sq(m.normals[i])-1) < 0.00001);
    }
    assert(granular::save("build/tread-test.exr",s,1).len > 0);
    assert(granular::save("build/tread-test.exr",s) == "");
    var bytes: u8[>..] = [];
    assert(read_file("build/tread-test.exr",bytes));
    assert(binary::u32le(bytes,0) == 20000630);
    let offsets = bytes.len-height*(16+12*width);
    // Verify every signed change, packing fraction and world height
    // using the planar B,G,R payloads in the written EXR.
    for z in height {
        let row = binary::u64le(bytes,offsets+8*z) as i64;
        assert(binary::u32le(bytes,row) == z);
        for x in width {
            let i = z*width+x;
            let data = row+8+4*x;
            assert(binary::f32_of_bits(binary::u32le(bytes,data)) == (s.cells[i].depth-c.depth) as f32);
            assert(binary::f32_of_bits(binary::u32le(bytes,data+4*width)) == granular::packing(s.cells[i]) as f32);
            assert(binary::f32_of_bits(binary::u32le(bytes,data+8*width)) == f.heights[i]);
        }
    }
}

fn trial(snow: bool, heap: bool, fine: bool) -> granular::Report {
    var p = granular::Plan {};
    let c = tread::build(p,snow,heap,fine);
    var s = granular::State {};
    var final = granular::Report {};
    var at45 = granular::Report {};
    var sample: granular::Cell[>..] = [];
    for tick in c.hz*6+1 {
        let r = granular::solve(s,p,c,tick*1.0/c.hz);
        assert(r.status == granular::Status.Ok && r.tick == tick && r.penetration < 1e-10);
        assert(r.error <= max(1.0,r.mass)*1e-10);
        assert(abs(r.raised-r.deficit+r.packed-r.poured/c.material.density) < 1e-12);
        if tick == 45 {
            at45 = r;
            sample.append(s.cells[..]);
        }
        if !heap && tick == 90 {
            assert(abs(r.depth-0.033) < 1e-7);
            for &cell in s.cells {
                assert(cell.depth >= 0 && cell.depth <= cell.ceiling+1e-10);
                assert(granular::packing(cell) <= c.material.compaction+1e-7);
            }
        }
        final = r;
    }
    assert(final.flow < 3e-9);
    if heap {
        let slope = tread::angle(s,final);
        let grade = granular::yield_grade(c.material,c.gravity);
        let rest = trig::atan2(grade,1.0)*57.295779513;
        assert(abs(slope-rest) < 1.2);
        assert(abs(final.raised-0.001) < 1e-12 && final.deficit == 0 && final.packed == 0);
        print("heap ",c.grid.columns," snow ",snow," slope ",slope," deg, flow mL ",1e6*final.flow);
    } else {
        assert(final.depth > 0.03 && final.raised > 0 && final.packed > 0);
        print("boot ",c.grid.columns," snow ",snow," deficit mL ",1e6*final.deficit," rim mL ",1e6*final.raised);
    }
    var end: granular::Cell[>..] = [];
    end.append(s.cells[..]);
    assert(granular::solve(s,p,c,0.375) == at45 && s.cells == sample);
    assert(granular::solve(s,p,c,6) == final && s.cells == end);
    final
}

fn main() {
    limits();
    pulses();
    off_tick();
    pad_boundary();
    pressure();
    maps();
    for fine in [false,true] {
        let sand = trial(false,true,fine);
        let snow = trial(true,true,fine);
        assert(snow.rise > sand.rise+0.006);
        let loose = trial(false,false,fine);
        let packed = trial(true,false,fine);
        assert(packed.deficit > 1.5*loose.deficit && packed.packed > 12*loose.packed);
        assert(loose.raised > 7*packed.raised && loose.rise > packed.rise+0.005);
    }
}
