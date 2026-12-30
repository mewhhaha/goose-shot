import shot from "../src";
import paw_form from "../bench";

fn box_test() {
    var m = cage::Model {};
    let text = "v -1 -1 -1\nv 1 -1 -1\nv 1 1 -1\nv -1 1 -1\nv -1 -1 1\nv 1 -1 1\nv 1 1 1\nv -1 1 1\nf 1 4 3 2\nf 5 6 7 8\nf 1 2 6 5\nf 4 8 7 3\nf 1 5 8 4\nf 2 3 7 6";
    assert(cage::from_obj(m,text) == "");
    m.has_uv1 = true;
    for &f,i in m.faces {
        f.material = i;
        for uv,j in [float2 { 0,0 },float2 { 1,0 },float2 { 1,1 },float2 { 0,1 }] {
            m.corners[f.first+j].uv = uv;
            m.corners[f.first+j].uv1 = uv*0.25+float2 { (i%3)*0.25,(i/3)*0.25 };
        }
    }
    assert(cage::seal(m) == "");
    var original = cage::Model {};
    cage::copy(original,m);
    var out = cage::Model {};
    var result = subdivision::Result {};
    assert(subdivision::evaluate(out,result,m) == "");
    assert(out.points.len == 26 && out.faces.len == 24 && out.edges.len == 48);
    assert(abs(out.points[0].x+5.0/9.0) < 0.000001 && out.has_uv1);
    assert(length(out.corners[2].uv-float2 { 0.5,0.5 }) < 0.00001);
    assert(length(out.corners[2].uv1-float2 { 0.125,0.125 }) < 0.00001);
    assert(out.corners[1].uv == float2 { 0.5,0 });
    let count,ok = subdivision::estimate(m,2);
    assert(ok && count.faces == 96 && count.points == 98 && count.edges == 192 && count.triangles == 192);
    let cfg = subdivision::Settings { level: 2,max_bytes: count.bytes };
    assert(subdivision::evaluate(out,result,m,cfg) == "" && result.cost == count);
    assert(out.points.len == count.points && out.faces.len == count.faces);
    let payload = bytes_of(out.points).len+bytes_of(out.heads).len+bytes_of(out.faces).len
                + bytes_of(out.edges).len+bytes_of(out.corners).len+bytes_of(out.half).len
                + bytes_of(out.areas).len+bytes_of(out.triangles).len;
    assert(payload == count.bytes);
    for f,i in out.faces {
        assert(f.count == 4 && f.material == i/16 && result.parents[i] == i/16);
    }
    var sharp: subdivision::Crease[>..] = [];
    for e in m.edges { sharp.push(subdivision::Crease { cage::Pair { e.a,e.b },0.5 }); }
    assert(subdivision::evaluate(out,result,m,subdivision::Settings {},sharp) == "");
    assert(abs(out.points[0].x+7.0/9.0) < 0.00001);
    assert(result.remaining.len == 0);
    for &edge in sharp { edge.sharpness = 1.5; }
    assert(subdivision::evaluate(out,result,m,subdivision::Settings {},sharp) == "");
    assert(out.points[0] == m.points[0] && result.remaining.len == 24);
    for c in result.remaining { assert(c.sharpness == 0.5 && cage::find(out,c.edge) >= 0); }
    assert(subdivision::evaluate(out,result,m,cfg,sharp) == "");
    assert(out.points[0].x > -1 && result.remaining.len == 0);
    for &edge in sharp { edge.sharpness = 2; }
    assert(subdivision::evaluate(out,result,m,cfg,sharp) == "");
    for p,i in m.points { assert(out.points[i] == p); }
    for p in out.points { assert(max(abs(p.x),max(abs(p.y),abs(p.z))) == 1); }
    var mesh = Mesh {};
    var map = cage::RenderMap {};
    assert(cage::triangulate(mesh,map,out) == "" && mesh.uvs1.len == 6*25);
    assert(mesh.faces.len == count.triangles);
    for f,i in mesh.faces {
        for id in [f.x,f.y,f.z] {
            assert(mesh.normals[id] == asset::obj_unit(m.areas[result.parents[map.faces[i]]]));
        }
    }
    assert(save_mesh(mesh,"build/tests/subdivided.glb") == "");
    assert(m.points == original.points && m.corners == original.corners && m.faces == original.faces);
    let cost = result.cost;
    let before = out.points[0];
    for budget in [subdivision::Settings { level: 2,max_bytes: cost.bytes-1 },
                   subdivision::Settings { level: 2,max_faces: 95 },
                   subdivision::Settings { level: 2,max_triangles: 191 },
                   subdivision::Settings { level: 2,max_points: 97 },
                   subdivision::Settings { level: 12,max_points: 1 }] {
        assert(subdivision::evaluate(out,result,m,budget) != "");
        assert(result.cost == cost && out.points.len == cost.points && out.points[0] == before);
    }
    let huge,valid = subdivision::estimate(m,31);
    assert(!valid && huge.points == 0);
    sharp.push(sharp[0]);
    assert(subdivision::evaluate(out,result,m,cfg,sharp) != "");
    sharp[0].edge = cage::Pair { 0,6 };
    assert(subdivision::evaluate(out,result,m,cfg,sharp) != "");
    assert(subdivision::evaluate(out,result,m,subdivision::Settings { level: 0 }) == "");
    assert(out.points == original.points && out.corners == original.corners);
    // At level zero the supplied weights have not decayed, but a smooth
    // edge still has no residual sharpness to pass to another operation.
    let varied = [subdivision::Crease { cage::Pair { 0,1 },0.875 },
                  subdivision::Crease { cage::Pair { 0,3 },0.5 },
                  subdivision::Crease { cage::Pair { 0,4 },0.25 },
                  subdivision::Crease { cage::Pair { 1,2 },0 }];
    assert(subdivision::evaluate(out,result,m,subdivision::Settings { level: 0 },varied) == "");
    assert(result.remaining == varied[..3] && out.corners == original.corners);
    let smooth = rgb(-5.0/9.0);
    assert(subdivision::evaluate(out,result,m,subdivision::Settings {},varied[..1]) == "");
    assert(distance(out.points[0],smooth) < 0.000001);
    assert(subdivision::evaluate(out,result,m,subdivision::Settings {},varied) == "");
    let crease = v(-0.75,-0.75,-1);
    let expected = smooth*0.5+crease*0.25+m.points[0]*0.25;
    assert(distance(out.points[0],expected) < 0.000001);
    for i in 4 { m.corners[i].normal = v(0,0,-1); }
    assert(cage::seal(m) == "");
    assert(subdivision::evaluate(out,result,m) == "");
    for c in out.corners[..16] { assert(c.normal == v(0,0,-1)); }
    assert(out.corners[16].normal == float3_0);
}

fn elbow() {
    var m = cage::Model {};
    let rings = [cage::Section { v(0,0,0),0.38 },cage::Section { v(0,1,0),0.47 },
                 cage::Section { v(0.35,2,0),0.41 }];
    assert(cage::tube(m,rings) == "");
    var support = cage::Selection {};
    assert(cage::cut(m,support,cage::Pair { 0,12 },0.86) == "");
    var weights: subdivision::Crease[>..] = [];
    for pair in support.edges { weights.push(subdivision::Crease { pair,2.25 }); }
    var out = cage::Model {};
    var result = subdivision::Result {};
    assert(subdivision::evaluate(out,result,m,subdivision::Settings {},weights) == "");
    let start = (m.points[0]*6+m.points[11]+m.points[1])*0.125;
    assert(length(out.points[0]-start) < 0.000001);
    let e = cage::find(m,support.edges[0]);
    assert(length(out.points[m.points.len+e]-(m.points[36]+m.points[37])*0.5) < 0.00001);
    let cfg = subdivision::Settings { level: 2,boundary: subdivision::Boundary.Pinned };
    assert(subdivision::evaluate(out,result,m,cfg,weights) == "");
    let n = result.cost;
    assert(n.faces == 576 && n.points == 624 && n.triangles == 1152);
    assert(out.points[0] == m.points[0] && result.remaining.len == 48);
    var count = 0;
    for e0 in out.edges { if e0.second < 0 { count++; } }
    assert(count == 96);
    var mesh = Mesh {};
    var map = cage::RenderMap {};
    assert(cage::triangulate(mesh,map,out) == "");
    var sides = 0;
    for id,i in map.vertices {
        if id == 0 {
            assert(mesh.uvs[i].x == 0 || mesh.uvs[i].x == 1);
            sides++;
        }
    }
    assert(sides == 2);
    print("Elbow level two ",n.points," points, ",n.triangles," triangles, ",n.bytes," payload bytes");
}

fn pole() {
    var m = cage::Model {};
    var base: cage::Corner[>..] = [];
    for i in 5 {
        let angle: f32 = 6.2831853*i/5;
        let id = cage::point(m,v(trig::cos(angle),0,trig::sin(angle)));
        base.push(cage::Corner { id });
    }
    let tip = cage::point(m,v(0,1,0));
    cage::face(m,base);
    for i in 5 { cage::face(m,[base[i],cage::Corner { tip },base[(i+1)%5]]); }
    assert(cage::seal(m) == "");
    var out = cage::Model {};
    var result = subdivision::Result {};
    assert(subdivision::evaluate(out,result,m) == "");
    assert(out.faces.len == 20 && out.points.len == 22);
    assert(abs(out.points[tip].y-2.0/3.0) < 0.00001);
    for e in out.edges { assert(e.second >= 0); }
    assert(subdivision::evaluate(out,result,m,subdivision::Settings { level: 3 }) == "");
    assert(out.faces.len == 320 && out.points.len == 322);
}

fn paw_test() {
    var m = cage::Model {};
    paw::build(m);
    var out = cage::Model {};
    var result = subdivision::Result {};
    assert(subdivision::evaluate(out,result,m,subdivision::Settings { level: 2 }) == "");
    assert(out.has_uv1 && out.faces.len == m.faces.len*16);
    for f,i in out.faces { assert(f.material == m.faces[result.parents[i]].material); }
    for e in out.edges { assert(e.second >= 0); }
}

fn main() {
    paw_test();
    box_test();
    elbow();
    pole();
    print("Catmull-Clark smooth, weighted, creased, seam and budget checks passed");
}
