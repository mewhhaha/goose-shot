import shot from "../src";

fn check_mesh(m: const Mesh&) {
    assert(m.positions.len == m.normals.len && m.positions.len == m.uvs.len);
    for p,i in m.positions {
        assert(mesh_finite(p) && abs(length_sq(m.normals[i])-1.0) < 0.00001);
        let uv = m.uvs[i];
        assert(uv.x >= -1e-6 && uv.x <= 1.000001 && uv.y >= -1e-6 && uv.y <= 1.000001);
    }
    for f in m.faces {
        let p = m.positions[f.x];
        let n = cross(m.positions[f.y]-p,m.positions[f.z]-p);
        assert(dot(n,m.normals[f.x]) > 0.0 && dot(n,m.normals[f.y]) > 0.0 && dot(n,m.normals[f.z]) > 0.0);
    }
}

fn check_repeatability() {
    var wood = Mesh {};
    var leaves = Mesh {};
    var oak = foliage::Tree { levels: 2, forks: 3, sides: 8, leaves: 6, seed: 414 };
    assert(foliage::grow(wood,leaves,oak));
    // Nine trunk segments, four segments per side shoot, two end caps.
    assert(wood.faces.len == 20*8 + 3*10*6 + 9*10*4);
    assert(leaves.positions.len == 9*6*11 && leaves.faces.len == 9*6*12);
    check_mesh(wood);
    check_mesh(leaves);
    var a = Mesh {};
    var b = Mesh {};
    assert(foliage::grow(a,b,oak,17.4));
    assert(wood.positions == a.positions && wood.normals == a.normals && wood.uvs == a.uvs);
    assert(leaves.positions == b.positions && leaves.faces == b.faces && leaves.normals == b.normals);
    var bare = Mesh {};
    var buds = Mesh {};
    oak.leaves = 0;
    assert(foliage::grow(bare,buds,oak));
    assert(buds.positions.len == 0 && bare.positions == wood.positions);
    var variant = Mesh {};
    oak.seed += 1;
    oak.leaves = 6;
    assert(foliage::grow(variant,buds,oak));
    assert(wood.positions != variant.positions && leaves.positions != buds.positions);
    assert(wood.faces == variant.faces && leaves.faces == buds.faces);
}

fn check_motion() {
    var trunk = Mesh {};
    var crown = Mesh {};
    var later = Mesh {};
    var later_crown = Mesh {};
    var again = Mesh {};
    var again_crown = Mesh {};
    let maple = foliage::Tree { seed: 2, wind: float2 { 0.09,0.038 }, lean: float2 { 0.4,-0.2 } };
    assert(foliage::grow(trunk,crown,maple,0.7));
    assert(foliage::grow(later,later_crown,maple,1.3));
    assert(foliage::grow(again,again_crown,maple,0.7));
    assert(trunk.positions == again.positions && crown.positions == again_crown.positions);
    assert(trunk.normals == again.normals && crown.normals == again_crown.normals);
    assert(trunk.positions != later.positions && crown.positions != later_crown.positions);
    assert(trunk.faces == later.faces && crown.faces == later_crown.faces);
    assert(trunk.uvs == later.uvs && crown.uvs == later_crown.uvs);
    for i in maple.sides+1 { assert(trunk.positions[i] == later.positions[i]); }
    for p,i in trunk.positions { assert(p.y == later.positions[i].y); }
    check_mesh(trunk);
    check_mesh(crown);
    check_mesh(later);
    check_mesh(later_crown);
    // One rest shape can be instanced repeatedly with different materials.
    var scene = Scene {};
    let id = add_mesh(scene,trunk);
    instance(scene,id,Transform {},Material {});
    instance(scene,id,at(v(5,0,0)),Material { roughness: 0.2 });
    assert(scene.meshes.len == 1 && scene.instances.len == 2 && validate(scene) == "");
}

fn check_limits() {
    var a = Mesh {};
    var b = Mesh {};
    panel(a);
    panel(b);
    for tree in [
        foliage::Tree { levels: -1 }, foliage::Tree { forks: 0 },
        foliage::Tree { sides: 3 }, foliage::Tree { height: 0 },
        foliage::Tree { radius: -0.5 }, foliage::Tree { spread: 180 },
        foliage::Tree { wind: float2 { 1,0 } }, foliage::Tree { leaf_width: 0 },
        foliage::Tree { levels: 5, forks: 6 }, // over stem budget
        foliage::Tree { levels: 4, forks: 7, leaves: 16 } // over leaf budget
    ] { assert(!foliage::grow(a,b,tree)); }
    assert(!foliage::grow(a,b,foliage::Tree {},NAN));
    assert(a.positions.len == 4 && b.positions.len == 4 && a.faces.len == 2 && b.faces.len == 2);
    // Sway must leave preexisting mesh data intact, including normals.
    let twig = foliage::Tree { levels: 0, leaves: 1, wind: float2 { 0.05,0 } };
    assert(foliage::grow(a,b,twig));
    assert(a.positions[3] == v(0.5,0.5,0) && b.positions[3] == a.positions[3]);
    assert(a.normals[3] == v(0,0,1) && b.normals[3] == a.normals[3]);
    for f in b.faces[2..] { assert(f.x >= 4 && f.y >= 4 && f.z >= 4); }
    check_mesh(a);
    check_mesh(b);
}

fn main() {
    check_repeatability();
    check_motion();
    check_limits();
    print("foliage tests passed");
}
