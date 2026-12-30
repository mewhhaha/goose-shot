import shot from "../src";

fn geometry(m: const Mesh&, t: const species::Tree&) {
    assert(m.positions.len == m.normals.len && m.positions.len == m.uvs.len);
    for pt,i in m.positions {
        assert(mesh_finite(pt) && abs(length(m.normals[i])-1) < 0.00001);
        assert(min3(t.lo,pt) == t.lo && max3(t.hi,pt) == t.hi);
    }
    for f in m.faces {
        let a = m.positions[f.x];
        let n = cross(m.positions[f.y]-a,m.positions[f.z]-a);
        assert(mesh_positive(length_sq(n)));
        assert(dot(n,m.normals[f.x]+m.normals[f.y]+m.normals[f.z]) > 0);
    }
}

fn inspect(wood: const Mesh&, leaves: const Mesh&, t: const species::Tree&) {
    assert(t.counts == species::estimate(t.profile,t.stage,t.detail));
    assert(t.counts.wood_faces == wood.faces.len && t.counts.leaf_faces == leaves.faces.len);
    assert(t.pivot == float3_0 && t.sections[0].center == t.pivot && t.lo.y >= 0);
    assert(t.collider.mass == 0);
    match t.collider.shape {
        Sphere _ => { assert(false); },
        Box b => {
            assert(abs(t.collider.position.y-b.half.y) < 0.00001);
            assert(b.half.x >= t.sections[0].radius && b.half.z >= t.sections[0].radius);
        },
    }
    geometry(wood,t);
    geometry(leaves,t);
    var ids = dictionary<i64,bool> {};
    for b,i in t.branches {
        assert(ids.insert(b.id,true));
        assert(b.parent < i && b.vertex_count == (b.count+2)*(b.sides+1));
        if b.parent >= 0 {
            let at,tangent = species::socket(t,b.parent,b.t);
            assert(t.sections[b.first].center == at);
        } else { assert(i == 0 && b.id == 0); }
        for j in b.count {
            let point = t.sections[b.first+j];
            if j > 0 { assert(point.radius < t.sections[b.first+j-1].radius); }
            let vtx = wood.positions[b.first_vertex+j*(b.sides+1)];
            assert(abs(length(vtx-point.center)-point.radius) < 0.00001);
        }
    }
    var leaf_ids = dictionary<i64,bool> {};
    for blade in t.leaves {
        assert(leaf_ids.insert(blade.id,true));
        let root,tangent = species::socket(t,blade.branch,blade.t);
        assert(root == leaves.positions[blade.first_vertex]);
        assert(blade.vertex_count == 4 || blade.vertex_count == 11);
    }
}

fn compare(p: species::Profile) {
    var wood = Mesh {};
    var leaves = Mesh {};
    var t = species::Tree {};
    assert(species::grow(wood,leaves,t,p) == "");
    inspect(wood,leaves,t);
    let count = t.counts;
    print([count.branches,count.wood_faces,count.leaves,count.leaf_faces]);
    var other = species::Tree {};
    var bark = Mesh {};
    var crown = Mesh {};
    assert(species::grow(bark,crown,other,p) == "");
    assert(t.sections == other.sections && t.branches == other.branches);
    assert(wood.positions == bark.positions && leaves.positions == crown.positions);
    assert(species::season(crown,other,true));
    assert(crown.positions.len == 0 && crown.faces.len == 0 && other.counts.leaf_faces == 0);
    assert(t.sections == other.sections && wood.positions == bark.positions);
    assert(other.lo == other.wood_lo && other.hi == other.wood_hi);
    assert(species::season(crown,other,false) && leaves.positions == crown.positions);
    assert(t.leaves == other.leaves);
    let adult = species::Stage.Mature;
    let close = species::Detail.Close;
    assert(species::grow(bark,crown,other,p,adult,close,count.branches-1) != "");
    assert(species::grow(bark,crown,other,p,adult,close,count.branches,count.wood_faces+count.leaf_faces-1) != "");
    assert(other.counts == count && t.sections == other.sections);
    assert(species::grow(bark,crown,other,p,adult,species::Detail.Reduced) == "");
    inspect(bark,crown,other);
    assert(t.sections == other.sections && t.branches.len == other.branches.len);
    assert(other.counts.wood_faces < count.wood_faces && other.counts.leaf_faces < count.leaf_faces);
    assert(species::grow(bark,crown,other,p,species::Stage.Sapling) == "");
    inspect(bark,crown,other);
    assert(other.branches.len < t.branches.len && other.hi.y < t.hi.y);
    for small in other.branches {
        var found = false;
        for large in t.branches {
            if small.id != large.id { continue; }
            assert(small.t == large.t);
            if small.parent >= 0 { assert(other.branches[small.parent].id == t.branches[large.parent].id); }
            found = true;
            break;
        }
        assert(found);
    }
    var variant = p;
    variant.seed += 4;
    assert(species::grow(bark,crown,other,variant) == "");
    assert(bark.positions != wood.positions && crown.positions != leaves.positions);
    assert(other.counts == t.counts);
}

fn main() {
    for p in [species::oak(),species::pine(),species::willow()] { compare(p); }
    // A thick trunk and compact crown produce very short upper branches.
    // Their sweep rings must retain outward-facing triangles.
    var compact = species::pine();
    compact.spread = compact.height*0.08;
    compact.radius = compact.height*0.075;
    compact.crown_start = 0.2;
    compact.taper = 0.2;
    compact.angle = 90;
    compact.clusters = 1;
    compact.blades = 1;
    var tree = species::Tree {};
    var wood = Mesh {};
    var leaves = Mesh {};
    assert(species::grow(wood,leaves,tree,compact) == "");
    inspect(wood,leaves,tree);
    compact.form = species::Form.Weeping;
    for droop in [0.0,0.012] {
        compact.droop = droop as f32;
        assert(species::grow(wood,leaves,tree,compact) == "");
        inspect(wood,leaves,tree);
    }
    let invalid = species::Profile { bud_spacing: 0 };
    assert(species::estimate(invalid).branches == 0);
    var twigs = species::oak();
    twigs.bud_spacing *= 0.5;
    assert(species::estimate(twigs).branches > species::estimate(species::oak()).branches);
}
