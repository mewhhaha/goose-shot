import shot from "../src";
import pinna_finish from "../bench";

fn topology(m: const cage::Model&) {
    var report = retopo::Report {};
    assert(retopo::audit(report,m) == "");
    assert(m.points.len == 132 && m.faces.len == 120 && m.edges.len == 252);
    assert(report.openings == 2 && report.boundary_edges == 24);
    assert(report.inconsistent_edges == 0 && report.nonmanifold_edges == 0);
    for row in 4..7 {
        var selected = cage::Selection {};
        let seed = cage::Pair { row*12,row*12+1 };
        assert(cage::select_loop(selected,m,seed) == "" && selected.edges.len == 12);
        for edge in selected.edges {
            assert(edge.a/12 == row && edge.b/12 == row);
        }
    }
}

fn imported(path: const u8[:], low: const Mesh&, layout: const unwrap::Layout&,
            pose: const cage::Model&, time: f32, weight: f32) {
    var s = Scene {};
    assert(load_scene_at(s,path,0,time) == "");
    assert(s.instances.len == 1 && s.textures.len == 3);
    let mesh = s.meshes[s.instances[0].mesh];
    assert(mesh.has_uv1 && mesh.face_count == 960 && mesh.vertex_count == 572);
    let material = s.materials[s.instances[0].material];
    assert(material.texture >= 0 && material.normal_texture >= 0 && material.metallic_roughness_texture >= 0);
    assert(material.uv_sets.base_color == 1 && material.uv_sets.normal == 1 && material.uv_sets.metallic_roughness == 1);
    var raw = Mesh {};
    var render = cage::RenderMap {};
    assert(cage::triangulate(raw,render,pose) == "");
    var gold = 0;
    var cloth = 0;
    for id,i in layout.source {
        let logical = render.vertices[id];
        let expected = lerp(low.positions[i],pose.points[logical],weight);
        let dst = mesh.first_vertex+i;
        assert(distance(s.positions[dst],expected) < 0.000002);
        assert(distance(s.uvs1[dst],low.uvs1[i]) < 0.000002);
        let orm = texture::sample(s,material.metallic_roughness_texture,s.uvs1[dst],float3_0);
        if orm.z > 0.6 && orm.y < 0.36 { gold++; }
        if orm.z < 0.1 && orm.y > 0.54 { cloth++; }
    }
    assert(gold > 8 && cloth > 200);
}

fn route(base: cage::Model&, other: const cage::Model&, world: const World&, tree: const Tree&) {
    topology(base);
    let clay0 = tree.nodes.len > 0;
    let stem = if clay0 { "build/tests/pinna-clay" } else { "build/tests/pinna-polygon" };
    var stack = multires::Stack {};
    pinna::layers(stack,base,world,tree);
    assert(multires::matches(stack,other) && stack.layers.len == 2);
    assert(stack.layers[0].level == 2 && stack.layers[1].level == 3);
    if clay0 { assert(stack.layers[0].count > 1600); }
    var bent = cage::Model {};
    let bound = pinna::flex(bent,base,stack);
    assert(bound > 0.3 && bound < 0.32);
    assert(bent.triangles == base.triangles);
    var smooth = cage::Model {};
    var ridged = cage::Model {};
    assert(multires::evaluate(ridged,bent,stack,3) == "");
    assert(multires::gain(stack,3,0));
    assert(multires::evaluate(smooth,bent,stack,3) == "");
    assert(multires::gain(stack,3,1));
    assert(ridged.triangles.len == 15360);
    assert(abs(distance(smooth.points[60],ridged.points[60])-0.036) < 0.000002);

    pinna::artwork(base);
    pinna::artwork(bent);
    let project = str(stem,".mres");
    assert(multires::save(stack,base,project) == "");
    var restored = cage::Model {};
    var layers = multires::Stack {};
    assert(multires::load(layers,restored,project) == "");
    assert(restored.points == base.points && restored.corners == base.corners && layers.details == stack.details);
    var low = Mesh {};
    var deltas: rig::Delta[>..] = [];
    var result = normal_bake::Result {};
    var layout = unwrap::Layout {};
    pinna::transfer(low,deltas,result,layout,restored,bent,layers);
    assert(layout.charts.len == 1 && layout.peak < 1.65 && layout.source.len == 572);
    assert(result.stats.hits > 82000 && result.stats.missed == 0 && result.stats.degenerate_uv == 0);
    assert(result.stats.peak_distance > 0.03 && result.stats.peak_distance < 0.06);
    let path = str(stem,".glb");
    pinna::publish(path,low,deltas,result);
    var pose = cage::Model {};
    assert(multires::evaluate(pose,bent,layers,1) == "");
    imported(path,low,layout,pose,1,1);
    imported(path,low,layout,pose,0.38,0.5);
    imported(path,low,layout,pose,1.92,0);
    pinna::widen(restored);
    assert(abs(restored.points[60].z-1.11*base.points[60].z) < 1e-6);
    assert(restored.points[0] == base.points[0] && multires::matches(layers,restored));
    assert(pinna::flex(bent,restored,layers) > 0.3);
    print(path," projected area bound ",bound," covered ",result.stats.hits," misses ",result.stats.missed);
}

fn main() {
    // Both endpoints face forward, but this interpolation turns inside out.
    let u = v(1,0,0);
    let w = v(0,1,0);
    assert(abs(pinna::minimum(u,w,u*(-2),w*(-0.5))+0.125) < 1e-6);
    assert(pinna::minimum(u,w,u,w) == 1);
    var polygon = cage::Model {};
    var half = cage::Model {};
    pinna::polygon(polygon,half);
    assert(half.points.len == 63 && half.faces.len == 48);
    for row in 11 {
        for col in 1..6 {
            let a = polygon.points[row*12+col];
            let b = polygon.points[row*12+12-col];
            assert(distance(a,v(-b.x,b.y,b.z)) < 0.000001);
        }
    }
    var session = clay::Session {};
    var high = Mesh {};
    pinna::sculpt(session,high);
    assert(session.cursor == 5 && high.faces.len > 25000);
    assert(clay::save(session,"build/tests/pinna.clay") == "");
    var replay = clay::Session {};
    assert(clay::load(replay,"build/tests/pinna.clay") == "");
    assert(clay::undo(replay) && replay.distance != session.distance);
    assert(clay::redo(replay) && replay.distance == session.distance);
    var world = World {};
    var tree = Tree {};
    var sculpt = cage::Model {};
    assert(retopo::reference(world,tree,high) == "");
    let report = pinna::guides(sculpt,world,tree);
    assert(report.locked == 60 && report.max_vertex < 0.00001);
    assert(report.max_deviation < 0.042 && report.rms_deviation < 0.012);
    assert(sculpt.points != polygon.points && sculpt.faces == polygon.faces && sculpt.corners == polygon.corners);
    var empty = World {};
    var no_tree = Tree {};
    route(polygon,sculpt,empty,no_tree);
    route(sculpt,polygon,world,tree);
}
