// Correctness tests for WebGPU BVH refit (src/gpu_refit.goose).
import gpu_refit from "../src";

fn add_tri(w: World&, a: float3, b: float3, c: float3) {
    let n = unit(cross(b - a, c - a));
    let i = w.vertices.len as i32;
    w.vertices.push(Vertex { a, n, float2_0 });
    w.vertices.push(Vertex { b, n, float2_0 });
    w.vertices.push(Vertex { c, n, float2_0 });
    w.facets.push(Facet { int3 { i, i + 1, i + 2 }, 0, 0, n });
}

fn add_centered(w: World&, center: float3, i: i64) {
    // Symmetric endpoints share one AABB center (forcing oversized leaves) with distinct planes.
    let r: f32 = 0.25 + i * 0.015;
    let dz: f32 = 0.04 + (i % 7) * 0.017;
    let ang: f32 = i * 0.37;
    add_tri(w, center + v(-r, -r, -dz), center + v(r, r, dz),
            center + v(r * 0.7 * trig::cos(ang), -r * 0.7 * trig::sin(ang), 0.0));
}

fn wide(a: float3) -> double3 { double3 { a.x, a.y, a.z } }

fn reference(w: const World&, origin: float3, dir: float3, limit: f32, ignore: i32) -> Hit {
    let o = wide(origin);
    let d = wide(dir);
    var h = Hit { t: limit };
    for &f, i in w.facets {
        if i == ignore { continue; }
        let a = wide(w.vertices[f.idx.x].p);
        let b = wide(w.vertices[f.idx.y].p) - a;
        let c = wide(w.vertices[f.idx.z].p) - a;
        let n = cross(b, c);
        let denom = dot(d, n);
        if abs(denom) < 1e-20 { continue; }
        let t = dot(a - o, n) / denom;
        if t <= 1e-6 || t >= h.t { continue; }
        let p = o + d * t - a;
        let u = dot(cross(p, c), n) / dot(n, n);
        let v = dot(cross(b, p), n) / dot(n, n);
        if u >= 0.0 && v >= 0.0 && u + v <= 1.0 {
            h = Hit { i as i32, t as! f32, u as! f32, v as! f32 };
        }
    }
    h
}

fn sample(seed: u32&) -> f32 {
    seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5;
    (seed >> 8) * (1.0 / 8388608.0) - 1.0
}

fn point(seed: u32&) -> float3 { v(sample(seed), sample(seed), sample(seed)) }

fn contains(lo: float3, hi: float3, p: float3) -> bool {
    lo.x < p.x && lo.y < p.y && lo.z < p.z && hi.x > p.x && hi.y > p.y && hi.z > p.z
}

fn check_bounds(tree: const Tree&, w: const World&) {
    let n = tree.nodes.len;
    if w.facets.len == 0 { assert(n == 0 && tree.triangles.len == 0); return; }
    assert(n > 0 && tree.nodes[0].skip == n && tree.triangles.len == w.facets.len);
    var covered = 0;
    for &node, i in tree.nodes {
        assert(node.skip > i && node.skip <= n && node.lo.x < node.hi.x && node.lo.y < node.hi.y && node.lo.z < node.hi.z);
        if node.skip == i + 1 {
            let first = (node.range >> 3) as i64;
            let end = leaf_end(node.range, tree.nodes, i + 1, tree.triangles.len) as i64;
            assert(first == covered && end > first);
            for &tri in tree.triangles[first..end] {
                let f .= w.facets[tri.id].idx;
                let a .= w.vertices[f.x].p; let b .= w.vertices[f.y].p; let c .= w.vertices[f.z].p;
                assert(tri.p == a && tri.e1 == b - a && tri.e2 == c - a);
                assert(contains(node.lo, node.hi, a) && contains(node.lo, node.hi, b) && contains(node.lo, node.hi, c));
                let p = tree.parents[tri.id];
                assert(if i == 0 { p == -1 } else { p >= 0 && p < i && tree.nodes[p].skip > i });
            }
            covered = end;
        } else {
            let a .= tree.nodes[i + 1];
            let b .= tree.nodes[a.skip];
            assert(a.skip > i + 1 && a.skip < node.skip && b.skip == node.skip);
            assert(node.lo.x <= min(a.lo.x, b.lo.x) && node.hi.x >= max(a.hi.x, b.hi.x));
            assert(node.lo.y <= min(a.lo.y, b.lo.y) && node.hi.y >= max(a.hi.y, b.hi.y));
            assert(node.lo.z <= min(a.lo.z, b.lo.z) && node.hi.z >= max(a.hi.z, b.hi.z));
        }
    }
    assert(covered == tree.triangles.len);
}

fn check_rays(tree: const Tree&, w: const World&, seed: u32&, count: i64) {
    let center = (tree.nodes[0].lo + tree.nodes[0].hi) * 0.5;
    let half = max3(tree.nodes[0].hi - tree.nodes[0].lo, v(0.5, 0.5, 0.5)) * 0.5;
    var hits = 0;
    for i in count {
        let origin = center + point(seed) * (half * 2.2);
        let dir = center + point(seed) * (half * 1.1) - origin;
        let limit: f32 = if i % 4 == 0 { 0.85 } else { 4.0 };
        let ignore = if w.facets.len > 0 { (i % w.facets.len) as i32 } else { -1 };
        let near = trace(tree, origin, dir, limit, ignore, false);
        let any = trace(tree, origin, dir, limit, ignore, true);
        let ref = reference(w, origin, dir, limit, ignore);
        assert(near.id == ref.id && (any.id >= 0) == (ref.id >= 0));
        if ref.id >= 0 {
            hits += 1;
            assert(abs(near.t - ref.t) < 0.0001 && abs(near.u - ref.u) < 0.0001 && abs(near.v - ref.v) < 0.0001);
        }
    }
    assert(hits > 15);
}

fn check_motion_and_rebuild() {
    var seed: u32 = 42197;
    var w = World {};
    for i in 160 {
        let c = point(seed) * 1.5;
        add_tri(w, c + point(seed) * 0.3, c + point(seed) * 0.3, c + point(seed) * 0.3);
    }
    var tree = Tree {};
    var baseline: f32 = 0.0;
    gpu_preview::wgpu_tree(tree, w, baseline);
    let init_nodes = tree.nodes.len;
    let init_first = tree.triangles[0].id;
    assert(baseline > 1.0 && init_nodes > 10);
    check_bounds(tree, w);
    check_rays(tree, w, seed, 256);

    // Rigid transform + uniform scale + wave deformation stays on refit path.
    let q = spin(v(0.3, 1.0, 0.2), 0.45);
    for &vert in w.vertices {
        vert.p = rotate(q, vert.p * 2.5) + v(1.2, -0.7, 0.5) + v(0, 0.1 * trig::sin(vert.p.x), 0);
    }
    let old_base = baseline;
    gpu_preview::wgpu_tree(tree, w, baseline);
    assert(baseline == old_base && tree.nodes.len == init_nodes && tree.triangles[0].id == init_first);
    check_bounds(tree, w);
    check_rays(tree, w, seed, 256);

    // Local winding flip (same count, edited topology) stays on refit with zero stale edges.
    let tid = tree.triangles[0].id;
    swap(w.facets[tid].idx.y, w.facets[tid].idx.z);
    gpu_preview::wgpu_tree(tree, w, baseline);
    assert(tree.nodes.len == init_nodes);
    check_bounds(tree, w);
    check_rays(tree, w, seed, 128);

    // Cross-scene topology scramble inflates SAH > REFIT_LIMIT and triggers full rebuild.
    for i in w.facets.len / 2 { swap(w.facets[i].idx, w.facets[w.facets.len - 1 - i].idx); }
    gpu_preview::wgpu_tree(tree, w, baseline);
    assert(tree.triangles[0].id != init_first || tree.nodes.len != init_nodes);
    assert(baseline > 1.0 && gpu_preview::tree_cost(tree) <= baseline * 1.01);
    check_bounds(tree, w);
    check_rays(tree, w, seed, 256);

    // Facet count changes (grow, shrink, empty) rebuild cleanly with no stale geometry.
    add_tri(w, v(0, 0, 0), v(2, 0, 0), v(0, 2, 0));
    gpu_preview::wgpu_tree(tree, w, baseline);
    check_bounds(tree, w);
    w.facets.pop(); w.facets.pop();
    gpu_preview::wgpu_tree(tree, w, baseline);
    check_bounds(tree, w);
    w.facets.clear();
    gpu_preview::wgpu_tree(tree, w, baseline);
    assert(tree.nodes.len == 0 && tree.triangles.len == 0 && baseline == 0.0);
}

fn check_oversized_and_degenerate() {
    var seed: u32 = 7731;
    // 1. Single 80-triangle oversized leaf moved in space.
    var w1 = World {};
    for i in 80 { add_centered(w1, v(0, 0, 1), i); }
    var t1 = Tree {};
    var b1: f32 = 0.0;
    gpu_preview::wgpu_tree(t1, w1, b1);
    assert(t1.nodes.len == 1 && (t1.nodes[0].range & 7) == 0);
    for &vert, k in w1.vertices { vert.p += v(0.2, -0.1, 2.0 + (k % 3) * 0.01); }
    gpu_preview::wgpu_tree(t1, w1, b1);
    assert(t1.nodes.len == 1 && (t1.nodes[0].range & 7) == 0);
    check_bounds(t1, w1);
    check_rays(t1, w1, seed, 128);

    // 2. Multi-node tree with oversized leaves mid-tree and at end, plus collapsed degenerate tris.
    var w2 = World {};
    for i in 24 { add_centered(w2, v(-4, 0, 0), i); }
    for i in 24 { add_centered(w2, v(0, 0, 0), i); }
    for i in 24 { add_centered(w2, v(4, 0, 0), i); }
    for i in 24 {
        let p = v(i * 0.25 - 2.0, 2.0, (i % 5) * 0.2);
        add_tri(w2, p, p + v(0.5, 0, 0.1), p + v(0, 0.5, 0.2));
    }
    var t2 = Tree {};
    var b2: f32 = 0.0;
    gpu_preview::wgpu_tree(t2, w2, b2);
    var oversized = 0;
    for &node, i in t2.nodes { if node.skip == i + 1 && (node.range & 7) == 0 { oversized += 1; } }
    assert(t2.nodes.len > 3 && oversized >= 2);
    for i in 0..12 {
        let f .= w2.facets[i].idx;
        let p = w2.vertices[f.x].p + v(0.3, 0.2, -0.5);
        w2.vertices[f.x].p = p; w2.vertices[f.y].p = p; w2.vertices[f.z].p = p;
    }
    for i in 24..72 {
        let f .= w2.facets[i].idx;
        let d = v(0, 0.15, 0.4);
        w2.vertices[f.x].p += d; w2.vertices[f.y].p += d; w2.vertices[f.z].p += d;
    }
    gpu_preview::wgpu_tree(t2, w2, b2);
    check_bounds(t2, w2);
    check_rays(t2, w2, seed, 256);

    // 3. Scene bake dropping a collapsed triangle shrinks facets.len -> clean rebuild.
    var s = Scene {};
    var mesh = Mesh {};
    mesh.positions = [v(0,0,0), v(1,0,0), v(0,1,0), v(2,0,0), v(3,0,0), v(2,1,0)];
    mesh.normals = [v(0,0,1); 6];
    mesh.uvs = [float2_0; 6];
    mesh.faces = [int3 { 0,1,2 }, int3 { 3,4,5 }];
    instance(s, add_mesh(s, mesh), Transform {}, Material {});
    var wb = World {}; var tb = Tree {}; var bb: f32 = 0.0;
    bake(wb, s); gpu_preview::wgpu_tree(tb, wb, bb);
    assert(wb.facets.len == 2 && tb.triangles.len == 2);
    s.positions[4] = s.positions[3]; s.positions[5] = s.positions[3];
    bake(wb, s); gpu_preview::wgpu_tree(tb, wb, bb);
    assert(wb.facets.len == 1 && tb.triangles.len == 1);
    check_bounds(tb, wb);
}

fn check_deforming_grid() {
    // Multi-frame deforming mesh: refit stays intact and matches full build_tree on every ray.
    let grid = 48;
    var w = World {};
    let inv = 1.0 / (grid as f32);
    for y in grid + 1 {
        for x in grid + 1 {
            let fx = x * inv * 6.0 - 3.0;
            let fz = y * inv * 6.0 - 3.0;
            w.vertices.push(Vertex { v(fx, 0.2 * trig::sin(fx) * trig::cos(fz), fz), v(0, 1, 0), float2_0 });
        }
    }
    let stride = (grid + 1) as i32;
    for y in grid {
        for x in grid {
            let i = (y as i32) * stride + (x as i32);
            w.facets.push(Facet { int3 { i, i + 1, i + stride }, 0, 0, v(0, 1, 0) });
            w.facets.push(Facet { int3 { i + 1, i + stride + 1, i + stride }, 0, 0, v(0, 1, 0) });
        }
    }
    var refit_t = Tree {}; var full_t = Tree {}; var baseline: f32 = 0.0;
    // Match src/gpu_wgpu.goose: frame 0 calls build_tree with baseline=0, repeat frames call wgpu_tree.
    build_tree(refit_t, w);
    let init_nodes = refit_t.nodes.len;
    for frame in 1..4 {
        let phase = frame * 0.35;
        for &vert in w.vertices {
            vert.p.y = 0.35 * trig::sin(vert.p.x + phase) * trig::cos(vert.p.z - phase * 0.5);
        }
        gpu_preview::wgpu_tree(refit_t, w, baseline);
    }
    assert(baseline > 1.0);
    build_tree(full_t, w);
    assert(refit_t.nodes.len == init_nodes);
    check_bounds(refit_t, w);
    var seed: u32 = 98765;
    var hits = 0;
    for i in 256 {
        let origin = v(sample(seed) * 3.5, 2.5 + sample(seed), sample(seed) * 3.5);
        let dir = v(sample(seed) * 2.5, -0.5, sample(seed) * 2.5) - origin;
        let hr = trace(refit_t, origin, dir, 20.0, -1, false);
        let hf = trace(full_t, origin, dir, 20.0, -1, false);
        assert(hr.id == hf.id);
        if hf.id >= 0 { hits += 1; assert(abs(hr.t - hf.t) < 0.0001); }
    }
    assert(hits > 50);
}

fn main() {
    check_motion_and_rebuild();
    check_oversized_and_degenerate();
    check_deforming_grid();
    print("gpu_refit tests passed");
}
