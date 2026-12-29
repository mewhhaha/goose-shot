import mesh from "../src";

// Verify the same invariants the renderer and asset exporters rely on.
fn check_mesh(m: const Mesh&, count: i64) {
    assert(m.faces.len == count);
    assert(m.positions.len == m.normals.len && m.normals.len == m.uvs.len);
    for p, i in m.positions {
        assert(mesh_finite(p));
        assert(abs(length_sq(m.normals[i]) - 1.0) < 0.00001);
        let uv = m.uvs[i];
        assert(uv.x >= -1e-6 && uv.x <= 1.000001 && uv.y >= -1e-6 && uv.y <= 1.000001);
    }
    for f in m.faces {
        let p = m.positions[f.x];
        let n = cross(m.positions[f.y] - p, m.positions[f.z] - p);
        assert(length_sq(n) > 0.0);
        assert(dot(n, m.normals[f.x]) > 0.0);
        assert(dot(n, m.normals[f.y]) > 0.0);
        assert(dot(n, m.normals[f.z]) > 0.0);
    }
}

fn check_studio() {
    var m = Mesh {};
    panel(m);
    plane(m, 3.0, 5.0);
    cyclorama(m, 30.0, 10.0, -8.0, 3.6, 12.0);
    check_mesh(m, 104);
    assert(m.positions.len == 110);
    assert(m.uvs[0] == float2 { 0, 1 } && m.uvs[3] == float2 { 1, 0 });
    assert(m.normals[4] == v(0, 1, 0));
    assert(m.positions[8] == v(-15.0, 0, 10));
    assert(m.positions[109] == v(15, 12, -8.0));
    assert(m.normals[109] == v(0, 0, 1));
    for f in m.faces[4..] { assert(f.x >= 8 && f.y >= 8 && f.z >= 8); }
    // A flat or inverted cove cannot form a studio wall.
    cyclorama(m, 30.0, -7.0, -8.0, 3.6, 12.0);
    assert(m.faces.len == 104);
}

fn check_profile() {
    var m = Mesh {};
    let p = [float2 { 0, 0 }, float2 { 1, 0 }, float2 { 1, 0 },
             float2 { 1, 2 }, float2 { 0, 2 }];
    lathe_profile(m, p, 12, 45.0, true);
    check_mesh(m, 48);
    assert(m.positions.len == 6 * 13);
    assert(m.normals[13] == v(0, -1.0, 0));
    assert(m.normals[26] == v(1, 0, 0));
    assert(m.uvs[13].y == 0.75 && m.uvs[39].y == 0.25);
    for i in 6 {
        let j = i * 13;
        assert(m.positions[j] == m.positions[j + 12]);
        assert(m.normals[j] == m.normals[j + 12]);
        assert(m.uvs[j].x == 0.0 && m.uvs[j + 12].x == 1.0);
    }
    // Axis-only sections, invalid profiles and low segment counts emit no faces.
    lathe(m, [float2 { 0, 0 }, float2 { 0, 2 }], 8);
    lathe(m, [float2 { 0, 0 }, float2 { -1.0, 1 }], 8);
    lathe(m, p, 2);
    assert(m.positions.len == 78 && m.faces.len == 48);
}

fn check_turned() {
    var m = Mesh {};
    sphere(m, 1.2, 1);
    check_mesh(m, 960);
    for p, i in m.positions {
        assert(abs(length(p) - 1.2) < 0.00001);
        assert(dot(p, m.normals[i]) > 1.19999);
    }
    assert(m.uvs[0].y == 1.0 && m.uvs[m.uvs.len - 1].y == 0.0);
    ring(m, 0.611, 0.644, 0.037, 0.006, 144);
    ring(m, 0.5, 0.8, 0.3, 0.0, 16);
    torus(m, 1.0, 0.5, 32, 12);
    cylinder(m, 1.0, 0.5, 32, true);
    cylinder(m, 1.0, 0.5, 32, false);
    check_mesh(m, 960 + 10368 + 128 + 768 + 128 + 64);
}

fn check_boxes() {
    var m = Mesh {};
    box(m, v(1, 2, 3));
    rounded_box(m, v(1, 2, 3), 0.2, 3);
    rounded_box(m, v(1, 1, 1), 0.5, 8);
    check_mesh(m, 12 + 6 * 7 * 7 * 2 + 6 * 16 * 16 * 2);
    assert(m.positions.len == 24 + 6 * 64 + 6 * 289);
    for p, i in m.positions { assert(dot(p, m.normals[i]) > 0.0); }
    for p in m.positions[(24 + 6 * 64)..] { assert(abs(length(p) - 0.5) < 0.00001); }
}

fn check_loft() {
    var m = Mesh {};
    let rings = [v(1, -1.0, 1), v(1, -1.0, -1.0), v(-1.0, -1.0, -1.0), v(-1.0, -1.0, 1),
                 v(1, 1, 1), v(1, 1, -1.0), v(-1.0, 1, -1.0), v(-1.0, 1, 1)];
    loft(m, rings, 4, LoftOptions { cap: true });
    check_mesh(m, 16);
    assert(m.normals[0] == m.normals[4]);
    assert(m.normals[10] == v(0, -1.0, 0) && m.normals[15] == v(0, 1, 0));
    let grid = [v(0, 0, 0), v(1, 0, 0), v(0, 1, 0), v(1, 1, 0)];
    loft(m, grid, 2, LoftOptions { closed_u: false });
    check_mesh(m, 18);
    assert(m.normals[20] == v(0, 0, 1));
}

fn check_sweeps() {
    var m = Mesh {};
    let knots = [v(1, 0, 1), v(1, 0.1, -1.0), v(-1.0, 0.5, -1.0), v(-1.0, 0, 1)];
    let path = spline(knots, 8, true);
    assert(path.len == 33 && path[0] == path[32] && path[8] == knots[1]);
    sweep(m, path, 0.2, 12, true);
    check_mesh(m, 768);
    assert(m.positions.len == 33 * 13);
    for j in 13 {
        assert(m.positions[j] == m.positions[32 * 13 + j]);
        assert(m.normals[j] == m.normals[32 * 13 + j]);
    }
    let tube = [SweepPoint { v(0, 0, 0), 0.5 }, SweepPoint { v(0, 1, 0), 0.4 },
                SweepPoint { v(0, 1, 0), 0.4 }, SweepPoint { v(0, 3, 0), 0.2 }];
    sweep(m, tube, 16, true);
    check_mesh(m, 768 + 96);
    assert(abs(m.uvs[33 * 13 + 17].y - 2.0 / 3.0) < 1e-6);
    let line = spline([v(0, 0, 0), v(0, 1, 0)], 2, false);
    assert(line.len == 3 && line[1] == v(0, 0.5, 0));
    sweep(m, [v(0, 0, 0), v(1, 0, 0), v(0, 0, 0)], 1.0, 8, true);
    assert(m.faces.len == 864);
}

fn check_editing() {
    var m = Mesh {};
    panel(m);
    subdivide(m, 2);
    check_mesh(m, 32);
    // Shared midpoints produce a 5x5 grid, with a single center vertex.
    assert(m.positions.len == 25);
    var centers = 0;
    for p in m.positions { if p == float3_0 { centers += 1; } }
    assert(centers == 1);
    twist(m, 1.0);
    check_mesh(m, 32);
    for p, i in m.positions {
        let n = m.normals[i];
        // Parametric derivatives of the twisted patch, at constant u and v.
        assert(abs(dot(n, v(trig::cos(p.y), 0, -trig::sin(p.y)))) < 0.00001);
        assert(abs(dot(n, v(p.z, 1, -p.x))) < 0.00001);
    }
    recompute_normals(m);
    check_mesh(m, 32);
}

fn main() {
    check_studio();
    check_profile();
    check_turned();
    check_boxes();
    check_loft();
    check_sweeps();
    check_editing();
    print("mesh tests passed");
}
