import shot from "../src";
import os;

fn field() -> wind::Field {
    wind::Field { seed: 351, strength: 0.32, speed: 2, width: 1.5, turbulence: 0.65, loop_seconds: 8 }
}

fn tree_profile() -> species::Profile {
    var p = species::oak(17);
    p.spokes = 2;
    p.clusters = 3;
    p.blades = 4;
    p.twigs = 2;
    return p;
}

fn gusts() {
    let f = field();
    let x = v(2,0,0);
    let z = v(4,0,1.3);
    let y = v(6,0,0);
    assert(abs(length(wind::sample(f,x,1))-f.strength) < 0.00001);
    assert(abs(length(wind::sample(f,z,2))-f.strength) < 0.00001);
    assert(abs(length(wind::sample(f,y,3))-f.strength) < 0.00001);
    assert(wind::sample(f,x,3) == float3_0 && wind::sample(f,y,1) == float3_0);
    assert(wind::sample(f,x,1) == wind::sample(f,y,3));
    assert(wind::sample(f,y,3) == wind::sample(f,y,11));
    assert(wind::sample(f,x,-7) == wind::sample(f,x,1));
    assert(wind::sample(f,v(2,0,1e15),1) == float3_0);
    let seam = v(-4,0,1)+v(8,0,0);
    assert(wind::sample(f,seam,2) == wind::sample(f,v(4,0,1),2));
    var other = f;
    other.seed += 1;
    assert(wind::sample(f,x,1) != wind::sample(other,x,1));
    other.strength = 0;
    assert(wind::sample(other,x,1) == float3_0);
    assert(wind::motion(f,at(x),1,0).angle == 0);
    assert(length(wind::sample(f,float3_0,7.99999)-wind::sample(f,float3_0,0)) < 0.0001);
}

fn branches(t: const species::Tree&, bark: const wind::Binding&, leaf: const wind::Binding&,
            leaves: const Mesh&, m: wind::Motion) {
    for b,i in t.branches {
        let w = wind::chain(t,i);
        if b.depth == 2 { assert(w.twig.w > w.branch.w && w.branch.w > w.root.w); }
        for j in 1..b.count {
            let a = t.sections[b.first+j-1].center;
            let c = t.sections[b.first+j].center;
            let deformed = length(wind::point(a,w,m)-wind::point(c,w,m));
            assert(abs(deformed-length(c-a)) < 0.00001);
        }
        if b.parent >= 0 {
            let root,tan = species::socket(t,b.parent,b.t);
            let attached = wind::point(root,wind::chain(t,b.parent),m);
            assert(length(attached-wind::point(root,w,m)) < 0.00001);
            assert(bark.vertices[b.first_vertex] == w);
        }
    }
    for l in t.leaves {
        let root,tan = species::socket(t,l.branch,l.t);
        let at_socket = wind::point(root,wind::chain(t,l.branch),m);
        let actual = wind::point(leaves.positions[l.first_vertex],leaf.vertices[l.first_vertex],m);
        assert(length(at_socket-actual) < 0.00001);
    }
}

fn verify(m: const Mesh&, b: const wind::Binding&, xf: Transform) {
    let f = field();
    var posed = Mesh {};
    let moving = wind::motion(f,xf,1.25);
    assert(wind::deform(posed,m,b,moving));
    assert(posed.positions != m.positions);
    assert(posed.uvs1 == m.uvs1);
    for pt,i in m.positions {
        assert(length(posed.positions[i]-pt) <= b.reach*f.strength+0.00001);
        assert(abs(length(posed.normals[i])-1) < 0.00001);
    }
    let before = posed.positions[posed.positions.len-1];
    assert(wind::deform(posed,m,b,wind::motion(f,xf,0)));
    assert(m.positions == posed.positions && m.normals == posed.normals);
    assert(wind::deform(posed,m,b,wind::motion(f,xf,9.25)));
    assert(posed.positions[posed.positions.len-1] == before);
}

fn probes(out: u8[>..]&, node: i64, m: const Mesh&, b: const wind::Binding&,
          xf: Transform, response: f32, indices: const i64[:]) {
    for time in [0.0 as f32,1.0,1.25,2.0,2.25,3.0,3.25,9.0] {
        let q = wind::motion(field(),xf,time,response);
        for id in indices {
            let p = wind::point(m.positions[id],b.vertices[id],q);
            let n = wind::normal(m.normals[id],b.vertices[id],q);
            if out.len > 1 { out.push(','); }
            format(out,"[",node,",",time,",",id,",",p.x,",",p.y,",",p.z,",",
                   n.x,",",n.y,",",n.z,",",q.angle,"]");
        }
    }
}

fn main() {
    gusts();
    var wood = Mesh {};
    var leaves = Mesh {};
    var t = species::Tree {};
    let p = tree_profile();
    assert(species::grow(wood,leaves,t,p,species::Stage.Mature,species::Detail.Reduced) == "");
    for uv in wood.uvs { wood.uvs1.push(uv*0.75); }
    var bark = wind::Binding {};
    var leaf = wind::Binding {};
    assert(wind::bind_bark(bark,t,wood) && wind::bind_leaves(leaf,t,leaves));
    assert(!wind::bind_bark(bark,t,leaves));
    let first = at(v(2,0,0));
    let second = Transform { v(6,0,0),spin(v(0,1,0),0.7),v(0.8,0.8,0.8) };
    let patch = at(v(4,0,1.3));
    let moving = wind::motion(field(),first,1);
    branches(t,bark,leaf,leaves,moving);
    verify(wood,bark,first);
    verify(leaves,leaf,first);
    let trunk = t.branches[0];
    for i in trunk.sides+1 {
        assert(wind::point(wood.positions[i],bark.vertices[i],moving) == wood.positions[i]);
    }
    var close = species::Tree {};
    var tree_wood = Mesh {};
    var tree_leaves = Mesh {};
    assert(species::grow(tree_wood,tree_leaves,close,p) == "");
    for b,i in t.branches {
        let j = b.first+b.count-1;
        let a = wind::point(t.sections[j].center,wind::chain(t,i),moving);
        let q = wind::point(close.sections[j].center,wind::chain(close,i),moving);
        assert(a == q);
    }
    var blades = Mesh {};
    var clump = grass::Clump {};
    let tuft = grass::Patch { count: 16, normal: v(0.12,1,0), height: 0.7, width: 0.04 };
    assert(grass::grow(blades,clump,tuft,3) == "");
    var flex = wind::Binding {};
    assert(wind::bind_grass(flex,clump,blades));
    var full = Mesh {};
    var near = grass::Clump {};
    var near_weights = wind::Binding {};
    assert(grass::grow(full,near,tuft,7) == "" && wind::bind_grass(near_weights,near,full));
    let breeze = wind::motion(field(),patch,2);
    for b,i in clump.blades {
        for j in 2 {
            let k = b.first_vertex+j;
            assert(wind::point(blades.positions[k],flex.vertices[k],breeze) == blades.positions[k]);
        }
        let tip = b.first_vertex+b.vertex_count-1;
        let other = near.blades[i].first_vertex+near.blades[i].vertex_count-1;
        let moved = wind::point(blades.positions[tip],flex.vertices[tip],breeze);
        assert(moved != blades.positions[tip] && moved == wind::point(full.positions[other],near_weights.vertices[other],breeze));
    }
    var s = Scene {};
    let trunk_id = add_mesh(s,wood);
    let leaf_id = add_mesh(s,leaves);
    let blade_id = add_mesh(s,blades);
    let ao,err = texture_linear(s,1,1,[v(0.84,0.84,0.84)]);
    assert(err == "");
    let brown = add_material(s,Material { albedo: v(0.29,0.16,0.04),
        occlusion_texture: ao, occlusion_strength: 0.32, uv_sets: UVSets { occlusion: 1 } });
    // Godot can swap UV and UV2 on the AO-only bark but leave them in
    // glTF order on the textured variant. Both use a single binding.
    let tiled = add_material(s,Material { texture: ao,uv_scale: float2 { 2,3 },
        uv_rotation: 0.25,occlusion_texture: ao,uv_sets: UVSets { occlusion: 1 } });
    let green = add_material(s,Material { albedo: v(0.22,0.47,0.08) });
    for xf,i in [first,second] {
        instance(s,trunk_id,xf,if i == 0 { brown } else { tiled });
        instance(s,leaf_id,xf,green);
    }
    instance(s,blade_id,patch,green);
    var bundle = wind::Bundle {};
    assert(wind::register(bundle,s,trunk_id,bark) == "");
    assert(wind::register(bundle,s,leaf_id,leaf) == "");
    assert(wind::register(bundle,s,blade_id,flex) == "");
    assert(wind::register(bundle,s,trunk_id,bark) != "");
    assert(wind::save(bundle,s,field(),"build/tests/wind",[0]) != "");
    let scales: f32[5] = [1,1,0.75,0.75,1.25];
    assert(wind::save(bundle,s,field(),"build/tests/wind",scales) == "");
    var out: u8[>..] = [];
    out.push('[');
    for xf,i in [first,second] {
        probes(out,i*2,wood,bark,xf,scales[i*2],[0,97,wood.positions.len-5]);
        probes(out,i*2+1,leaves,leaf,xf,scales[i*2+1],[0,3,leaves.positions.len-1]);
    }
    probes(out,4,blades,flex,patch,scales[4],[0,6,blades.positions.len-1]);
    out.push(']');
    assert(write_file_atomic("build/tests/wind-probes.json",out));
    let parent = add_node(s,-1,Transform { scale:v(1,2,1) });
    add_node(s,parent,first,"bark",0);
    assert(wind::save(bundle,s,field(),"build/tests/wind-bad-parent") != "");
    s.nodes.clear();
    s.positions[0].y += 1;
    assert(wind::save(bundle,s,field(),"build/tests/wind") != "");
    s.positions.clear();
    assert(wind::save(bundle,s,field(),"build/tests/wind") != "");
}
