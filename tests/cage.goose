import shot from "../src";

fn same(a: const cage::Model&, b: const cage::Model&) -> bool {
    return a.points == b.points && a.corners == b.corners && a.faces == b.faces &&
           a.edges == b.edges && a.half == b.half && a.triangles == b.triangles &&
           a.areas == b.areas && a.ready == b.ready && a.has_uv1 == b.has_uv1;
}

fn imported() {
    var m = cage::Model {};
    let obj = "v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nvt 0 0\nvt 1 1\nvn 0 0 1\nusemtl sleeve\nf 1/1/1 2/1/1 3/2/1 -1/2/1\n";
    assert(cage::from_obj(m,obj) == "");
    assert(m.edges.len == 4 && m.faces.len == 1 && m.triangles.len == 2);
    assert(cage::find(m,cage::Pair { 0,2 }) == -1);
    var out = Mesh {};
    var src = cage::RenderMap {};
    assert(cage::triangulate(out,src,m) == "");
    assert(out.positions.len == 4 && out.faces.len == 2 && src.materials == [1,1]);
    assert(out.uvs[0] == float2 { 0,1 } && out.normals[3] == v(0,0,1));
    var copy = cage::Model {};
    cage::copy(copy,m);
    assert(cage::from_obj(m,"v 0 0 0\nf 1 2 3\n") != "" && same(m,copy));
    // Keep an authored concave pentagon, including its inward turn.
    assert(cage::from_obj(m,"v 0 0 0\nv 2 0 0\nv 2 2 0\nv 1 0.5 0\nv 0 2 0\nf 1 2 3 4 5") == "");
    assert(m.edges.len == 5 && m.faces.len == 1 && m.triangles.len == 3);
    assert(cage::triangulate(out,src,m) == "");
    var sum: f32 = 0;
    for f in out.faces {
        let a = out.positions[f.x];
        let normal = cross(out.positions[f.y]-a,out.positions[f.z]-a);
        assert(normal.z > 0);
        sum += normal.z*0.5;
    }
    assert(abs(sum-2.5) < 0.00001);
}

fn material_seam() {
    var m = cage::Model {};
    let obj = "v 0 0 0\nv 1 0 0\nv 2 0 0\nv 3 0 0\nv 0 1 0\nv 1 1 0\nv 2 1 0\nv 3 1 0\nusemtl  sleeve blue  # front\nf 1 2 6 5\nusemtl sleeve orange\nf 2 3 7 6\nusemtl sleeve blue\nf 3 4 8 7\n";
    assert(cage::from_obj(m,obj) == "");
    var out = Mesh {};
    var map = cage::RenderMap {};
    assert(cage::triangulate(out,map,m) == "");
    assert(map.materials == [1,1,2,2,1,1]);
    var seam = cage::Selection {};
    var changes = cage::Remap {};
    assert(cage::select_loop(seam,m,cage::Pair { 1,5 }) == "");
    var before = cage::Model {};
    cage::copy(before,m);
    assert(cage::dissolve(m,seam,changes) != "" && same(m,before));
}

fn arm() {
    var m = cage::Model {};
    let sections = [cage::Section { v(0,0,0),0.38 },cage::Section { v(0,1,0),0.49 },
                    cage::Section { v(0,2,0),0.43 }];
    assert(cage::tube(m,sections,12,7) == "");
    assert(m.points.len == 36 && m.faces.len == 24);
    m.has_uv1 = true;
    for &c in m.corners {
        c.uv1 = c.uv*0.43+float2 { 0.12,0.28 };
        let p = m.points[c.vertex];
        c.normal = normalize(v(p.x,0,p.z));
    }
    assert(cage::seal(m) == "");
    var before = cage::Model {};
    cage::copy(before,m);
    let seed = cage::Pair { 0,12 };
    var ring = cage::Selection {};
    assert(cage::select_ring(ring,m,seed) == "" && ring.closed && ring.edges.len == 12);
    for edge,i in ring.edges { assert(edge == cage::Pair { i,i+12 }); }
    var loop0 = cage::Selection {};
    assert(cage::select_loop(loop0,m,cage::Pair { 12,13 }) == "" && loop0.closed && loop0.edges.len == 12);
    assert(cage::select_loop(loop0,m,seed) == "" && !loop0.closed && loop0.edges.len == 2);
    var cut = cage::Selection {};
    assert(cage::cut(m,cut,seed,0.24) == "" && cut.edges.len == 12 && cut.closed);
    assert(m.points.len == 48 && m.faces.len == 36 && m.edges.len == 84);
    for i in 12 { assert(m.points[36+i] == lerp(before.points[i],before.points[12+i],0.24)); }
    assert(cage::slide(m,cut,0.82) == "");
    for i in 12 { assert(m.points[36+i] == lerp(before.points[i],before.points[12+i],0.82)); }
    var mesh = Mesh {};
    var map = cage::RenderMap {};
    assert(cage::triangulate(mesh,map,m) == "");
    assert(mesh.positions.len == 52 && mesh.uvs1.len == 52 && mesh.faces.len == 72);
    var seam = 0;
    for id,i in map.vertices {
        if id == 36 {
            let uv = mesh.uvs[i];
            assert(uv.x == 0 || uv.x == 1);
            assert(abs(uv.y-0.59) < 0.00001 && mesh.normals[i] == v(1,0,0));
            assert(length(mesh.uvs1[i]-(uv*0.43+float2 { 0.12,0.28 })) < 0.000001);
            seam++;
        }
    }
    assert(seam == 2);
    for slot in map.materials { assert(slot == 7); }
    assert(save_mesh(mesh,"build/tests/cuff.glb") == "");
    var changed = cage::Model {};
    cage::copy(changed,m);
    assert(cage::slide(m,cut,1) != "" && same(m,changed));
    var remap = cage::Remap {};
    m.faces[24].material = 2;
    assert(cage::dissolve(m,cut,remap) != "" && remap.points.len == 0);
    m.faces[24].material = 7;
    assert(cage::dissolve(m,cut,remap) == "");
    assert(same(m,before));
    for id,i in remap.points { assert(id == (if i < 36 { i } else { -1 })); }
    for i in 12 { assert(remap.faces[24+i] == i); }
    assert(cage::cut(m,cut,cage::Pair { 13,1 },0.5) == "");
    assert(cage::slide(m,cut,0.25) == "");
    for p in m.points[36..] { assert(abs(p.y-0.75) < 0.00001); }
    assert(cage::dissolve(m,cut,remap) == "" && same(m,before));
}

fn cuffs() {
    var m = cage::Model {};
    assert(cage::tube(m,[cage::Section { v(0,-2,0),0.74 },cage::Section { v(0,-1,0),0.68 }],12,4) == "");
    assert(cage::tube(m,[cage::Section { v(0,1,0),0.77 },cage::Section { v(0,2,0),0.7 }],12,5) == "");
    var a = cage::Selection {};
    var b = cage::Selection {};
    assert(cage::select_loop(a,m,cage::Pair { 12,13 }) == "" && a.closed);
    assert(cage::select_loop(b,m,cage::Pair { 24,25 }) == "" && b.closed);
    var old = cage::Model {};
    cage::copy(old,m);
    var faces: i64[>..] = [7];
    assert(cage::bridge(m,faces,a,a) != "" && same(m,old) && faces == [7]);
    assert(cage::bridge(m,faces,a,b,1,6) == "" && faces.len == 12);
    assert(m.points == old.points && m.faces.len == 36);
    assert(cage::find(m,cage::Pair { 12,25 }) >= 0);
    for p in a.edges {
        let e = m.edges[cage::find(m,p)];
        assert(e.second >= 0 && m.half[e.second].twin == e.first);
    }
    for i,j in faces {
        let f = m.faces[i];
        assert(i == 24+j && f.count == 4 && f.material == 6);
        let pt = m.points[m.corners[f.first].vertex];
        let n = asset::obj_unit(m.areas[i]);
        assert(dot(n,v(pt.x,0,pt.z)) > 0.5);
        assert(m.corners[f.first+1].uv == old.corners[4*j+1].uv);
    }
    cage::copy(old,m);
    assert(cage::bridge(m,faces,a,b,-1) != "" && same(m,old));
}

fn boundary() {
    var m = cage::Model {};
    assert(cage::from_obj(m,"v 0 0 0\nv 1 0 0\nv 2 0 0\nv 0 1 0\nv 1 1 0\nv 2 1 0\nf 1 2 5 4\nf 2 3 6 5") == "");
    var old = cage::Model {};
    cage::copy(old,m);
    var cut = cage::Selection {};
    assert(cage::cut(m,cut,cage::Pair { 1,4 },0.5) == "" && !cut.closed && cut.edges.len == 2);
    assert(cage::slide(m,cut,0.2) == "" && abs(m.points[6].y-0.2) < 0.00001);
    var changes = cage::Remap {};
    assert(cage::dissolve(m,cut,changes) == "" && same(m,old));
    assert(cage::from_obj(m,"v 0 0 0\nv 1 0 0\nv 0 1 0\nv 0 0 1\nv -1 0 0\nf 1 2 3\nf 2 1 4\nf 1 2 5") != "");
    assert(same(m,old));
    // Two otherwise disjoint fans at point zero are nonmanifold too.
    assert(cage::from_obj(m,"v 0 0 0\nv 1 0 0\nv 0 1 0\nv 0 0 1\nv -1 0 0\nf 1 2 3\nf 1 4 5") != "");
    assert(same(m,old));
    assert(cage::from_obj(m,"v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nv 2 0 0\nf 1 2 3 4\nf 3 2 5") == "");
    cage::copy(old,m);
    assert(cage::cut(m,cut,cage::Pair { 0,3 },0.5) != "" && same(m,old));
}

fn main() {
    imported();
    material_seam();
    arm();
    cuffs();
    boundary();
    print("Cage topology, split corners, support loops, remapping and cuff bridge passed");
}
