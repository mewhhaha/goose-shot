import shot from "../src";

fn same(a: const Mesh&, b: const Mesh&) {
    assert(a.positions == b.positions && a.faces == b.faces && a.normals == b.normals);
    assert(a.uvs == b.uvs && a.uvs1 == b.uvs1 && a.colors == b.colors);
}

fn xy(a: float2,b: float2) -> f32 { a.x*b.y-a.y*b.x }

// Walk every texel on all six sides using the reimported positions, UVs,
// triangle indices and image. Compare to the original procedural function.
fn inspect_wood(scene: const Scene&, layout: const unwrap::Layout&, wood: Pattern) {
    let instance = scene.instances[0];
    let material = scene.materials[instance.material];
    let xf = instance.transform;
    assert(material.uv_sets.base_color == 1 && scene.meshes[instance.mesh].has_uv1);
    var counts: i64[6] = [0;6];
    for y in 128 {
        for x in 128 {
            let q = float2 { (x+0.5)/128,(y+0.5)/128 };
            var owner: i32 = -1;
            for f,i in scene.faces {
                let a = scene.uvs1[f.x];
                let u = scene.uvs1[f.y]-a;
                let v0 = scene.uvs1[f.z]-a;
                let d = xy(u,v0);
                assert(d < 0);
                let b = xy(q-a,v0)/d;
                let c = xy(u,q-a)/d;
                if b < 0 || c < 0 || b+c > 1 { continue; }
                let chart = layout.island[i];
                if owner >= 0 { assert(owner == chart); continue; }
                owner = chart;
                counts[chart]++;
                let p = scene.positions[f.x]*(1-b-c)+scene.positions[f.y]*b+scene.positions[f.z]*c;
                let world = rotate(xf.rotation,p*xf.scale)+xf.translation;
                let expected = texture::pattern(wood,q,world);
                let actual = material_color(scene,material,q,world);
                assert(length(expected-actual) < 0.009);
            }
        }
    }
    for count in counts { assert(count == 36*36); }
}

fn cube() {
    var m = Mesh {};
    box(m,float3_1);
    var original = Mesh {};
    asset::copy_part(original,m,asset::whole_mesh(m));
    let cfg = unwrap::Settings { width:128,height:128,density:36,gutter:4 };
    var out = unwrap::Layout {};
    assert(unwrap::pack(m,out,cfg) == "");
    assert(out.charts.len == 6 && out.peak < 1.00001 && m.uvs == original.uvs && m.faces == original.faces);
    for a,i in out.charts {
        assert(a.faces == 2 && a.area == 1 && length(a.extent-double2 { 36,36 }) < 1e-8);
        assert(a.origin.x >= 2 && a.origin.y >= 2 && a.origin.x+36 <= 126 && a.origin.y+36 <= 126);
        for b in out.charts[..i] {
            let delta = a.origin-b.origin;
            assert(max(abs(delta.x),abs(delta.y)) >= 40);
        }
    }
    var again = unwrap::Layout {};
    assert(unwrap::pack(original,again,cfg) == "");
    same(m,original);
    assert(again.island == out.island && again.source == out.source && again.charts == out.charts);
    assert(unwrap::pack(original,again,cfg) != "");
    same(m,original);

    var scene = Scene {};
    let wood = Pattern { kind: PatternKind.Wood,seed: 31,a: v(0.13,0.03,0.01),b: v(0.83,0.48,0.19) };
    let id = pattern_texture(scene,wood);
    let xf = Transform { v(-0.2,0.5,0.1),spin(v(0,1,0),0.24),float3_1 };
    instance(scene,add_mesh(scene,m),xf,Material { albedo: float3_1,texture: id,uv_sets: UVSets { base_color: 1 } });
    let baked,err = bake_texture(scene,0,128,128,2);
    assert(err == "" && baked == 1);
    let path = "build/tests/wood-atlas.glb";
    assert(save_scene(scene,path) == "");
    var reloaded = Scene {};
    assert(load_scene(reloaded,path) == "");
    assert(reloaded.uvs == m.uvs && reloaded.uvs1 == m.uvs1 && reloaded.faces == m.faces);
    inspect_wood(reloaded,out,wood);
}

fn variants() {
    var m = Mesh {};
    panel(m);
    var layout = unwrap::Layout {};
    assert(unwrap::pack(m,layout,unwrap::Settings { width:128,height:128,density:32 }) == "");
    var s = Scene {};
    let mesh = add_mesh(s,m);
    let map = pattern_texture(s,Pattern { kind: PatternKind.Wood });
    let wood = add_material(s,Material { texture:map,uv_sets:UVSets { base_color:1 } });
    assert(name_material(s,wood,"Oak") == "");
    instance(s,mesh,Transform {},wood);
    instance(s,mesh,at(v(2,0,0)),Material {});
    assert(add_variant(s,"Wood") == "" && bind_variant(s,1,"Wood",wood) == "");
    assert(select_variant(s,"Wood") == "");
    let bad,err = bake_texture(s,1,128,128);
    assert(err != "" && bad == -1 && s.textures.len == 1 && s.texels.len == 0 && s.materials.len == 2);
    assert(select_variant(s,"") == "");
    let baked,ok = bake_texture(s,0,128,128);
    let id = s.instances[0].material;
    assert(ok == "" && baked == 1 && id != wood && material_name(s,id) == "Oak");
    assert(s.materials[id].texture == baked && s.materials[wood].texture == map);
    assert(select_variant(s,"Wood") == "" && s.instances[1].material == wood);
}

fn seam() {
    var m = Mesh {};
    panel(m);
    for i in m.positions.len {
        m.colors.push(float4 { i*0.25,0.13,0.76,1 });
        m.uvs1.push(m.uvs[i]*0.5);
    }
    var before = Mesh {};
    asset::copy_part(before,m,asset::whole_mesh(m));
    var out = unwrap::Layout {};
    assert(unwrap::pack(m,out,unwrap::Settings { target: 0 }) != "");
    same(m,before);
    let replace = unwrap::Settings { target: 0,replace: true };
    assert(unwrap::pack(m,out,replace,[unwrap::Seam { 1,2 }]) == "");
    assert(out.charts.len == 2 && m.positions.len == 6 && out.source.len == 6);
    for source,i in out.source {
        assert(m.positions[i] == before.positions[source] && m.normals[i] == before.normals[source]);
        assert(m.uvs1[i] == before.uvs1[source] && m.colors[i] == before.colors[source]);
    }
    for f,i in m.faces {
        assert((int3 { out.source[f.x],out.source[f.y],out.source[f.z] }) == before.faces[i]);
    }
    assert(unwrap::pack(before,out,unwrap::Settings { replace: true },[unwrap::Seam { 1,2 }]) == "");
    assert(before.positions.len == 6 && before.uvs1.len == 6 && before.colors == m.colors);
}

fn curved() {
    var tube = Mesh {};
    cylinder(tube,0.4,1,16,true);
    var out = unwrap::Layout {};
    assert(unwrap::pack(tube,out,unwrap::Settings {},[unwrap::Seam { 0,17 }]) == "");
    assert(out.charts.len == 3 && out.peak < 1.00001);
    let span = out.charts[0].extent;
    let chord = length(tube.positions[1]-tube.positions[0]);
    assert(abs(max(span.x,span.y)-16*64*chord) < 0.0001);
    assert(abs(min(span.x,span.y)-64) < 0.0001);
    assert(length(tube.uvs1[0]-tube.uvs1[16]) > 0.25);
    // A nondevelopable cap exercises the conformal solve and scale checks.
    var dome = Mesh {};
    mesh_vertex(dome,v(0,0.4,0),v(0,1,0),float2_0);
    for i in 12 {
        let t = (PI*i/6) as f32;
        mesh_vertex(dome,v(trig::cos(t),0,-trig::sin(t)),v(0,1,0),float2_0);
        mesh_face(dome,0,i+1,(i+1)%12+1);
    }
    let bad = unwrap::pack(dome,out,unwrap::Settings { distortion: 1.01 });
    assert(bad != "" && out.failed_face >= 0 && out.peak > 1.01 && dome.uvs1.len == 0);
    assert(unwrap::pack(dome,out,unwrap::Settings {}) == "");
    assert(out.charts.len == 1 && out.peak < 1.1 && out.peak > 1.02);
}

fn packing() {
    var m = Mesh {};
    rectangle(m,float3_0,v(0.5,0,0),v(0,2,0));
    var cfg = unwrap::Settings { width: 32,height: 100,density: 40,rotate: false };
    var out = unwrap::Layout {};
    assert(unwrap::pack(m,out,cfg) != "" && out.failed_chart == 0);
    cfg.rotate = true;
    assert(unwrap::pack(m,out,cfg) == "" && out.charts.len == 1 && out.charts[0].rotated);
    assert(abs(length((m.uvs1[1]-m.uvs1[0])*float2 { 32,100 })-20) < 0.00001);
    // Opening this pleated fan at one edge still leaves over 360 degrees
    // of intrinsic angle around the center. Its unfolded faces overlap.
    var pleats = Mesh {};
    mesh_vertex(pleats,float3_0,v(0,1,0),float2_0);
    for i in 12 {
        let t = (PI*i/6) as f32;
        let y: f32 = if i%2 == 0 { 0.8 } else { -0.8 };
        mesh_vertex(pleats,v(trig::cos(t),y,-trig::sin(t)),v(0,1,0),float2_0);
        if i > 0 { mesh_face(pleats,0,i,i+1); }
    }
    let err = unwrap::pack(pleats,out,unwrap::Settings { angle: 180 });
    assert(err == "overlap within UV island, add seams or reduce split angle");
    assert(out.failed_face >= 0 && out.failed_chart == 0 && pleats.uvs1.len == 0);
    assert(unwrap::pack(pleats,out,unwrap::Settings { angle: 10 }) == "");
    assert(out.charts.len == 11);
}

fn errors() {
    var m = Mesh {};
    box(m,float3_1);
    var original = Mesh {};
    asset::copy_part(original,m,asset::whole_mesh(m));
    var out = unwrap::Layout {};
    let cfg = unwrap::Settings {};
    assert(unwrap::pack(m,out,unwrap::Settings { angle: 180 }) != "" && out.failed_chart == 0);
    assert(unwrap::pack(m,out,unwrap::Settings { width: 128,height: 128,density: 40 }) != "" && out.failed_chart > 0);
    assert(unwrap::pack(m,out,unwrap::Settings { density: -1 }) != "");
    assert(unwrap::pack(m,out,unwrap::Settings { gutter: -1 }) != "");
    assert(unwrap::pack(m,out,cfg,[unwrap::Seam { 1,200 }]) != "");
    assert(unwrap::pack(m,out,cfg,[unwrap::Seam { 0,3 }]) != "");
    same(m,original);
    // This thin strip keeps its winding but rounds up to 1.907x the
    // intended width at the top of a 64-pixel atlas.
    var strip = Mesh {};
    rectangle(strip,float3_0,v(1,0,0),v(0,0.0000002,0));
    let tiny = unwrap::Settings { width:64,height:64,density:10,gutter:0 };
    assert(unwrap::pack(strip,out,tiny) != "");
    assert(out.failed_chart == 0 && out.failed_face >= 0 && out.peak > 1.9 && strip.uvs1.len == 0);
    m.faces[3].x = m.faces[3].z;
    assert(unwrap::pack(m,out,cfg) != "" && out.failed_face == 3 && m.uvs1.len == 0);
    m.faces[3].x = -1;
    assert(unwrap::pack(m,out,cfg) != "");
    var scene = Scene {};
    let id = pattern_texture(scene,Pattern { kind: PatternKind.Wood });
    let mat = Material { texture: id,uv_sets: UVSets { base_color: 1 } };
    instance(scene,add_mesh(scene,original),Transform {},mat);
    let _,missing = bake_texture(scene,0,128,128);
    assert(missing != "" && scene.texels.len == 0);
}

fn main() {
    cube();
    variants();
    seam();
    curved();
    packing();
    errors();
    print("Packed and checked all 7,776 reimported wood texels across six islands");
}
