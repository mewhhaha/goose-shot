import shot from "../src";

fn find(points: const float3[:], p: float3) -> i64 {
    for q,i in points { if p == q { return i; } }
    return -1;
}

fn inspect(m: const Mesh&, info: const rock::Info&, p: rock::Profile) {
    let count = rock::triangles(p.levels);
    assert(m.faces.len == count && m.positions.len == count*3);
    assert(m.normals.len == count*3 && m.uvs.len == count*3);
    assert(info.lo.y == 0 && find(m.positions,float3_0) >= 0);
    var lo = m.positions[0];
    var hi = lo;
    var points: float3[>..] = [];
    var index: i64[>..] = [];
    for pt,i in m.positions {
        lo = min3(lo,pt);
        hi = max3(hi,pt);
        assert(abs(length(m.normals[i])-1) < 0.00001);
        assert(is_finite(m.uvs[i].x) && is_finite(m.uvs[i].y));
        var id = find(points,pt);
        if id < 0 {
            id = points.len;
            points.push(pt);
        }
        index.push(id);
    }
    assert(lo == info.lo && hi == info.hi);
    // Exact positional welding must recover a closed orientable sphere.
    let width = points.len;
    assert(width == count/2+2);
    var edges: bool[>..] = [];
    edges.resize(width*width,false);
    for f in m.faces {
        let a = m.positions[f.x];
        let normal = cross(m.positions[f.y]-a,m.positions[f.z]-a);
        assert(dot(normal,a-v(0,p.size.y*0.5,0)) > 0);
        let ids = [f.x,f.y,f.z];
        for i in 3 {
            assert(dot(normal,m.normals[ids[i]]) > 0);
            let u = index[ids[i]];
            let w = index[ids[(i+1)%3]];
            assert(u != w && !edges[u*width+w]);
            edges[u*width+w] = true;
        }
    }
    for i in width {
        for j in width { assert(edges[i*width+j] == edges[j*width+i]); }
    }
}

fn main() {
    var m = Mesh {};
    var info = rock::Info {};
    let unused,empty = rock::seat(m,float3_0,v(0,1,0),0);
    assert(!empty && rock::triangles(-1) == 0 && rock::triangles(8) == 0);
    var p = rock::Profile { size: v(3,1.4,1.7), bedding: v(0.3,1,0), seed: 33, masks: true };
    assert(rock::build(m,info,p,512) == "");
    inspect(m,info,p);
    assert(info.masks.len == m.positions.len);
    var peaks = float3_0;
    for mask,i in info.masks {
        assert(mask.exposure == max(0.0,m.normals[i].y));
        assert(mask.cracks >= 0 && mask.weather >= 0);
        peaks = max3(peaks,v(mask.exposure,mask.cracks,mask.weather));
    }
    assert(peaks.x > 0.7 && peaks.y > 0.35 && peaks.z > 0.3);
    assert(peaks.x <= 1.00001 && peaks.y <= 1 && peaks.z <= 1);
    var copy = Mesh {};
    var info2 = rock::Info {};
    assert(rock::build(copy,info2,p) == "");
    for pt,i in m.positions {
        assert(pt == copy.positions[i] && m.normals[i] == copy.normals[i]);
        assert(info.masks[i] == info2.masks[i] && m.uvs[i] == copy.uvs[i]);
    }
    assert(rock::build(copy,info2,p,511) != "");
    assert(rock::build(copy,info2,rock::Profile { detail_size: 0 }) != "");
    assert(rock::build(copy,info2,rock::Profile { bedding: float3_0 }) != "");
    assert(rock::build(copy,info2,rock::Profile { size: v(0,0,2) }) != "");
    assert(copy.faces.len == 512 && info2.lo == info.lo);
    // At full boxiness, rounding the reciprocal radius can overshoot
    // the base plane by one float step. Keep the pivot exact.
    let sharp = rock::Profile { levels: 5, size: v(3,1.3,1.7), cuts: 0,
                                boxiness: 1, layer_depth: 0, chips: 0 };
    assert(rock::build(copy,info2,sharp) == "");
    assert(info2.lo == v(-1.5,0,-0.85) && info2.hi == v(1.5,1.3,0.85));
    p.levels = 2;
    p.masks = false;
    assert(rock::build(copy,info2,p) == "" && info2.masks.len == 0);
    inspect(copy,info2,p);
    for pt in copy.positions { assert(find(m.positions,pt) >= 0); }
    p.seed += 1;
    assert(rock::build(copy,info2,p) == "");
    assert(find(m.positions,copy.positions[0]) < 0);
    let at_slope = v(3,1,2);
    let up = normalize(v(-0.4,1,0));
    let t,ok = rock::seat(m,at_slope,up,0.3);
    assert(ok && t.rotation == floatq_identity);
    var low: f32 = 100;
    var high: f32 = -100;
    for pt in m.positions {
        let h = dot(pt+t.translation-at_slope,up);
        low = min(low,h);
        high = max(high,h);
    }
    assert(abs(-low/(high-low)-0.3) < 0.00001);
    let body = rock::collider(info,t.translation);
    assert(body.mass == 0);
    match body.shape {
        Sphere _ => { assert(false); },
        Box b => {
            assert(length(body.position-b.half-t.translation-info.lo) < 0.00001);
            assert(length(body.position+b.half-t.translation-info.hi) < 0.00001);
        },
    }
    var s = Scene {};
    instance(s,add_mesh(s,m),t,Material {});
    for i in 3 {
        p.seed += 1;
        p.size = v(0.6,0.4,0.45);
        if i == 2 {
            p.boxiness = 0;
            p.cuts = 0;
            p.wear = 1;
            p.layer_depth = 0;
        }
        assert(rock::build(m,info,p) == "");
        inspect(m,info,p);
        instance(s,add_mesh(s,m),at(v(i,0,0)),Material {});
    }
    assert(save_scene(s,"build/tests/rock.glb") == "");
    var loaded = Scene {};
    assert(load_scene(loaded,"build/tests/rock.glb") == "");
    assert(loaded.meshes.len == 4 && loaded.instances.len == 4);
    assert(loaded.faces.len == s.faces.len && loaded.positions.len == s.positions.len);
    for pt,i in s.positions { assert(pt == loaded.positions[i]); }
}
