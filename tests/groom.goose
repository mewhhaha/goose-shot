import groom from "../src";

fn close(a: float3, b: float3) { assert(distance(a,b) < 0.00002); }

fn lengths(s: const groom::State&) {
    for g in s.guides {
        for j in 1..g.count {
            let k = g.first+j;
            let len = distance(s.knots[k].point,s.knots[k-1].point);
            assert(is_finite(len) && abs(len-s.knots[k].span) < 0.000003);
        }
    }
}

fn check_sampling() {
    var scalp = Mesh {};
    scalp.positions.append([v(0,0,0),v(1,0,0),v(0,0,-1), v(3,0,0),v(5,0,0),v(3,0,-2)]);
    scalp.faces.append([int3 { 0,0,0 }, int3 { 0,1,2 }, int3 { 3,4,5 }]);
    var s = groom::State {};
    var b = groom::Brush { count: 2048, segments: 2, length: 0.5, variation: 0, splay: 0 };
    assert(groom::scatter(s,scalp,b));
    assert(s.guides.len == b.count && s.knots.len == 3*b.count);
    var small = 0;
    for i in b.count {
        let p = groom::point(s,i,0);
        if p.x < 1 { small++; }
        close(groom::point(s,i,2),p+v(0,0.5,0));
    }
    // The small triangle has one quarter of the other triangle's area.
    assert(small > 330 && small < 490);
    let density = [1.0 as f32,0,0,0,0,0];
    assert(groom::scatter(s,scalp,b,density));
    var mean = float3_0;
    for i in b.count {
        let p = groom::point(s,i,0);
        assert(p.x >= 0.0 && p.z <= 0.0 && p.x-p.z <= 1.00001);
        mean += p;
    }
    // A linear mask concentrated on vertex zero has centroid (1/4,1/4).
    assert(distance(mean/b.count,v(0.25,0,-0.25)) < 0.025);
    let saved = groom::point(s,7,0);
    b.count = 8;
    assert(groom::scatter(s,scalp,b,density));
    close(groom::point(s,7,0),saved);
    // Interpolate the cut length by barycentric weight, then project
    // the local comb onto the tangent plane.
    let short = groom::Stroke { v(1,4,0),0.5 };
    let long = groom::Stroke { v(1,4,0),1.5 };
    assert(groom::scatter(s,scalp,b,density,[short,long,short,short,short,short]));
    close(groom::point(s,7,0),saved);
    let sum = s.knots[22].span+s.knots[23].span;
    assert(abs(sum-0.5*(0.5+saved.x)) < 1e-5);
    assert(groom::point(s,7,2).x > saved.x);
    assert(!groom::scatter(s,scalp,b,density,[short]));
    b.seed += 1;
    assert(groom::scatter(s,scalp,b,density));
    assert(distance(groom::point(s,7,0),saved) > 0.01);
    assert(!groom::scatter(s,scalp,b,[0.0 as f32; 6]));
    assert(!groom::scatter(s,scalp,b,[1.0 as f32]));
    scalp.faces.push(int3 { 0,1,8 });
    assert(!groom::scatter(s,scalp,b));
    groom::clear(s);
    assert(s.knots.len == 0 && s.guides.len == 0 && s.tick == 0);
}

fn check_dynamics() {
    let curve = [v(0.5,0,0),v(0.5,0.15,0),v(0.54,0.29,0),v(0.61,0.4,-0.04),v(0.69,0.45,-0.05)];
    var s = groom::State {};
    assert(!groom::guide(s,[curve[0]],7));
    assert(!groom::guide(s,[curve[0],curve[0]],7));
    assert(groom::guide(s,curve,7));
    let calm = groom::Dynamics { physics: sim::Physics { gravity: float3_0, drag: 8 } };
    assert(groom::solve(s,calm,2.0));
    for q,i in curve { close(groom::point(s,0,i),q); }
    let wind = groom::Dynamics {
        physics: sim::Physics { gravity: v(0,-2,0), wind: v(2,0,0), hz: 60, drag: 5 },
        gust: v(0,0,2), wave: v(0.5,0,0), gust_hz: 0.8, sway: v(0.1,0,0),
        root_hz: 7, bend_hz: 4
    };
    assert(groom::solve(s,wind,0.25));
    close(groom::point(s,0,0),curve[0]+v(0.1,0,0));
    lengths(s);
    let time: f32 = 1.274;
    assert(groom::solve(s,wind,time));
    let tip = groom::point(s,0,4);
    assert(distance(tip,curve[4]) > 0.06);
    lengths(s);
    var other = groom::State {};
    assert(groom::guide(other,curve,7) && groom::solve(other,wind,time));
    assert(other.knots == s.knots);
    assert(groom::solve(s,wind,4.0));
    lengths(s);
    assert(groom::solve(s,wind,time));
    assert(other.knots == s.knots);
    assert(groom::solve(s,wind,-2.0));
    for q,i in curve { close(groom::point(s,0,i),q); }
    var bad = wind;
    bad.physics.hz = 0;
    assert(!groom::solve(s,bad,0.1));
    bad = wind;
    bad.bend_hz = -1;
    assert(!groom::solve(s,bad,0.1));
}

fn check_contacts() {
    var s = groom::State {};
    let start = v(0,0.25,0);
    assert(groom::guide(s,[start,v(0.35,0.25,0),v(0.7,0.25,0)],1));
    let floor = groom::Dynamics {
        physics: sim::Physics { gravity: v(0,-25,0), drag: 4, ground: true },
        bend_hz: 0, root_hz: 0, radius: 0.02 };
    assert(groom::solve(s,floor,1.51));
    lengths(s);
    close(groom::point(s,0,0),start);
    assert(abs(groom::point(s,0,2).y-0.02) < 1e-5);
    // Exercise both the tangent and endpoint cases of the sphere constraint.
    let center = v(0.5,0,0);
    let sphere = groom::Dynamics { physics: sim::Physics {
        gravity: float3_0, drag: 3, spheres: [sim::Sphere { center,0.19 }]
    }, radius: 0.01 };
    for span in [1.0 as f32,0.4] {
        groom::clear(s);
        assert(groom::guide(s,[float3_0,v(span,0,0)],3));
        assert(groom::solve(s,sphere,1.0/120.0));
        lengths(s);
        let edge = groom::point(s,0,1);
        let closest = edge*clamp(dot(center,edge)/length_sq(edge),0.0,1.0);
        assert(abs(distance(center,closest)-0.2) < 1e-5);
    }
}

fn check_fibres() {
    var s = groom::State {};
    assert(groom::guide(s,[float3_0,v(0,0.2,0),v(0,0.6,0)],11));
    var mesh = Mesh {};
    panel(mesh);
    let saved = mesh.positions[0];
    let tube = groom::Style { children: 1, sides: 5, tip: 0.2, radius: 0.01 };
    assert(groom::fibres(mesh,s,tube));
    assert(mesh.positions.len == 4+18 && mesh.faces.len == 2+20);
    assert(mesh.positions[0] == saved && mesh.positions[4] == mesh.positions[9]);
    assert(mesh.uvs[4] == float2_0 && mesh.uvs[21] == float2_1);
    assert(abs(mesh.uvs[10].y-1.0/3.0) < 1e-6);
    assert(abs(length(mesh.positions[4])-0.01) < 1e-6);
    assert(abs(distance(mesh.positions[16],v(0,0.6,0))-0.002) < 1e-6);
    var tuft = Mesh {};
    let style = groom::Style { children: 5, sides: 4, tip: 0.0, radius: 0.01,
        spread: 0.09, clump: 1, frizz: 0, trim: 0, dye: true };
    assert(groom::fibres(tuft,s,style));
    assert(tuft.positions.len == 5*9 && tuft.faces.len == 5*12);
    for f in tuft.faces {
        let a = tuft.positions[f.x];
        let n = cross(tuft.positions[f.y]-a,tuft.positions[f.z]-a);
        assert(dot(n,tuft.normals[f.x]) > 0.0);
    }
    for i in 5 {
        for j in 9 {
            assert(abs(length_sq(tuft.normals[9*i+j])-1.0) < 1e-5);
            assert(tuft.uvs[9*i+j].x == tuft.uvs[9*i].x);
        }
        close(tuft.positions[9*i+8], v(0,0.6,0));
    }
    assert(tuft.uvs[0].x != tuft.uvs[9].x);
    var copy = Mesh {};
    assert(groom::fibres(copy,s,style));
    assert(copy.positions == tuft.positions && copy.uvs == tuft.uvs);
    assert(!groom::fibres(copy,s,groom::Style { children: 0 }));
    assert(!groom::fibres(copy,s,groom::Style { sides: 2 }));
    assert(copy.positions.len == tuft.positions.len);
}

fn main() {
    check_sampling();
    check_dynamics();
    check_contacts();
    check_fibres();
    print("groom tests passed");
}
