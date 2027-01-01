import sdf from "../src";

struct EdgeUse {
    count: i32 = 0,
    balance: i32 = 0,
}

fn edge(table: dictionary<i64, EdgeUse>&, a: i32, b: i32) {
    let lo: i64 = min(a, b);
    let hi: i64 = max(a, b);
    let entry .= table.get_or_insert((lo << 32) | hi, EdgeUse {});
    entry.count += 1;
    if a < b { entry.balance += 1; } else { entry.balance -= 1; }
}

// Every edge of the sampled closed surfaces has two incident triangles
// with opposite directed edges. Check Euler characteristic as well.
fn check_closed(m: const Mesh&, euler: i64) {
    assert(m.positions.len > 0 && m.positions.len == m.normals.len && m.positions.len == m.uvs.len);
    var edges = dictionary<i64, EdgeUse> {};
    edges.reserve(m.faces.len * 3 / 2);
    for p, i in m.positions {
        assert(mesh_finite(p));
        assert(abs(length_sq(m.normals[i]) - 1.0) < 0.00001);
        let uv = m.uvs[i];
        assert(uv.x >= 0.0 && uv.x <= 1.0 && uv.y >= 0.0 && uv.y <= 1.0);
    }
    for f in m.faces {
        let p = m.positions[f.x];
        let n = cross(m.positions[f.y] - p, m.positions[f.z] - p);
        assert(length_sq(n) > 0.0);
        edge(edges, f.x, f.y);
        edge(edges, f.y, f.z);
        edge(edges, f.z, f.x);
    }
    edges.each() { key, usage => assert(usage.count == 2 && usage.balance == 0); };
    assert(m.positions.len - edges.count + m.faces.len == euler);
}

fn check_distances() {
    let origin = float3_0;
    assert(sdf::sphere(origin, 1.0) == -1.0);
    assert(sdf::box(v(0, 0, 1), float3_1) == 0.0);
    assert(sdf::box(float3_1, float3_1, 0.1) > 0.0);
    assert(sdf::cylinder(v(0, 2, 0), 0.5, 1.0) == 1.0);
    assert(sdf::torus(v(1, 0, 0), 1.0, 0.5) == -0.5);
    assert(sdf::capsule(v(0, 0.2, 0), origin, v(0, 1, 0), 0.4) == -0.4);
    assert(sdf::capsule(origin, origin, origin, 1.0) == -1.0);
    assert(sdf::union(-0.2, 0.3) == -0.2 && sdf::intersect(-0.2, 0.3) == 0.3);
    assert(sdf::subtract(-0.2, -0.3) == 0.3 && sdf::shell(-0.1, 0.2) == 0.0);
    assert(sdf::smooth_union(0.0, 0.0, 0.4) == -0.1);
    assert(sdf::smooth_union(0.0, 0.0, 0.0) == 0.0);
    assert(sdf::smooth_intersect(0.0, 0.0, 0.4) == 0.1);
    assert(sdf::smooth_subtract(0.0, 0.0, 0.4) == 0.1);
}

fn check_sphere() {
    var m = Mesh {};
    let stats = sdf::surface(m, -float3_1, float3_1, 48) { p => sdf::sphere(p, 0.5) };
    assert(stats.active_tiles > 0 && stats.active_tiles < stats.tiles);
    assert(stats.samples < 49 * 49 * 49 && stats.vertices == m.positions.len);
    assert(stats.triangles == m.faces.len);
    check_closed(m, 2);
    for p, i in m.positions {
        assert(abs(length(p) - 0.5) < 0.0015);
        assert(dot(normalize(p), m.normals[i]) > 0.995);
    }
    for f in m.faces {
        let p = m.positions[f.x];
        let n = cross(m.positions[f.y] - p, m.positions[f.z] - p);
        assert(dot(p, n) > 0.0);
    }
}

// Include partial tiles, different axis resolutions and a non-cubic box.
fn check_pruning() {
    var a = Mesh {};
    var b = Mesh {};
    let lo = v(-1.0, -0.7, -1.2);
    let hi = v(1.0, 0.7, 1.2);
    let size = int3 { 53, 38, 55 };
    let sparse = sdf::surface(a, lo, hi, sdf::Grid { cells: size }) { p => sdf::torus(p, 0.5, 0.2) };
    let dense = sdf::surface(b, lo, hi, sdf::Grid { cells: size, lipschitz: 0.0 }) {
        p => sdf::torus(p, 0.5, 0.2)
    };
    assert(sparse.samples < dense.samples && sparse.triangles == dense.triangles);
    assert(a.faces == b.faces && a.positions == b.positions);
    assert(a.normals == b.normals && a.uvs == b.uvs);
    check_closed(a, 0);
}

fn check_boolean() {
    var m = Mesh {};
    panel(m);
    let report = sdf::surface(m, -float3_1, float3_1, 36) { p =>
        let body = sdf::box(p, v(0.6, 0.4, 0.6), 0.1);
        let foot = sdf::sphere(p + v(0, 0.3, 0), 0.48);
        let bore = sdf::cylinder(p, 0.18, 1.0);
        sdf::smooth_subtract(sdf::smooth_union(body, foot, 0.16), bore, 0.08)
    };
    assert(report.vertices > 0 && report.vertices == m.positions.len - 4);
    assert(report.triangles == m.faces.len - 2);
    for f in m.faces[2..] { assert(f.x >= 4 && f.y >= 4 && f.z >= 4); }
    for p in m.positions[4..] { assert(sqrt(p.x * p.x + p.z * p.z) > 0.17); }
    let empty = sdf::surface(m, -float3_1, float3_1, 16) { p => sdf::sphere(p - v(9, 0, 0), 0.5) };
    assert(empty.active_tiles == 0 && empty.vertices == 0 && empty.triangles == 0);
}

// Coarse cells through a maze of thin walls hold two sheets of it again and
// again. One vertex per cell pinched 3.4% of these edges. A vertex for each
// sheet leaves only cells where one sheet folds back through the same face.
fn check_sheets() {
    var pinched = 0;
    var total = 0;
    for k in 12 {
        var m = Mesh {};
        let shift: f32 = 0.037*k;
        let report = sdf::surface(m, -float3_1, float3_1, 22) { p =>
            let q = p * 7.0 + float3_1 * shift;
            let maze = trig::sin(q.x) * trig::cos(q.y) + trig::sin(q.y) * trig::cos(q.z) + trig::sin(q.z) * trig::cos(q.x);
            sdf::intersect(0.14 * (abs(maze) - 0.5), sdf::sphere(p, 0.86))
        };
        assert(report.vertices == m.positions.len && report.vertices > 500);
        var edges = dictionary<i64, EdgeUse> {};
        for f in m.faces {
            edge(edges, f.x, f.y);
            edge(edges, f.y, f.z);
            edge(edges, f.z, f.x);
        }
        edges.each() { key, usage => assert(usage.balance == 0); if usage.count != 2 { pinched += 1; } total += 1; };
    }
    if pinched*300 >= total { print(pinched, " of ", total, " edges are pinched"); }
    assert(pinched*300 < total);
}

fn main() {
    check_distances();
    check_sphere();
    check_pruning();
    check_boolean();
    check_sheets();
    print("SDF tests passed");
}
