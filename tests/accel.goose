import shadow from "../src";
import os;

fn triangle(w: World&, a: float3, b: float3, c: float3) {
    let n = unit(cross(b-a, c-a));
    let i = w.vertices.len as i32;
    w.vertices.push(Vertex { a, n, float2_0 });
    w.vertices.push(Vertex { b, n, float2_0 });
    w.vertices.push(Vertex { c, n, float2_0 });
    w.facets.push(Facet { int3 { i, i+1, i+2 }, 0, 0, n });
}

fn check_limits() {
    var w = World {};
    var tree = Tree {};
    let o = v(0.25, 0.125, 0);
    let d = v(0, 0, 2);
    build_tree(tree, w);
    assert(trace(tree, o, d, 8, -1, true).id == -1);

    // High side first in the tree. A nearest hit still needs the low side.
    for i in 12 {
        let z: f32 = 12 - i;
        triangle(w, v(0,0,z), v(1,0,z), v(0,1,z));
    }
    build_tree(tree, w);
    let h = trace(tree, o, d, 8, -1, false);
    assert(h.id == 11 && h.t == 0.5 && h.u == 0.25 && h.v == 0.125);
    let back = trace(tree, o + v(0,0,13), -d, 8, -1, false);
    assert(back.id == 0 && back.t == 0.5);
    assert(trace(tree, o, d, 8, 11, false).id == 10);
    assert(trace(tree, o, d, 1, 11, true).id == -1);
    assert(trace(tree, o, d, 0.5, -1, false).id == -1);
    assert(trace(tree, o, d, 0.50001, -1, true).id == 11);
    assert(trace(tree, o + v(0,0,1), d, 2, -1, false).id == 10);
    assert(trace(tree, o, -d, 2, -1, false).id == -1);
    assert(trace(tree, v(1,1,0), d, 2, -1, false).id == -1);
    assert(trace(tree, v(0,0,0), d, 2, -1, false).id == 11);
    assert(trace(tree, v(1,0,0), v(-0.0,0,1), 2, -1, true).id == 11);
    assert(trace(tree, o, v(1,0,0), 2, -1, false).id == -1);
    assert(trace(tree, o, float3_0, 8, -1, true).id == -1);

    w.vertices.clear();
    w.facets.clear();
    build_tree(tree, w);
    assert(tree.nodes.len == 0 && tree.triangles.len == 0);

    // Unsplittable, identical centers should terminate as a single leaf.
    for i in 80 { triangle(w, v(0,0,1), v(1,0,1), v(0,1,1)); }
    build_tree(tree, w);
    assert(tree.nodes.len == 1 && tree.triangles.len == 80);
    assert(trace(tree, o, d, 1, 0, true).id == 1);
}

fn wide(a: float3) -> double3 { double3 { a.x, a.y, a.z } }

// Independent reference. Intersect each facet's infinite plane, then
// use oriented areas to compute the barycentric weights in double precision.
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
        let p = o + d*t - a;
        let u = dot(cross(p, c), n) / dot(n, n);
        let v = dot(cross(b, p), n) / dot(n, n);
        if u >= 0.0 && v >= 0.0 && u+v <= 1.0 {
            h = Hit { i as i32, t as! f32, u as! f32, v as! f32 };
        }
    }
    return h;
}

fn sample(seed: u32&) -> f32 {
    seed ^= seed << 13;
    seed ^= seed >> 17;
    seed ^= seed << 5;
    (seed >> 8) * (1.0 / 8388608.0) - 1.0
}

fn point(seed: u32&) -> float3 {
    let x = sample(seed);
    let y = sample(seed);
    let z = sample(seed);
    v(x, y, z)
}

fn check_rays() {
    var seed: u32 = 91234;
    var w = World {};
    var tree = Tree {};
    for i in 144 {
        let center = point(seed);
        let a = center + point(seed) * 0.35;
        let b = center + point(seed) * 0.35;
        let c = center + point(seed) * 0.35;
        triangle(w, a, b, c);
    }
    build_tree(tree, w);
    assert(tree.nodes.len > 1 && tree.nodes[0].skip == tree.nodes.len);
    assert(tree.triangles.len == w.facets.len);
    var covered = 0;
    for &node, i in tree.nodes {
        assert(node.skip > i && node.skip <= tree.nodes.len);
        if node.skip != i + 1 { continue; }
        let first = node.range >> 3;
        let end = leaf_end(node.range, tree.nodes, i+1, tree.triangles.len);
        assert(first == covered && end > first);
        for &tri in tree.triangles[first..end] {
            let parent = tree.parents[tri.id];
            assert(parent >= 0 && parent < i && tree.nodes[parent].skip > i);
        }
        covered = end;
    }
    assert(covered == tree.triangles.len);

    var hits = 0;
    for i in 512 {
        let origin = point(seed) * 2.0;
        let direction = point(seed) - origin;
        let limit: f32 = if i % 4 == 0 { 0.75 } else { 3.0 };
        let ignore = (i % w.facets.len) as i32;
        let nearest = trace(tree, origin, direction, limit, ignore, false);
        let visible = trace(tree, origin, direction, limit, ignore, true);
        let h = reference(w, origin, direction, limit, ignore);
        assert(nearest.id == h.id && (visible.id >= 0) == (h.id >= 0));
        if h.id < 0 { continue; }
        hits++;
        assert(visible.t > 0.0 && visible.t < limit && visible.id != ignore);
        assert(abs(nearest.t - h.t) < 0.00005);
        assert(abs(nearest.u - h.u) < 0.00005 && abs(nearest.v - h.v) < 0.00005);
    }
    assert(hits > 80 && hits < 500);

    // Check both hit modes against a full walk from the same surface.
    for &tri in tree.triangles {
        let start = tri.p + (tri.e1 + tri.e2)*0.25;
        let d = point(seed);
        let parent = tree.parents[tri.id];
        assert(source_node(tree,start,tri.id,10.0) == parent);
        for any in [true,false] {
            let h = trace(tree,start,d,10.0,tri.id,any);
            tree.parents[tri.id] = -1;
            assert(trace(tree,start,d,10.0,tri.id,any) == h);
            tree.parents[tri.id] = parent;
        }
    }
}

// Exercise angular bins and reduced per-face candidate sets on overlapping,
// randomly oriented triangles. Test from both sides of the world using
// the double-precision plane intersection above as an independent oracle.
fn check_shadows(run: i64) {
    var seed: u32 = 15743 + (run as u32)*1231239;
    var w = World {};
    for i in 124 {
        let c = point(seed);
        let a = c+point(seed)*0.39;
        let b = c+point(seed)*0.39;
        let d = c+point(seed)*0.39;
        triangle(w,a,b,d);
    }
    var grid = ShadowGrid {};
    var shadowed = 0;
    var clear = 0;
    var compact = 0;
    for origin in [v(2.4,4.3,1.3),v(-1.3,-4.7,1.1),v(0,5,0),v(-2,3.8,-1.7)] {
        shadow_grid(grid,w,origin,64);
        assert(grid.planar && grid.size == 64);
        // A sparse preview skips per-face certification. Its coarser
        // angular grid must make the same visibility decisions.
        var preview = ShadowGrid {};
        shadow_grid(preview,w,origin,32,false);
        assert(preview.local.len == 0 && preview.size == 32);
        for &face,i in w.facets {
            let a = w.vertices[face.idx.x].p;
            let b = w.vertices[face.idx.y].p;
            let c = w.vertices[face.idx.z].p;
            if grid.local[i].indices.len != 0 { compact += 1; }
            let center = (a+b+c)/3.0;
            for p in [center,lerp(center,a,0.9),lerp(center,b,0.9),lerp(center,c,0.9)] {
                let id = i as i32;
                let h = reference(w,origin,p-origin,0.999999,id);
                let occluded = !grid.unoccluded[i] && blocked(grid,p,id);
                assert(occluded == (h.id >= 0));
                assert((!preview.unoccluded[i] && blocked(preview,p,id)) == occluded);
                if occluded { shadowed += 1; } else { clear += 1; }
            }
        }
    }
    assert(compact > 0 && shadowed > 0 && clear > 0);
}

// Even a very thin triangle along a cell diagonal touches almost
// three cells per row. It should fit in the index without a retry.
fn check_sliver() {
    var w = World {};
    triangle(w,v(0,1,0),v(1,1,1),v(0.5,1,0.500004));
    triangle(w,v(0,2,0),v(0,2,1),v(1,2,0));
    var grid = ShadowGrid {};
    shadow_grid(grid,w,float3_0,128);
    assert(grid.planar && grid.size == 128 && grid.blockers.len == 1);
    assert(grid.list.len >= 380);
}

// Two layers project to the same set of disjoint triangles. Every lower
// triangle is visible from the origin and its partner is hidden behind it.
// The final support triangle keeps the upper layer in the blocker set.
fn check_bands() {
    var w = World {};
    for z in 52 {
        for x in 41 {
            let a = v(x,1,z);
            let b = a + v(0.9,0,0);
            let c = a + v(0,0,0.9);
            triangle(w,a,b,c);
            triangle(w,a*1.5,b*1.5,c*1.5);
        }
    }
    triangle(w,v(0,3,0),v(0,3,3),v(3,3,0));
    var grid = ShadowGrid {};
    for size in [197,256,133] {
        for jobs in [1,4,2] {
            shadow_grid(grid,w,float3_0,size,true,jobs);
            assert(grid.planar && grid.size == size && grid.blockers.len == 4264);
            for &face,i in w.facets[..4264] {
                let center = (w.vertices[face.idx.x].p + w.vertices[face.idx.y].p +
                              w.vertices[face.idx.z].p)/3.0;
                let hidden = !grid.unoccluded[i] && blocked(grid,center,i as i32);
                assert(hidden == (i%2 == 1));
            }
        }
    }
}

// Each band fits by itself. Together the projected triangles exceed
// the raw work limit, even after nearer faces prune most candidates.
fn check_dense() {
    var w = World {};
    triangle(w,v(0,1,0),v(1,1,0),v(0,1,1));
    for i in 4096 { triangle(w,v(0,2,0),v(2,2,0),v(0,2,2)); }
    triangle(w,v(0,3,0),v(3,3,0),v(0,3,3));
    var grid = ShadowGrid {};
    for jobs in [1,4] {
        shadow_grid(grid,w,float3_0,90,true,jobs);
        assert(grid.size == 0 && grid.blockers.len == 4097);
    }
}

fn main() {
    check_limits();
    check_sliver();
    check_bands();
    check_rays();
    var arguments = args();
    if arguments.len == 2 && arguments[1] == "--stress" {
        check_dense();
        for run in 2000 { check_shadows(run); }
        print("3,968,000 shadow queries matched the independent reference");
    } else {
        // Include triangles with hits close to angular bin and face edges.
        for run in [0,101,802,997,1503,1514] { check_shadows(run); }
    }
    print("acceleration tests passed");
}
