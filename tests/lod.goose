import shot from "../src";

// Two indexed sheets join along x = 0 with independent charts. Vertices
// across the fold at x = -1 and the material line at y = 1 are shared.
fn folded(m: Mesh&, slots: i64[>..]&) {
    for panel in 2 {
        let start = m.positions.len;
        for row in 17 {
            let y: f32 = row*0.125;
            for col in 9 {
                let x: f32 = panel*2+col*0.25-2;
                let z = max(0.0,1.6*(-1-x));
                m.positions.push(v(x,y,z));
                m.normals.push(normalize(v(if x < -1 { 1.6 } else { 0 },0,1)));
                m.uvs.push(float2 { col*0.125,1-y*0.5 });
                m.uvs1.push(float2 { panel*0.5+col*0.0625,0.5-y*0.25 });
                m.colors.push(float4 { 0.5+x*0.2,0.4+y*0.25,1,1 });
            }
            if row == 0 { continue; }
            mesh_strip(m,start+(row-1)*9,start+row*9,8);
            for i in 16 { slots.push(if row <= 8 { 0 } else { 1 }); }
        }
    }
}

fn indexed(m: const Mesh&, out: const Mesh&, chain: const lod::Chain&, level: i64, slots: const i64[:]) {
    let range = chain.levels[level].range;
    assert(out.positions.len == range.vertex_count && out.faces.len == range.face_count);
    assert(asset::check_mesh(out,asset::whole_mesh(out)) == "");
    var points: shell::Point[>..] = [];
    var ids: i32[>..] = [];
    points.resize(out.positions.len,shell::Point {});
    assert(shell::topology(out,ids,points) == "");
    var boundary = 0;
    for x in points { if x.next >= 0 { boundary++; } }
    assert(boundary == 64);
    for f,i in out.faces {
        let old = chain.source_faces[range.first_face+i];
        let tri = m.faces[old];
        assert(chain.materials[range.first_face+i] == slots[old]);
        let before = cross(m.positions[tri.y]-m.positions[tri.x],m.positions[tri.z]-m.positions[tri.x]);
        let after = cross(out.positions[f.y]-out.positions[f.x],out.positions[f.z]-out.positions[f.x]);
        assert(dot(before,after) > 0);
    }
    for p,i in m.positions {
        if p.x != 0 && p.x != -1 && p.y != 1 && i != 42 { continue; }
        var found = false;
        for q,j in out.positions {
            if q != p || m.uvs[i] != out.uvs[j] { continue; }
            found = true;
            assert(m.uvs1[i] == out.uvs1[j] && m.normals[i] == out.normals[j] && m.colors[i] == out.colors[j]);
        }
        assert(found);
    }
    for p,i in out.positions {
        let c = out.colors[i];
        assert(abs(c.x-0.5-p.x*0.2) < 0.000002 && abs(c.y-0.4-p.y*0.25) < 0.000002);
    }
}

fn seams() {
    var m = Mesh {};
    var slots: i64[>..] = [];
    folded(m,slots);
    var original = Mesh {};
    asset::copy_part(original,m,asset::whole_mesh(m));
    let pins: i32[1] = [42];
    let cfg = lod::Settings { pins: pins };
    var chain = lod::Chain {};
    let budgets = [lod::Target { ratio: 0.5 },lod::Target { 1 }];
    assert(lod::build(chain,m,budgets,cfg,slots) == "");
    let f = chain.features;
    assert(f.split_vertices == 34 && f.material_edges == 16 && f.hard_edges == 16 && f.boundary_edges == 96);
    assert(chain.levels.len == 3 && chain.slots.len == 2);
    assert(chain.levels[1].range.face_count == 256 && chain.levels[1].status == lod::Status.Reached);
    assert(chain.levels[2].status != lod::Status.Reached && chain.levels[2].range.face_count > 1);
    assert(m.positions == original.positions && m.faces == original.faces && m.colors == original.colors);
    assert(m.normals == original.normals && m.uvs == original.uvs && m.uvs1 == original.uvs1);
    var repeat = lod::Chain {};
    assert(lod::build(repeat,m,[lod::Target { 256 },lod::Target { 1 }],cfg,slots) == "");
    assert(chain.levels == repeat.levels && chain.positions == repeat.positions && chain.faces == repeat.faces);
    assert(chain.normals == repeat.normals && chain.materials == repeat.materials && chain.colors == repeat.colors);
    assert(chain.uvs == repeat.uvs && chain.uvs1 == repeat.uvs1 && chain.source_faces == repeat.source_faces);
    var palette = Scene {};
    let tex,error = texture_rgb(palette,2,2,[248,30,18,33,191,113,40,83,165,216,195,46]);
    assert(error == "");
    add_material(palette,Material { albedo: float3_1,texture: tex });
    add_material(palette,Material { albedo: v(0.72,0.84,0.92),texture: tex,uv_sets: UVSets { base_color: 1 } });
    let descriptor = lod::Source { "fold","folded \"steel\"",3 };
    assert(lod::save("build/tests",descriptor,chain,palette) == "");
    for level,i in chain.levels {
        var out = Mesh {};
        assert(lod::extract(out,chain,i) == "");
        indexed(m,out,chain,i,slots);
        if i == 0 { assert(m.positions == out.positions && m.faces == out.faces); }
        var scene = Scene {};
        assert(load_scene(scene,str("build/tests/fold-LOD",i,".glb")) == "");
        assert(scene.instances.len == 2 && scene.faces.len == out.faces.len && scene.textures.len == 1);
        for item,slot in scene.instances {
            assert(item.transform == (Transform {}));
            let mat = scene.materials[item.material];
            assert(mat.texture == 0 && mat.uv_sets.base_color == slot);
            var expected = Mesh {};
            var loaded = Mesh {};
            assert(lod::extract(expected,chain,i,slot) == "");
            assert(extract_mesh(loaded,scene,item.mesh) == "");
            assert(expected.faces == loaded.faces && expected.positions == loaded.positions);
            assert(expected.uvs == loaded.uvs && expected.uvs1 == loaded.uvs1 && expected.colors == loaded.colors);
            for p in loaded.positions {
                if slot == 0 { assert(p.y <= 1); } else { assert(p.y >= 1); }
            }
        }
        print("Fold LOD",i," triangles ",level.range.face_count,"  ",lod::reason(level.status));
    }
    var empty = Scene {};
    assert(lod::save("build/tests",descriptor,chain,empty) != "");
    assert(lod::save("build/tests",lod::Source { "../bad","fold",0 },chain,palette) != "");
    assert(lod::save("build/tests",lod::Source { "fold","build/tests/fold-LOD0.glb",3 },chain,palette) != "");
    assert(lod::draw(empty,chain,0) != "" && empty.instances.len == 0);
}

fn crease_threshold() {
    // Rotation rounds the normal on each side of the folded strip
    // independently. The 50 degree crease must remain wholly protected.
    var source = Mesh {};
    let theta: f32 = 50*PI/180;
    for row in 13 {
        for col in 9 {
            let x: f32 = (col-4)*0.25;
            let y: f32 = (row-6)*0.25;
            let p = if x < 0 { v(x*trig::cos(theta),y,-x*trig::sin(theta)) } else { v(x,y,0) };
            mesh_vertex(source,p,v(0,0,1),float2_0);
        }
        if row > 0 { mesh_strip(source,(row-1)*9,row*9,8); }
    }
    let goal = [lod::Target { 1 }];
    for i in [1,37,93,123,167] {
        var m = Mesh {};
        let rotation = spin(normalize(v(1,2,3)),i*0.017453293);
        assert(append_transformed(m,source,Transform { rotation:rotation }) == "");
        var chain = lod::Chain {};
        assert(lod::build(chain,m,goal) == "" && chain.features.hard_edges == 12);
        var out = Mesh {};
        assert(lod::extract(out,chain,1) == "");
        for row in 13 {
            var found = false;
            for p in out.positions { if m.positions[row*9+4] == p { found = true; break; } }
            assert(found);
        }
        assert(lod::build(chain,m,goal,lod::Settings { hard_angle:50.01 }) == "");
        assert(chain.features.hard_edges == 0);
    }
}

fn limits() {
    var m = Mesh {};
    box(m,float3_1);
    var chain = lod::Chain {};
    let target = [lod::Target { 3 }];
    assert(lod::build(chain,m,target) == "");
    assert(chain.features.locked == m.positions.len && chain.levels[1].status == lod::Status.Locked);
    assert(chain.levels[1].range.face_count == 12);
    var out = Mesh {};
    assert(lod::extract(out,chain,1) == "");
    assert(out.positions == m.positions && out.faces == m.faces && out.uvs1.len == 0 && out.colors.len == 0);
    assert(lod::extract(out,chain,-1) != "" && lod::extract(out,chain,0,9) != "" && out.faces == m.faces);
    let valid = chain.levels[1];
    for t in [lod::Target {},lod::Target { 12 },lod::Target { 3,0.5 },lod::Target { 0,-0.01 }] {
        assert(lod::build(chain,m,[t]) != "");
    }
    assert(lod::build(chain,m,[lod::Target { 3 },lod::Target { 4 }]) != "");
    assert(lod::build(chain,m,target,lod::Settings { hard_angle: 0 }) != "");
    assert(lod::build(chain,m,target,lod::Settings { pins: [100] }) != "");
    assert(lod::build(chain,m,target,lod::Settings {},[0,1]) != "");
    m.faces[1] = m.faces[0];
    assert(lod::build(chain,m,target) != "");
    m.faces[1].y = m.faces[1].x;
    assert(lod::build(chain,m,target) != "");
    m.faces[1].x = -1;
    assert(lod::build(chain,m,target) != "");
    assert(chain.levels[1] == valid);
    // Without a crease constraint a tetrahedron still cannot legally
    // contract. Its remaining faces would coincide with opposite winding.
    var tetra = Mesh {};
    for v0 in [v(1,1,1),v(1,-1,-1),v(-1,1,-1),v(-1,-1,1)] {
        mesh_vertex(tetra,v0,normalize(v0),float2_0);
    }
    mesh_face(tetra,0,1,2);
    mesh_face(tetra,0,3,1);
    mesh_face(tetra,0,2,3);
    mesh_face(tetra,1,3,2);
    assert(lod::build(chain,tetra,target,lod::Settings { hard_angle: 180 }) == "");
    let level = chain.levels[1];
    assert(level.range.face_count == 4 && level.status == lod::Status.Constrained && level.rejected.topology == 6);
}

fn main() {
    seams();
    crease_threshold();
    limits();
}
