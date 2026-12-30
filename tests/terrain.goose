import shot from "../src";

fn check_ramp() {
    // Measured height samples in cm. Z spacing differs from X spacing.
    let g = terrain::Grid { 5,4,v(-3,6,-5),float2 { 0.5,2 },0.25 };
    var samples: f32[>..] = [];
    for j in g.rows {
        for i in g.columns { samples.push(100*i - 50*j); }
    }
    var f = terrain::Field {};
    assert(terrain::build(f,g,terrain::Relief {},samples,0.01) == "");
    let lo,hi,bounds = terrain::height_range(f);
    assert(bounds && lo == 4.5 && hi == 10);
    for p in [float2 { -3,-5 }, float2 { -1,1 }, float2 { -2.83,-3.44 }, float2 { -2.1,0.3 }] {
        let q,ok = terrain::sample(f,p);
        let y = 6 + 2*(p.x+3) - 0.25*(p.y+5);
        assert(ok && abs(q.height-y) < 0.000002);
        assert(length(q.normal-normalize(v(-2,1,0.25))) < 0.000002);
        assert(abs(q.slope-trig::atan2(sqrt(4.0625),1.0)) < 0.000002);
    }
    let missing,ok = terrain::sample(f,float2 { -1,1.001 });
    assert(!ok);
    // A non-planar quad distinguishes face interpolation from bilinear sampling.
    assert(terrain::build(f,terrain::Grid { 2,2 },terrain::Relief {},[0.0,0.0,0.0,1.0]) == "");
    for p in [float2 { 0.75,0.25 },float2 { 0.25,0.75 },float2 { 0.5,0.5 }] {
        let q,hit = terrain::sample(f,p);
        assert(hit && q.height == min(p.x,p.y));
    }
}

fn check_tiles() {
    let g = terrain::Grid { 65,65,v(-11.25,4,-17.5),float2 { 0.33,0.55 },0.125 };
    let r = terrain::Relief { seed: 414, amplitude: 3.2, wavelength: 8.0 };
    var heights: f32[>..] = [];
    heights.resize(65*65,0.125);
    var f = terrain::Field {};
    assert(terrain::build(f,g,r,heights,2.0) == "");
    var natural = terrain::Field {};
    assert(terrain::build(natural,g,r) == "");
    var other = r;
    other.seed++;
    var changed = terrain::Field {};
    assert(terrain::build(changed,g,other) == "");
    assert(natural.heights != changed.heights);
    for h,i in natural.heights {
        assert(h >= g.origin.y-r.amplitude && h <= g.origin.y+r.amplitude);
        assert(abs(f.heights[i]-h-0.25) < 1e-6);
    }
    var whole = Mesh {};
    assert(terrain::tile(whole,f,0,0,65,65) == "");
    assert(whole.positions.len == 65*65 && whole.faces.len == 2*64*64);
    var scene = Scene {};
    for id in [3,0,2,1] {
        let left = (id%2)*32;
        let top = (id/2)*32;
        var m = Mesh {};
        assert(terrain::tile(m,f,left,top,33,33) == "");
        assert(m.positions.len == 33*33 && m.faces.len == 2048);
        for p,i in m.positions {
            let k = left+i%33 + g.columns*(top+i/33);
            assert(p == whole.positions[k]);
            assert(m.normals[i] == whole.normals[k] && m.uvs[i] == whole.uvs[k]);
            assert(m.uvs[i] == float2 { p.x*g.uv_scale,p.z*g.uv_scale });
        }
        for face in m.faces {
            let a = m.positions[face.x];
            assert(cross(m.positions[face.y]-a,m.positions[face.z]-a).y > 0);
        }
        instance(scene,add_mesh(scene,m),Transform {},Material {});
    }
    var again = Mesh {};
    assert(terrain::tile(again,f,0,0,65,65) == "");
    assert(again.positions == whole.positions && again.normals == whole.normals && again.faces == whole.faces);
    let path = "build/terrain-tiles.glb";
    assert(save_scene(scene,path) == "");
    var loaded = Scene {};
    assert(load_scene(loaded,path) == "");
    assert(loaded.instances.len == 4);
    for p,i in loaded.positions {
        assert(p == scene.positions[i] && loaded.uvs[i] == scene.uvs[i]);
        let q,ok = terrain::sample(f,float2 { p.x,p.z });
        assert(ok && q.height == p.y && length(q.normal-loaded.normals[i]) < 0.000002);
    }
    // Probe the interior of a triangle in each imported tile.
    for &range in loaded.meshes {
        let tri = loaded.faces[range.first_face+117];
        let a = loaded.positions[tri.x];
        let b = loaded.positions[tri.y];
        let c = loaded.positions[tri.z];
        let p = a*0.25+b*0.5+c*0.25;
        let q,ok = terrain::sample(f,float2 { p.x,p.z });
        assert(ok && abs(q.height-p.y) < 0.00001);
    }
}

fn check_limits() {
    let g = terrain::Grid { 2,2 };
    var f = terrain::Field {};
    assert(terrain::field_bytes(2,2) == 16 && terrain::tile_bytes(2,2) == 152);
    assert(terrain::field_bytes(2147483647,2147483647) == 0);
    assert(terrain::tile_bytes(1,2) == 0);
    assert(terrain::build(f,g) == "");
    assert(terrain::build(f,g,terrain::Relief {},[],1.0,15) != "");
    assert(terrain::build(f,g,terrain::Relief {},[1.0,2.0],1.0) != "");
    assert(terrain::build(f,g,terrain::Relief {},[1.0,2.0,3.0,NAN],1.0) != "");
    assert(terrain::build(f,terrain::Grid { 80000,80000 }) != "");
    assert(terrain::build(f,terrain::Grid { 3,3,v(1e12,0,0) }) != "");
    assert(terrain::build(f,g,terrain::Relief { wavelength: 0.0 }) != "");
    assert(f.heights.len == 4 && f.grid == g);
    var m = Mesh {};
    panel(m);
    assert(terrain::tile(m,f,0,0,2,2,151) != "");
    assert(terrain::tile(m,f,1,0,2,2) != "");
    assert(m.faces.len == 2 && m.positions.len == 4);
    assert(terrain::tile(m,f,0,0,2,2) == "");
    assert(m.positions.len == 8 && m.faces[2].x >= 4);
    // Edits can also invalidate the sample used for a shared border normal.
    assert(terrain::build(f,terrain::Grid { 4,3 }) == "");
    f.heights[11] = NAN;
    let q,ok = terrain::sample(f,float2 { 2,2 });
    assert(!ok && terrain::tile(m,f,0,0,3,3) != "");
    assert(m.positions.len == 8 && m.normals.len == 8 && m.uvs.len == 8 && m.faces.len == 4);
    assert(terrain::tile(m,f,0,0,2,2) == "");
}

fn main() {
    check_ramp();
    check_tiles();
    check_limits();
    print("terrain tests passed");
}
