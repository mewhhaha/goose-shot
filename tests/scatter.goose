import shot from "../src";

fn rock_prototype(s: Scene&, seed: u32) -> scatter::Prototype {
    var m = Mesh {};
    var info = rock::Info {};
    let p = rock::Profile { seed: seed, size: v(0.35,0.2,0.34), levels: 1 };
    assert(rock::build(m,info,p) == "");
    return scatter::Prototype { add_mesh(s,m),add_material(s,Material {}) };
}

fn field(surface: Mesh&, mask: f32[>..]&) {
    var grid = terrain::Field {};
    assert(terrain::build(grid,terrain::Grid { 17,17,v(-2,0,-2),float2 { 0.25,0.25 } }) == "");
    assert(terrain::tile(surface,grid,0,0,17,17) == "");
    for pt in surface.positions { mask.push(if abs(pt.x) <= 0.5 { 0 } else { 1 }); }
}

fn batch(s: Scene&, xf: Transform) -> scatter::Report {
    var m = Mesh {};
    var density: f32[>..] = [];
    field(m,density);
    instance(s,add_mesh(s,m),xf,Material {});
    let choices = [rock_prototype(s,3),rock_prototype(s,8)];
    let plan = scatter::Plan { seed: 890, count: 100, spacing: 0.39, min_slope: 15,
                               max_slope: 25, min_scale: 0.4, max_scale: 1.25 };
    let report,err = scatter::place(s,m,xf,choices,plan,density);
    assert(err == "" && report.placed == 100 && report.first_instance == 1);
    assert(report.attempts == report.placed+report.rejected_spacing && report.rejected_spacing > 0);
    assert(report.unique_meshes == 2 && report.unique_triangles == 64);
    assert(abs(report.weighted_area-27.5) < 0.0001);
    return report;
}

fn check_area() {
    // Equally sized local faces have a 1:4 area ratio in world space.
    var s = Scene {};
    var m = Mesh {};
    rectangle(m,v(-2,0,0),v(1,0,0),v(0,0,-1));
    rectangle(m,v(2,0,0),v(0,1,0),v(0,0,1));
    let choices = [rock_prototype(s,6)];
    let xf = Transform { scale: v(-1,4,1) };
    let p = scatter::Plan { count: 4000, tilt: 12, seed: 43 };
    let stats,err = scatter::place(s,m,xf,choices,p);
    assert(err == "" && stats.placed == 4000 && stats.weighted_area == 5);
    var wall = 0;
    for obj in s.instances {
        let q = obj.transform;
        var axis = v(0,1,0);
        if q.translation.x < 0 { wall += 1; axis = v(-1,0,0); }
        assert(dot(rotate(q.rotation,v(0,1,0)),axis) > 0.978);
    }
    assert(wall > 3020 && wall < 3380);
    let flat,ok = scatter::place(s,m,xf,choices,scatter::Plan { max_slope: 0, max_spin: 0 });
    assert(ok == "" && flat.weighted_area == 1);
    for obj in s.instances[flat.first_instance..] {
        assert(obj.transform.translation.x > 0 && obj.transform.rotation == floatq_identity);
    }
    let none,e = scatter::place(s,m,xf,choices,scatter::Plan { min_slope: 15, max_slope: 35 });
    assert(e == "" && none.attempts == 0 && none.placed == 0);
}

fn check_limits() {
    var s = Scene {};
    var m = Mesh {};
    plane(m,2,2);
    let choices = [rock_prototype(s,1)];
    let p = scatter::Plan { count: 50, spacing: 100, max_attempts: 17 };
    let stats,err = scatter::place(s,m,Transform {},choices,p);
    assert(err == "" && stats.placed == 1 && stats.attempts == 17 && stats.rejected_spacing == 16);
    let empty,skipped = scatter::place(s,m,Transform {},choices,p,[0,0,0,0]);
    assert(skipped == "" && empty.placed == 0 && empty.attempts == 0);
    let short,a = scatter::place(s,m,Transform {},choices,p,[1,1]);
    let invalid,b = scatter::place(s,m,Transform {},choices,p,[1,2,0,0]);
    let missing,c = scatter::place(s,m,Transform {},[scatter::Prototype { 8,0 }],p);
    let singular,d = scatter::place(s,m,Transform { scale: v(1,0,1) },choices,p);
    assert(a != "" && b != "" && c != "" && d != "" && s.instances.len == 1);
    let bad,e = scatter::place(s,m,Transform {},choices,scatter::Plan { spacing: -1 });
    m.faces[0].x = -1;
    let broken,f = scatter::place(s,m,Transform {},choices,p);
    assert(e != "" && f != "" && s.instances.len == 1);
}

fn check_world_precision() {
    var s = Scene {};
    var m = Mesh {};
    plane(m,2,2);
    let choices = [rock_prototype(s,1)];
    let quiet = scatter::Plan { count: 1000 };
    // All points on a flat elevated tile have exactly the same height.
    let level = at(v(0,100000,0));
    let stats,err = scatter::place(s,m,level,choices,quiet);
    assert(err == "" && stats.placed == 1000 && stats.weighted_area == 4);
    for obj in s.instances { assert(obj.transform.translation.y == level.translation.y); }
    // Squaring a float32 cross product can overflow or underflow even
    // when the transformed coordinates and actual areas are finite.
    let p = scatter::Plan { count: 1 };
    for k in [1.0e-12,1.0e10] {
        let xf = Transform { scale: float3_1*(k as f32) };
        let report,issue = scatter::place(s,m,xf,choices,p);
        assert(issue == "" && report.placed == 1);
        assert(abs(report.weighted_area/(4*k*k)-1.0) < 1e-5);
    }
}

fn main() {
    check_area();
    check_limits();
    check_world_precision();
    let xf = Transform { translation: v(3,1,-1), rotation: spin(v(1,0,0),0.35), scale: v(2,0.6,1.25) };
    var s = Scene {};
    let report = batch(s,xf);
    let up = rotate(xf.rotation,v(0,1,0));
    for obj,i in s.instances[1..] {
        let t = obj.transform;
        assert(abs(t.translation.x-3) > 1);
        assert(abs(dot(t.translation-xf.translation,up)) < 0.00001);
        assert(t.scale.x >= 0.4 && t.scale.x <= 1.25 && t.scale.y == t.scale.x);
        assert(length(rotate(t.rotation,v(0,1,0))-up) < 0.00001);
        for prev in s.instances[1..i+1] {
            assert(length(prev.transform.translation-t.translation) >= 0.39);
        }
    }
    // Repeat the independent build in each fork, checking every transform.
    let reference = s.instances[..];
    workers(3) { lane,total =>
        var copy = Scene {};
        assert(batch(copy,xf) == report);
        for obj,i in copy.instances { assert(obj == reference[i]); }
    };
    assert(save_scene(s,"build/tests/scatter.glb") == "");
    var read = Scene {};
    assert(load_scene(read,"build/tests/scatter.glb") == "");
    assert(read.instances.len == 101 && read.meshes.len == 3 && read.faces.len == s.faces.len);
    for obj,i in read.instances {
        let mesh = read.meshes[obj.mesh];
        let source = s.meshes[s.instances[i].mesh];
        assert(mesh.vertex_count == source.vertex_count);
        for k in mesh.vertex_count {
            assert(read.positions[mesh.first_vertex+k] == s.positions[source.first_vertex+k]);
        }
        assert(length(obj.transform.translation-s.instances[i].transform.translation) < 0.00001);
    }
}
