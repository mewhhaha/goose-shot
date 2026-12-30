import shot from "../src";
import bracket from "../bench";

fn same(a: const Mesh&, b: const Mesh&) -> bool {
    a.positions == b.positions && a.faces == b.faces && a.normals == b.normals &&
    a.uvs == b.uvs && a.uvs1 == b.uvs1 && a.colors == b.colors
}

fn topology(m: const Mesh&, expected: i64 = 0) {
    var ids: i32[>..] = [];
    var points: shell::Point[>..] = [];
    points.resize(m.positions.len,shell::Point {});
    assert(shell::topology(m,ids,points) == "");
    var boundary = 0;
    for p in points { if p.next >= 0 { boundary++; } }
    assert(boundary == expected);
    var volume: f64 = 0;
    for f in m.faces {
        let a = m.positions[f.x];
        let b = m.positions[f.y];
        let c = m.positions[f.z];
        let n = cross(b-a,c-a);
        let shade = m.normals[f.x]+m.normals[f.y]+m.normals[f.z];
        assert(length(n) > 0 && dot(n,shade) > 0);
        volume += dot(a,n);
    }
    if expected == 0 { assert(volume > 0); }
}

fn measured() {
    var r = bevel::Report {};
    var source = Mesh {};
    var shape = Mesh {};
    var slots: i64[>..] = [];
    bracket::build(source,slots);
    asset::copy_part(shape,source,asset::whole_mesh(source));
    let width: f32 = 0.065;
    assert(bevel::apply(shape,r,bevel::Settings { width,2,0 },[],slots) == "");
    assert(r.selected.len == 18 && shape.faces.len == 164 && r.faces.len == 164);
    topology(shape);
    var panels = 0;
    var strips = 0;
    var corners = 0;
    var measured = 0;
    var notch = false;
    var outer = false;
    var seam = false;
    for role,i in r.faces {
        let f = shape.faces[i];
        let n = source.normals[source.faces[role.source].x];
        assert(role.material == slots[role.source]);
        if role.kind == bevel::Kind.Panel {
            panels++;
            for id in [f.x,f.y,f.z] {
                assert(length(shape.normals[id]-n) < 0.000001);
                let q = shape.positions[id];
                let uv = shape.uvs[id];
                let tint = shape.colors[id];
                assert(abs(tint.x-0.81-0.12*uv.y) < 0.000001);
                assert(abs(tint.y-0.89-0.10*uv.x) < 0.000001);
                if n.z != 1 { continue; }
                assert(q.z == 0.34);
                assert(length(uv-float2 { 0.5+q.x*0.5,0.5-q.y*0.5 }) < 0.000001);
                assert(length(uv*0.25-shape.uvs1[id]) < 0.000001);
                if length(q-v(-0.86+width,-0.82+width,0.34)) < 0.000001 { outer = true; }
                if length(q-v(-0.50-width,-0.48-width,0.34)) < 0.000001 { notch = true; }
            }
        } else if role.kind == bevel::Kind.Strip {
            strips++;
            let origin = source.positions[role.edge.a];
            let axis = normalize(source.positions[role.edge.b]-origin);
            for id in [f.x,f.y,f.z] {
                let p = shape.positions[id];
                let normal = shape.normals[id];
                if normal == n {
                    assert(abs(length(cross(p-origin,axis))-width) < 0.000001);
                    measured++;
                } else {
                    assert(abs(dot(normal,n)-sqrt(0.5)) < 0.000001);
                    if role.material != 1 { continue; }
                    for other,k in r.faces {
                        if other.kind != bevel::Kind.Strip || other.material != 0 { continue; }
                        let q = shape.faces[k];
                        for j in [q.x,q.y,q.z] {
                            if shape.positions[j] == p && shape.normals[j] == normal &&
                               shape.uvs1[id] != shape.uvs1[j] && shape.uvs[id] != shape.uvs[j] {
                                seam = true;
                            }
                        }
                    }
                }
            }
        } else { corners++; }
    }
    assert(outer && notch && seam);
    assert(panels == 20 && strips == 72 && corners == 72 && measured == 108);
    var scene = Scene {};
    for slot in 2 {
        var piece = Mesh {};
        assert(bevel::part(piece,shape,r,slot) == "");
        assert(piece.uvs1.len == piece.positions.len && piece.colors.len == piece.positions.len);
        let tint = if slot == 0 { v(0.45,0.55,0.57) } else { v(0.05,0.4,0.62) };
        instance(scene,add_mesh(scene,piece),Transform {},Material { albedo: tint });
    }
    assert(save_scene(scene,"build/tests/bevel.glb") == "");
    var loaded = Scene {};
    assert(load_scene(loaded,"build/tests/bevel.glb") == "");
    assert(loaded.faces.len == shape.faces.len && loaded.instances.len == 2);
    assert(loaded.instances[0].material != loaded.instances[1].material);
    assert(loaded.uvs1 == scene.uvs1 && loaded.colors == scene.colors);
    assert(loaded.positions == scene.positions);
    for n,i in loaded.normals { assert(length(n-scene.normals[i]) < 0.000001); }
    var original = Mesh {};
    asset::copy_part(original,shape,asset::whole_mesh(shape));
    assert(bevel::part(shape,source,r,0) != "" && same(shape,original));
    assert(bevel::part(source,shape,r,5) != "");
    print("L bracket, ",measured," strip corners at setback ",width,", ",panels," flat panels, ",shape.faces.len," triangles");
}

fn rejected() {
    var r = bevel::Report {};
    var m = Mesh {};
    var slots: i64[>..] = [];
    bracket::build(m,slots);
    var before = Mesh {};
    asset::copy_part(before,m,asset::whole_mesh(m));
    let cfg = bevel::Settings { 0.1,2 };
    for key in [cage::Pair { 0,3 },cage::Pair { 0,0 },cage::Pair { 0,41 }] {
        assert(bevel::apply(m,r,cfg,[key],slots) != "");
        assert(r.failed_edge == key && same(m,before));
    }
    assert(bevel::apply(m,r,cfg,[cage::Pair { 0,1 },cage::Pair { 1,0 }]) != "");
    assert(bevel::apply(m,r,cfg,[],slots[..4]) != "");
    for bad in [bevel::Settings { 0 },bevel::Settings { 1,0 },bevel::Settings { 1,129 },
                bevel::Settings { 1,2,181 },bevel::Settings { 1,2,90,-2 }] {
        assert(bevel::apply(m,r,bad) != "");
    }
    assert(bevel::apply(m,r,bevel::Settings { 0.19 }) != "");
    assert(r.failed_edge.a >= 0 && r.failed_face >= 0 && r.faces.len == 0 && same(m,before));
    assert(bevel::apply(m,r,bevel::Settings { 0.1,2,110 },[],slots) == "");
    assert(r.selected.len == 0 && r.faces.len == 20 && same(m,before));
    // A small wall in the notch catches an otherwise valid fillet.
    rectangle(m,v(-0.478,-0.458,0),v(0.031,0,0),v(0,0.031,0));
    asset::copy_part(before,m,asset::whole_mesh(m));
    assert(bevel::apply(m,r,cfg) == "bevel intersects a neighboring surface");
    assert(r.failed_edge.a >= 0 && r.failed_face >= 20 && same(m,before));
}

fn choices() {
    var r = bevel::Report {};
    for steps in [1,2,5,12] {
        var shape = Mesh {};
        var slots: i64[>..] = [];
        bracket::build(shape,slots);
        assert(bevel::apply(shape,r,bevel::Settings { 0.065,steps,30,2 },[],slots) == "");
        assert(r.selected.len == 18 && shape.faces.len == 20+72*steps);
        for f in r.faces {
            if f.kind == bevel::Kind.Panel { assert(f.material == slots[f.source]); }
            else { assert(f.material == 2); }
        }
        topology(shape);
        var single = Mesh {};
        slots.clear();
        bracket::build(single,slots);
        // Same edge as 3,9 through two separate side-panel render indices.
        let error = bevel::apply(single,r,bevel::Settings { 0.065,steps },[cage::Pair { 24,25 }]);
        assert(error == "" && r.selected.len == 1);
        topology(single);
        var m = Mesh {};
        box(m,float3_1);
        assert(bevel::apply(m,r,bevel::Settings { 0.1,steps,90 }) == "");
        assert(r.selected.len == 12 && m.uvs1.len == 0 && m.colors.len == 0);
        topology(m);
        var one = Mesh {};
        box(one,float3_1);
        assert(bevel::apply(one,r,bevel::Settings { 0.1,steps },[cage::Pair { 0,1 }]) == "");
        assert(r.selected.len == 1 && one.faces.len == 12+4*steps);
        topology(one);
        var two = Mesh {};
        box(two,float3_1);
        assert(bevel::apply(two,r,bevel::Settings { 0.1,steps },[cage::Pair { 0,1 },cage::Pair { 0,2 }]) == "");
        assert(r.selected.len == 2 && two.faces.len == 12+6*steps);
        topology(two);
        var sheet = Mesh {};
        rectangle(sheet,v(0,0.5,0),v(1,0,0),v(0,1,0));
        rectangle(sheet,v(0,0,0.5),v(1,0,0),v(0,0,-1));
        assert(bevel::apply(sheet,r,bevel::Settings { 0.1,steps,90 }) == "");
        assert(r.selected.len == 1 && sheet.faces.len == 4+2*steps);
        topology(sheet,6+2*steps);
    }
}

fn precision_and_junctions() {
    var r = bevel::Report {};
    var cube = Mesh {};
    box(cube,float3_1);
    for angle in [90 as f32,90.01] {
        var m = Mesh {};
        let rotation = spin(normalize(v(1,2,3)),0.017453293);
        assert(append_transformed(m,cube,Transform { rotation:rotation }) == "");
        assert(bevel::apply(m,r,bevel::Settings { 0.1,2,angle }) == "");
        assert(r.selected.len == (if angle == 90 { 12 } else { 0 }));
        topology(m);
    }
    var far = Mesh {};
    assert(append_transformed(far,cube,at(rgb(500000))) == "");
    var original = Mesh {};
    asset::copy_part(original,far,asset::whole_mesh(far));
    assert(bevel::apply(far,r,bevel::Settings { 0.1 }) == "bevel width below coordinate precision");
    assert(r.failed_edge.a >= 0 && same(far,original));
    // A partial high-valence selection reports its edge and remains editable.
    var m = Mesh {};
    uv_sphere(m,1,7,2);
    asset::copy_part(original,m,asset::whole_mesh(m));
    let edge = cage::Pair { m.faces[0].x,m.faces[0].y };
    let cfg = bevel::Settings { 0.06,2,0 };
    assert(bevel::apply(m,r,cfg,[edge]) != "" && r.failed_edge.a >= 0 && same(m,original));
    assert(bevel::apply(m,r,cfg) == "" && r.selected.len == 21);
    topology(m);
}

fn main() {
    measured();
    rejected();
    choices();
    precision_and_junctions();
}
