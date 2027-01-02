// In-place WebGPU BVH refit for animated frames with stable face count.
// Refreshes triangles by original facet ID, updates padded node bounds
// bottom-up without allocations, and rebuilds if SAH cost inflates.
namespace gpu_preview;
import .gpu_preview;

const REFIT_LIMIT: f32 = 2.0;

inline fn half_area(lo: const float3&, hi: const float3&) -> f64 {
    let dx = (hi.x - lo.x) as f64;
    let dy = (hi.y - lo.y) as f64;
    let dz = (hi.z - lo.z) as f64;
    if dx < 0.0 || dy < 0.0 || dz < 0.0 { return 0.0; }
    dx * dy + dx * dz + dy * dz
}

fn tree_cost(tree: const Tree&) -> f32 {
    let nodes = tree.nodes[..];
    if nodes.len == 0 { return 0.0; }
    let root = half_area(nodes[0].lo, nodes[0].hi);
    if !(root > 0.0) { return 0.0; }
    var total: f64 = 0.0;
    for &node, i in nodes {
        let area = half_area(node.lo, node.hi);
        if node.skip == i + 1 {
            total += area * (leaf_end(node.range, nodes, i + 1, tree.triangles.len) - (node.range >> 3));
        } else {
            total += area;
        }
    }
    (total / root) as f32
}

// Keep hot leaf and internal updates scalar; passing 12/24-byte Bounds through
// non-inline helpers spills to linear stack in Wasm64 and costs ~1.6-1.8x.
fn refit_tree(tree: Tree&, w: const World&) -> f32 {
    let faces = w.facets[..];
    let vertices = w.vertices[..];
    let nodes = tree.nodes[..];
    let triangles = tree.triangles[..];
    if faces.len == 0 || triangles.len != faces.len || nodes.len == 0 { return 0.0; }
    var cost: f64 = 0.0;
    var i = nodes.len - 1;
    while i >= 0 {
        let node .= nodes[i];
        if node.skip == i + 1 {
            let first = (node.range >> 3) as i64;
            let end = leaf_end(node.range, nodes, i + 1, triangles.len) as i64;
            var lox: f32 = 1.0e30; var loy: f32 = 1.0e30; var loz: f32 = 1.0e30;
            var hix: f32 = -1.0e30; var hiy: f32 = -1.0e30; var hiz: f32 = -1.0e30;
            for j in first..end {
                let tri .= triangles[j];
                let f .= faces[tri.id].idx;
                let a .= vertices[f.x].p; let b .= vertices[f.y].p; let c .= vertices[f.z].p;
                let ax = a.x; let ay = a.y; let az = a.z;
                let bx = b.x; let by = b.y; let bz = b.z;
                let cx = c.x; let cy = c.y; let cz = c.z;
                tri.p = a;
                tri.e1 = float3 { bx - ax, by - ay, bz - az };
                tri.e2 = float3 { cx - ax, cy - ay, cz - az };
                lox = min(lox, min(ax, min(bx, cx))); hix = max(hix, max(ax, max(bx, cx)));
                loy = min(loy, min(ay, min(by, cy))); hiy = max(hiy, max(ay, max(by, cy)));
                loz = min(loz, min(az, min(bz, cz))); hiz = max(hiz, max(az, max(bz, cz)));
            }
            if !(hix >= lox && hiy >= loy && hiz >= loz) { return 0.0; }
            let px: f32 = max(1.0, max(-lox, hix)) * 0.000001;
            let py: f32 = max(1.0, max(-loy, hiy)) * 0.000001;
            let pz: f32 = max(1.0, max(-loz, hiz)) * 0.000001;
            node.lo = float3 { lox - px, loy - py, loz - pz };
            node.hi = float3 { hix + px, hiy + py, hiz + pz };
            cost += half_area(node.lo, node.hi) * (end - first);
        } else {
            let a .= nodes[i + 1];
            let b .= nodes[a.skip];
            node.lo = float3 { min(a.lo.x, b.lo.x), min(a.lo.y, b.lo.y), min(a.lo.z, b.lo.z) };
            node.hi = float3 { max(a.hi.x, b.hi.x), max(a.hi.y, b.hi.y), max(a.hi.z, b.hi.z) };
            cost += half_area(node.lo, node.hi);
        }
        i -= 1;
    }
    let root = half_area(nodes[0].lo, nodes[0].hi);
    if !(root > 0.0) || !is_finite(cost) { return 0.0; }
    let ratio = (cost / root) as f32;
    if !is_finite(ratio) { return 0.0; }
    if tree.masks.len > 0 { tree.masks.clear(); tree.filters.clear(); tree.opacity.clear(); }
    ratio
}

fn wgpu_tree(tree: Tree&, w: const World&, baseline: f32&) {
    if w.facets.len > 0 && w.facets.len == tree.triangles.len {
        let cost = refit_tree(tree, w);
        if cost > 0.0 {
            if !(baseline > 0.0) { baseline = cost; return; }
            if cost <= baseline * REFIT_LIMIT { return; }
        }
    }
    build_tree(tree, w);
    baseline = tree_cost(tree);
}
