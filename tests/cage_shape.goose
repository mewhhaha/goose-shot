import shot from "../src";
import paw_form from "../bench";

fn regions() {
    var m = cage::Model {};
    assert(cage::from_obj(m,"v 0 0 0\nv 1 0 0\nv 2 0 0\nv 0 1 0\nv 1 1 0\nv 2 1 0\nf 1 2 5 4\nf 2 3 6 5") == "");
    m.has_uv1 = true;
    for &c in m.corners { c.uv1 = float2 { c.vertex*0.1,0.2 }; }
    var selected: i64[>..] = [];
    assert(cage::region(selected,m,0) == "" && selected == [0,1]);
    m.faces[1].material = 1;
    assert(cage::region(selected,m,0) == "" && selected == [0]);
    assert(cage::region(selected,m,0,10,false) == "" && selected == [0,1]);
    var before = cage::Model {};
    cage::copy(before,m);
    var result = cage::Extrusion {};
    assert(cage::extrude(m,result,selected,cage::Pull { distance: 0.4,inset: 0.11,wall_material: 2 }) == "");
    assert(result.caps == selected && result.walls.len == 6 && result.points.len == 6);
    assert(m.faces.len == 8 && m.points.len == 12);
    assert(length(m.points[result.points[0]]-v(0.11,0.11,0.4)) < 0.00001);
    assert(length(m.points[result.points[1]]-v(1,0.11,0.4)) < 0.00001);
    assert(m.corners[0].uv1 == before.corners[0].uv1);
    assert(m.faces[0].material == 0 && m.faces[1].material == 1);
    assert(cage::region(selected,m,0,15,false) == "" && selected.len == 2);
    for id in result.walls {
        assert(m.faces[id].material == 2);
        let start = m.faces[id].first;
        assert(m.corners[start].uv.x < m.corners[start+1].uv.x);
    }
    var grown = cage::Extrusion {};
    assert(cage::extrude(m,grown,result.caps,cage::Pull { distance: 0.2,direction: v(0,0,3) }) == "");
    assert(grown.caps == result.caps && grown.walls.len == 6);
    var second = cage::Model {};
    cage::copy(second,m);
    assert(cage::extrude(m,grown,[0,0],cage::Pull { distance: 1 }) != "");
    assert(cage::extrude(m,grown,[0,2],cage::Pull { distance: 1 }) != "");
    assert(cage::extrude(m,grown,[0],cage::Pull { inset: 3 }) != "");
    assert(second.points == m.points && second.faces == m.faces && second.corners == m.corners);
    assert(grown.caps == result.caps && grown.walls.len == 6);
    assert(cage::extrude(before,grown,[0,1],cage::Pull { inset: 0.15 }) == "");
    assert(abs(before.points[grown.points[0]].x-0.15) < 0.00001);
}

fn brushes() {
    var m = cage::Model {};
    assert(cage::from_obj(m,"v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nf 1 2 3 4") == "");
    var weights: f32[>..] = [];
    let first = m.points[0];
    assert(cage::proportional(m,[0],cage::Brush { move: v(1,0,0) }) != "");
    assert(m.points[0] == first && m.ready);
    for curve in [cage::Falloff.Smooth,cage::Falloff.Sharp,cage::Falloff.Linear,cage::Falloff.Sphere,cage::Falloff.Constant] {
        assert(cage::influence(weights,m,[0],cage::Brush { radius: 2,falloff: curve }) == "");
        assert(weights[0] == 1 && weights[1] > 0 && weights[1] == weights[3] && weights[2] == 0);
        if curve == cage::Falloff.Sharp { assert(weights[1] == 0.25); }
        if curve == cage::Falloff.Linear { assert(weights[1] == 0.5); }
    }
    assert(cage::influence(weights,m,[0],cage::Brush { radius: 2,connected: false }) == "");
    assert(weights[2] > 0);
    assert(cage::proportional(m,[1,2],cage::Brush { scale: v(2,1,1) }) == "");
    assert(m.points[1] == v(2,0,0));
    let turn = cage::Brush { pivot: v(1,0,0),axis: v(0,0,1),angle: 1.57079633 };
    assert(cage::proportional(m,[0,1,2,3],turn) == "");
    assert(length(m.points[1]-v(1,1,0)) < 0.00001);
    assert(cage::proportional(m,[0],cage::Brush { radius: -1 }) != "");
    assert(cage::proportional(m,[99],cage::Brush {}) != "");
    var thin = cage::Model {};
    assert(cage::from_obj(thin,"v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nf 1 2 3 4") == "");
    thin.corners[1].normal = v(1,0,1);
    assert(cage::proportional(thin,[1,2],cage::Brush { scale:v(1e-21,1,1) }) == "");
    assert(thin.points[1].x > 0 && thin.points[1].x < 2e-21 && thin.corners[1].normal.x > 0.999);
    let move = cage::Brush { pivot:rgb(100000000),move:v(0,0,1) };
    assert(cage::proportional(thin,[0,1,2,3],move) == "");
    assert(thin.points[1].x > 0 && thin.points[1].z == 1);
    var hands = cage::Model {};
    for x in [0.0 as f32,0.64] {
        assert(cage::tube(hands,[cage::Section { v(x,0,0),0.3 },cage::Section { v(x,1,0),0.3 }]) == "");
    }
    let near = 12;
    let other = 42;
    let keep = hands.points[other];
    assert(length(keep-hands.points[near]) < 0.05);
    assert(cage::influence(weights,hands,[near],cage::Brush { radius: 0.42,connected: false }) == "");
    assert(weights[other] > 0.95);
    let pull = cage::Brush { radius: 0.42,move: v(0,0.15,0) };
    assert(cage::proportional(hands,[near],pull) == "");
    assert(hands.points[near].y > 1.14 && hands.points[near+1].y > 1.02);
    assert(hands.points[other] == keep && hands.points[0].y == 0);
}

fn reflected() {
    var m = cage::Model {};
    assert(cage::from_obj(m,"v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nvn 0 0 1\nf 1//1 2//1 3//1 4//1") == "");
    m.has_uv1 = true;
    m.corners[1].uv1 = float2 { 0.8,0.3 };
    var map = cage::Remap {};
    let plane = cage::Mirror { origin: v(0,0,-1),normal: v(1,0,1),weld: false };
    assert(cage::mirror(m,map,plane) == "");
    assert(m.points.len == 8 && m.faces.len == 2 && map.faces[0] == 1);
    assert(length(m.points[map.points[1]]-v(-1,0,-2)) < 0.00001);
    assert(m.corners[6].uv1 == m.corners[1].uv1);
    assert(length(m.corners[6].normal-v(-1,0,0)) < 0.00001);
    assert(dot(asset::obj_unit(m.areas[1]),m.corners[6].normal) > 0.9999);
    var backup = cage::Model {};
    cage::copy(backup,m);
    assert(cage::mirror(m,map,cage::Mirror { tolerance: 10 }) != "");
    assert(cage::mirror(m,map,cage::Mirror { normal: float3_0 }) != "");
    assert(m.points == backup.points && m.corners == backup.corners && map.faces.len == 1);
}

fn replay() {
    var a = cage::Model {};
    var b = cage::Model {};
    paw::build(a,paw::Settings { 0.32,0.47 });
    paw::build(b,paw::Settings { 0.76,1.18 });
    assert(a.faces == b.faces && a.edges == b.edges && a.points != b.points);
    for c,i in a.corners { assert(c.vertex == b.corners[i].vertex); }
    assert(a.faces[4].material == 2 && a.faces[12].material == 2);
    var center = 0;
    for e in b.edges {
        assert(e.second >= 0);
        if b.points[e.a].x == 0 && b.points[e.b].x == 0 { center++; }
    }
    assert(center == 4);
    for p in b.points {
        var found = false;
        for q in b.points {
            if q == v(-p.x,p.y,p.z) { found = true; break; }
        }
        assert(found);
    }
    var mesh = Mesh {};
    var src = cage::RenderMap {};
    assert(cage::triangulate(mesh,src,b) == "" && mesh.uvs1.len == mesh.positions.len);
    assert(save_mesh(mesh,"build/tests/paw.glb") == "");
}

fn oblique_seam() {
    var m = cage::Model { has_uv1:true };
    for p in [v(2.000001,0,-1),v(3,0,0),v(3,1,0),v(2.000001,1,-1)] { cage::point(m,p); }
    cage::quad(m,0,1,2,3,7);
    for &c in m.corners {
        c.uv = float2 { c.vertex*0.25,0.12 };
        c.uv1 = float2 { 0.37,c.vertex*0.2 };
        c.normal = normalize(v(-1,0,1));
    }
    assert(cage::seal(m) == "");
    var map = cage::Remap {};
    let p = cage::Mirror { origin:v(2,0,-1),normal:v(1,0,1) };
    assert(cage::mirror(m,map,p) == "");
    assert(map.points == [0,4,5,3] && m.faces[1].material == 7);
    let seam = m.edges[cage::find(m,cage::Pair { 3,0 })];
    assert(seam.second >= 0 && m.half[seam.first].twin == seam.second);
    assert(abs(m.points[0].x+m.points[0].z-1) < 0.000001);
    for i in 4 {
        let a = m.corners[i];
        let b = m.corners[7-i];
        assert(a.uv == b.uv && a.uv1 == b.uv1 && b.vertex == map.points[a.vertex]);
        assert(dot(b.normal,asset::obj_unit(m.areas[1])) > 0.99999);
    }
}

fn main() {
    regions();
    brushes();
    reflected();
    oblique_seam();
    replay();
    print("Inset, connected falloff, extrusions, mirror welding and paw replay passed");
}
