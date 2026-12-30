import qa from "../src";
import qa.mesh;
import qa.subjects;
import json;

fn setup(s: Scene&) {
    // At z=0 the image covers [-2,2] in both axes. One unit spans 25 px.
    s.camera = Camera { eye: v(0,0,2), aim: float3_0, fov: 90.0, near: 0.1 };
    var m = Mesh {};
    panel(m);
    let id = add_mesh(s,m);
    instance(s,id,Transform {},Material {});
}

fn check_json(q: const qa::State&) {
    var line: u8[>..] = [];
    qa::format_frame(line,q);
    var r = json::reader(line);
    json::skip(r);
    assert(json::finish(r));
    assert(q.findings.len == q.current.issues);
    line.clear();
    qa::format_summary(line,q);
    var summary = json::reader(line);
    json::skip(summary);
    assert(json::finish(summary));
}

fn check_motion() {
    var s = Scene {};
    setup(s);
    var q = qa::State {};
    let cam = view(s.camera,100,100);
    qa::check(q,s,cam,1);
    assert(q.previous_frame == -1 && q.jump_px == 15.0 && q.current.issues == 0);
    check_json(q);

    // A 20-pixel move over three frames is below the default jump limit.
    s.instances[0].transform = at(v(0.8,0,0));
    qa::check(q,s,cam,4);
    assert(q.previous_frame == 1 && q.current.issues == 0);
    s.instances[0].transform = at(v(1.6,0,0));
    qa::check(q,s,cam,5);
    assert(q.current.edge == 1 && q.current.jumps == 1);
    match q.findings[0].issue {
        Edge e => { assert(abs(e.clearance_px + 2.5) < 0.001); },
        _ => { abort("missing frame edge"); },
    }
    match q.findings[1].issue {
        Jump j => { assert(abs(j.px_per_frame - 20.0) < 0.001 && j.distance_px == j.px_per_frame); },
        _ => { abort("missing jump"); },
    }
    check_json(q);
    s.instances[0].transform = at(v(3,0,0));
    qa::check(q,s,cam,6);
    assert(q.current.offscreen == 1 && q.current.visibility == 1 && q.current.issues == 2);
    check_json(q);
    s.instances[0].transform = at(v(0,0,1.99));
    qa::check(q,s,cam,7);
    assert(q.current.near == 1 && q.current.offscreen == 1 && q.current.issues == 2);
    check_json(q);
    s.instances[0].transform = Transform {};
    qa::check(q,s,cam,8);
    assert(q.current.visibility == 1 && q.current.issues == 1);
    qa::check(q,s,cam,9,qa::Settings { margin_px: 38 });
    assert(q.current.edge == 1);

    // A camera move also changes the measured center of a stationary subject.
    s.camera.eye.x = 0.8;
    s.camera.aim.x = 0.8;
    let moved = view(s.camera,100,100);
    qa::check(q,s,moved,10);
    assert(q.current.jumps == 1);
    let t = q.total;
    assert(t.frames == 8 && t.checked == 8 && t.ignored == 0 && t.issues == 9);
    assert(t.near == 1 && t.offscreen == 2 && t.edge == 2 && t.jumps == 2 && t.visibility == 2);
    qa::check(q,s,cam,11,qa::Settings { jump_px: 0 });
    assert(q.current.issues == 0);
    qa::check(q,s,moved,4);
    assert(q.previous_frame == -1 && q.current.issues == 0);
    let resized = view(s.camera,240,120);
    qa::check(q,s,resized,5);
    assert(q.previous_frame == -1 && q.jump_px == 18.0 && q.current.issues == 0);
}

fn check_backgrounds() {
    var s = Scene {};
    setup(s);
    var floor = Mesh {};
    plane(floor,180,180);
    let id = add_mesh(s,floor);
    instance(s,id,at(v(0,-0.75,0)),Material {});
    var q = qa::State {};
    let cam = view(s.camera,100,100);
    qa::check(q,s,cam,0);
    assert(q.current.issues == 0 && q.current.checked == 1 && q.current.ignored == 1);

    // The subject now spans the entire viewport with all vertices outside.
    s.instances[0].transform.scale = v(-8.0,8,1);
    qa::check(q,s,cam,1);
    assert(q.current.edge == 1 && q.current.issues == 1 && q.current.ignored == 1);
    qa::check(q,s,cam,2,qa::Settings { include_large: true });
    assert(q.current.checked == 2 && q.current.ignored == 0 && q.current.near == 1);
    qa::check(q,s,cam,3,qa::Settings { object: 1 });
    assert(q.current.checked == 1 && q.current.ignored == 0 && q.current.near == 1);
    assert(q.findings[0].object == 1);

    // A large out-of-range ID still needs just one slot in the history.
    for i in 4..6 {
        qa::check(q,s,cam,i,qa::Settings { object: 2147483647 });
        assert(q.history.len == 1 && q.current.offscreen == 1 && q.current.issues == 1);
        match q.findings[0].issue {
            Offscreen o => { assert(o.reason == qa::Reason.Missing); },
            _ => { abort("missing requested object"); },
        }
        check_json(q);
    }
}

fn check_spawns() {
    var s = Scene {};
    setup(s);
    let cam = view(s.camera,100,100);
    var q = qa::State {};
    var selected = qa::State {};
    let settings = qa::Settings { object: 1 };
    qa::check(q,s,cam,0);
    instance(s,0,at(v(0.75,0,0)),Material {});
    qa::check(q,s,cam,1);
    qa::check(selected,s,cam,1,settings);
    assert(q.current.visibility == 1 && q.findings[0].object == 1);
    assert(selected.current.issues == 0);
    s.instances.pop();
    qa::check(q,s,cam,2);
    qa::check(selected,s,cam,2,settings);
    assert(q.current.visibility == 1 && q.current.issues == 1 && q.findings[0].object == 1);
    assert(selected.current.visibility == 1 && selected.current.offscreen == 1);
    qa::check(q,s,cam,3);
    assert(q.current.issues == 0 && q.current.checked == 1);
}

fn check_transform() {
    var s = Scene {};
    setup(s);
    let cam = view(s.camera,100,100);
    var q = qa::State {};
    // Scale locally before rotating a quarter turn. The projected vertical
    // half-extent becomes 25 px, placing the top 7.5 px beyond the image.
    s.instances[0].transform = Transform {
        translation: v(0,1.3,0), rotation: floatq { 0,0,2,2 }, scale: v(-2.0,1,1)
    };
    qa::check(q,s,cam,0);
    assert(q.current.edge == 1 && q.current.issues == 1);
    match q.findings[0].issue {
        Edge e => { assert(abs(e.clearance_px + 7.5) < 0.001); },
        _ => { abort("missing rotated edge"); },
    }
    s.instances[0].transform.translation.y = 0.5;
    qa::check(q,s,cam,2,qa::Settings { jump_px: 9.0 });
    assert(q.current.jumps == 1 && q.current.issues == 1);
    match q.findings[0].issue {
        Jump j => { assert(abs(j.distance_px - 20) < 0.001 && abs(j.px_per_frame - 10) < 0.001); },
        _ => { abort("missing average speed"); },
    }
}

fn check_frustum() {
    var s = Scene {};
    setup(s);
    var q = qa::State {};
    let cam = view(s.camera,100,100);
    // The triangle bounds overlap the top right corner, but all points of
    // the triangle lie on the outside of a diagonal separating line.
    var tri = Mesh {};
    for p in [v(1.5,4,0),v(4,1.5,0),v(4,4,0)] { mesh_vertex(tri,p,v(0,0,1),float2_0); }
    mesh_face(tri,0,1,2);
    let id = add_mesh(s,tri);
    s.instances[0].mesh = id;
    qa::check(q,s,cam,0);
    assert(q.current.offscreen == 1 && q.current.issues == 1);
    let base = s.meshes[id].first_vertex;
    s.positions[base] = v(-4.0,3,0);
    qa::check(q,s,cam,1);
    assert(q.current.edge == 1 && q.current.visibility == 1 && q.current.issues == 2);

    // One point behind the camera and two outside the sides. After near
    // clipping the triangle crosses the middle of the image.
    s.positions[base] = v(-3.0,-1.0,0);
    s.positions[base+1] = v(3,-1.0,0);
    s.positions[base+2] = v(0,1,3);
    qa::check(q,s,cam,2);
    assert(q.current.near == 1 && q.current.issues == 1 && q.history[0].visible);
    // A finite transform can still overflow when projected. The report
    // must contain a usable JSON record in this case too.
    s.instances[0].transform = at(v(1e38,0,0));
    qa::check(q,s,cam,3);
    assert(q.current.offscreen == 1 && q.current.visibility == 1);
    match q.findings[0].issue {
        Offscreen o => { assert(o.reason == qa::Reason.Nonfinite); },
        _ => { abort("missing projection overflow"); },
    }
    check_json(q);
}

fn check_subjects() {
    var s = Scene {};
    setup(s);
    var index = subject::Index {};
    let group = add_node(s,-1,Transform {},"Group");
    add_node(s,group,Transform {},"",0);
    assert(subject::index_scene(index,s) == "");
    assert(subject::resolve(index,s,"/Group") == 0);
    instance(s,0,Transform {},Material {});
    add_node(s,group,Transform {},"",1);
    assert(subject::index_scene(index,s) == "");
    assert(subject::resolve(index,s,"/Group") == -2);

    // Rebuilding an index must drop bindings that disappeared.
    s.nodes.clear();
    assert(subject::index_scene(index,s) == "");
    assert(subject::resolve(index,s,"Group") == -1);

    var q = qa::State {};
    let cam = view(s.camera,100,100);
    qa::check(q,s,cam,0);
    qa::check_slot(q,s,cam,1,qa::Settings {},1,"A");
    assert(q.previous_frame == -1 && q.current.checked == 1);
    qa::check_slot(q,s,cam,2,qa::Settings {},0,"A");
    assert(q.previous_frame == 1);
    qa::check_slot(q,s,cam,3,qa::Settings {},0,"B");
    assert(q.previous_frame == -1);
}

fn main() {
    check_subjects();
    check_motion();
    check_backgrounds();
    check_spawns();
    check_transform();
    check_frustum();
    print("shot QA tests passed");
}
