import shot from "../src";
import retopo_head from "../bench";

fn walls() {
    var m = Mesh {};
    panel(m);
    // Opposite side of a thin lip, closer to the first anchor than the
    // compatible front panel. Never tunnel through that nearer wall.
    rectangle(m,v(0,0,0.045),v(-1,0,0),v(0,1,0));
    var w = World {};
    var tree = Tree {};
    assert(retopo::reference(w,tree,m) == "");
    let n = v(0,0,1);
    let far = retopo::Anchor { v(0,0,0.056),n };
    let _,bad = retopo::snap(w,tree,far);
    assert(bad != "");
    let near = retopo::Anchor { v(0,0,0.011),n };
    let pin,ok = retopo::snap(w,tree,near);
    assert(ok == "" && pin.p == float3_0 && pin.normal == n);
    let _,miss = retopo::snap(w,tree,near,retopo::Limits { inward: 0.001,outward: 0 });
    assert(miss != "");
    let glancing = retopo::Anchor { v(0,0,0.011),v(1,0,0.3) };
    let _,tilt = retopo::snap(w,tree,glancing,retopo::Limits { min_cos: 0.5 });
    assert(tilt != "");
    m.faces.push(int3 { 0,1,1 });
    assert(retopo::reference(w,tree,m) != "");
    let _,failed = retopo::snap(w,tree,near);
    assert(failed == "missing retopology reference");
}

fn precision() {
    var w = World {};
    var tree = Tree {};
    var mesh = Mesh {};
    let origin = v(1000000,0,0);
    rectangle(mesh,origin,v(1,0,0),v(0,1,0));
    assert(retopo::reference(w,tree,mesh) == "");
    var guide = retopo::Guide {};
    let n = v(0,0,1);
    let path = [retopo::Anchor { origin+v(-0.4,0,0),n },retopo::Anchor { origin+v(0.4,0,0),n }];
    assert(retopo::draw(guide,w,tree,path,4) == "");
    assert(retopo::draw(guide,w,tree,path,40) != "" && guide.samples.len == 4);
    var m = cage::Model {};
    assert(retopo::check_rail(m,w,guide,[]));
    guide.samples[0].p.z += 0.3;
    assert(!retopo::check_rail(m,w,guide,[]));

    // Moving corner 1 beyond the rest diagonal makes this quad concave.
    // Retessellation could hide the inversion of the fixed game triangle.
    for p in [v(0,0,0),v(1,0,0),v(1,1,0),v(0,1,0)] { cage::point(m,p); }
    cage::quad(m,0,1,2,3);
    assert(cage::seal(m) == "");
    var pose = cage::Model {};
    let flipped = retopo::Move { 1,v(-0.75,0.75,0) };
    assert(retopo::pose(pose,m,[flipped]) == "retopology pose flips a rest triangle");
    assert(pose.points.len == 0);
}

fn main() {
    var m = Mesh {};
    panel(m);
    var w = World {};
    var tree = Tree {};
    assert(retopo::reference(w,tree,m) == "");
    var top = retopo::Guide {};
    var bottom = retopo::Guide {};
    let n = v(0,0,1);
    let path = [retopo::Anchor { v(-0.4,0.3,0.1),n },retopo::Anchor { v(-0.36,0.3,0.12),n },
                retopo::Anchor { v(0.4,0.3,0.1),n }];
    assert(retopo::draw(top,w,tree,path,8) == "");
    assert(retopo::draw(top,w,tree,path,1) != "" && top.samples.len == 8);
    assert(retopo::draw(top,w,tree,[path[0],path[0]],7) != "" && top.samples.len == 8);
    for pin,i in top.samples { assert(abs(pin.p.x+0.4-i*0.8/7) < 1e-6 && abs(pin.p.z) < 1e-6); }
    assert(retopo::draw(bottom,w,tree,[retopo::Anchor { v(-0.4,-0.3,0.1),n },retopo::Anchor { v(0.4,-0.3,0.1),n }],8) == "");
    var cage0 = cage::Model {};
    var band = retopo::Band {};
    assert(retopo::strip(cage0,band,w,tree,top,bottom,3) == "");
    assert(band.faces.len == 21 && band.points.len == 32 && !band.closed);
    var wrong = retopo::Guide {};
    for i in 8 { wrong.samples.push(bottom.samples[7-i]); }
    assert(retopo::strip(cage0,band,w,tree,top,wrong,3) != "" && cage0.faces.len == 21);
    assert(retopo::strip(cage0,band,w,tree,top,bottom,3,retopo::Limits {},[1,2]) != "");
    cage0.points[9].x += 0.035;
    cage0.points[11].x += 0.04;
    assert(cage::seal(cage0) == "");
    var before = cage::Model {};
    cage::copy(before,cage0);
    var r = retopo::Report {};
    assert(retopo::relax(cage0,r,w,tree,retopo::Relax {},[cage::Pair { 9,10 }],[19]) == "");
    assert(r.openings == 1 && r.max_deviation < 1e-6 && r.locked == 23);
    for id in [0,9,10,19,31] { assert(cage0.points[id] == before.points[id]); }
    assert(abs(cage0.points[11].x-top.samples[3].p.x) < 0.025);
    assert(retopo::relax(cage0,r,w,tree,retopo::Relax {},[cage::Pair { 1,31 }]) != "");
    var mirrored: retopo::Move[>..] = [];
    for p,i in cage0.points { mirrored.push(retopo::Move { i,v(-2*p.x,0,0) }); }
    var pose = cage::Model {};
    assert(retopo::pose(pose,cage0,mirrored) != "" && pose.points.len == 0);
    let bad = retopo::Move { 3,v(0,0,0) };
    assert(retopo::pose(pose,cage0,[bad,bad]) != "");
    cage::quad(cage0,0,1,9,8);
    assert(retopo::measure(r,cage0,w,tree) != "" && r.nonmanifold_edges == 2);
    walls();
    precision();
    puppet_test();
}

fn gap(before: const cage::Model&, after: const cage::Model&, band: const retopo::Band&, ratio: f32) {
    for i in 1..band.count/2 {
        let a = band.points[i];
        let b = band.points[band.count-i];
        let d0 = before.points[a].y-before.points[b].y;
        let d1 = after.points[a].y-after.points[b].y;
        assert(a != b && d0 > 0 && d1 > 0 && abs(d1-ratio*d0) < 1e-6);
    }
}

fn puppet_test() {
    var high = Mesh {};
    puppet::sculpt(high);
    var original = Mesh {};
    asset::copy_part(original,high,asset::whole_mesh(high));
    var w = World {};
    var tree = Tree {};
    assert(retopo::reference(w,tree,high) == "");
    var m = cage::Model {};
    var left = retopo::Band {};
    var right = retopo::Band {};
    var mouth = retopo::Band {};
    var seams: cage::Pair[>..] = [];
    puppet::build(m,left,right,mouth,seams,w,tree);
    var rest = cage::Model {};
    cage::copy(rest,m);
    var report = retopo::Report {};
    let issue = retopo::relax(m,report,w,tree,retopo::Relax { iterations: 3,strength: 0.36 },seams);
    assert(issue == "" && report.openings == 3 && report.boundary_edges == 68);
    assert(report.nonmanifold_edges == 0 && report.inconsistent_edges == 0);
    assert(report.max_vertex < 1e-6 && report.max_deviation < 0.013 && report.rms_deviation < 0.002);
    assert(m.faces.len == 2516 && report.locked == 304);
    for f in m.faces { assert(f.count == 4); }
    for e in seams { assert(m.points[e.a] == rest.points[e.a] && m.points[e.b] == rest.points[e.b]); }
    print("Quad ",m.faces.len," holes ",report.openings," peak ",report.max_deviation," avg ",report.rms_deviation);
    var moves: retopo::Move[>..] = [];
    puppet::expression(moves,m,left,-0.89);
    puppet::expression(moves,m,right,-0.89);
    puppet::expression(moves,m,mouth,0.84);
    var pose = cage::Model {};
    let status = retopo::pose(pose,m,moves);
    assert(status == "" && pose.corners == m.corners && pose.faces == m.faces && pose.edges == m.edges);
    assert(pose.triangles == m.triangles);
    gap(m,pose,left,0.11);
    gap(m,pose,right,0.11);
    gap(m,pose,mouth,1.84);
    var ids: i64[>..] = [];
    let path = "build/tests/puppet.glb";
    puppet::game(path,ids,high,m,seams,left,right,mouth);
    var s = Scene {};
    assert(load_scene_at(s,path,0,0.6) == "");
    let mesh = s.meshes[s.instances[0].mesh];
    assert(mesh.has_uv1 && mesh.vertex_count == ids.len);
    for id,i in ids { assert(length(s.positions[mesh.first_vertex+i]-pose.points[id]) < 0.00001); }
    assert(s.materials[s.instances[0].material].uv_sets.normal == 1);
    assert(load_scene_at(s,path,0,0) == "");
    let base = s.meshes[s.instances[0].mesh].first_vertex;
    for id,i in ids { assert(length(s.positions[base+i]-m.points[id]) < 0.00001); }
    assert(high.positions == original.positions && high.faces == original.faces &&
           high.normals == original.normals && high.uvs == original.uvs);
}
