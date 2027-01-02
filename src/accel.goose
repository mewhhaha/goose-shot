// Nodes follow depth-first order. A miss jumps over an entire subtree
// through skip. A leaf skips exactly one node and owns a contiguous
// range of triangles. Rays need neither recursion nor a stack.
import .cutouts;
import dictionary;

struct Bounds {
    lo: float3 = float3 { 1.0e30, 1.0e30, 1.0e30 },
    hi: float3 = float3 { -1.0e30, -1.0e30, -1.0e30 },
}
struct Bin { box: Bounds = Bounds {}, count: i64 = 0 }
struct Primitive { box: Bounds, center: float3, id: i32 }
struct Triangle { p: float3, e1: float3, e2: float3, id: i32 }
// A 32-byte node stores a triangle offset and a three-bit count.
// For an oversized leaf the next node starts at its exclusive end.
struct Node { lo: float3, hi: float3, skip: i32, range: u32 }

root struct Tree {
    masks: i32[>..] = [],
    filters: MaskFace[>..] = [],
    opacity: float3[>..] = [],
    nodes: Node[>..] = [],
    triangles: Triangle[>..] = [],
    parents: i32[>..] = [], // Parent of the leaf containing each original facet.
}

fn min3(a: float3, b: float3) -> float3 { v(min(a.x,b.x), min(a.y,b.y), min(a.z,b.z)) }
fn max3(a: float3, b: float3) -> float3 { v(max(a.x,b.x), max(a.y,b.y), max(a.z,b.z)) }
fn combine(a: Bounds, b: Bounds) -> Bounds { Bounds { min3(a.lo,b.lo), max3(a.hi,b.hi) } }
fn area_cost(b: Bounds) -> f32 { box_cost(b) }
fn coordinate(p: float3, k: i64) -> f32 { if k == 0 { p.x } else if k == 1 { p.y } else { p.z } }
fn bucket(p: float3, axis: i64, base: f32, scale: f32) -> i64 {
    bin_index(coordinate(p, axis), base, scale)
}

// Keep the hot loops scalar. Passing each intermediate box through the
// Wasm ABI would materialize many temporary 24-byte values.
inline fn include_box(dst: Bounds&, box: const Bounds&) {
    if box.lo.x < dst.lo.x { dst.lo.x = box.lo.x; }
    if box.lo.y < dst.lo.y { dst.lo.y = box.lo.y; }
    if box.lo.z < dst.lo.z { dst.lo.z = box.lo.z; }
    if box.hi.x > dst.hi.x { dst.hi.x = box.hi.x; }
    if box.hi.y > dst.hi.y { dst.hi.y = box.hi.y; }
    if box.hi.z > dst.hi.z { dst.hi.z = box.hi.z; }
}

inline fn box_cost(b: const Bounds&) -> f32 {
    let x = b.hi.x - b.lo.x;
    if x < 0.0 { return 0.0; }
    let y = b.hi.y - b.lo.y;
    let z = b.hi.z - b.lo.z;
    x*y + x*z + y*z
}

inline fn bin_index(x: f32, base: f32, factor: f32) -> i64 {
    let index = ((x - base) * factor) as! i32;
    if index < 0 { 0 } else if index > 11 { 11 } else { index }
}

inline fn split_coord(p: const Primitive&, axis: i64) -> f32 {
    if axis == 0 { p.center.x } else if axis == 1 { p.center.y } else { p.center.z }
}

// Only move a pair when both primitives are on the wrong side.
fn split_at(parts: Primitive[:], axis: i64, pos: f32) -> i64 {
    var head = 0;
    var tail = parts.len;
    while head < tail {
        while head < tail && split_coord(parts[head], axis) < pos { head++; }
        while head < tail && split_coord(parts[tail-1], axis) >= pos { tail--; }
        if head >= tail { break; }
        tail--;
        swap(parts[head], parts[tail]);
        head++;
    }
    return head;
}

// Evaluate 12 bins on the longest centroid axis. Near the leaves, a
// midpoint split avoids spending more time filling bins than tracing rays.
fn partition(parts: Primitive[:], box: Bounds, centers: Bounds) -> i64 {
    let wx = centers.hi.x - centers.lo.x;
    let wy = centers.hi.y - centers.lo.y;
    let wz = centers.hi.z - centers.lo.z;
    let axis = if wx >= wy && wx >= wz { 0 } else if wy >= wz { 1 } else { 2 };
    let start = coordinate(centers.lo, axis);
    let width = if axis == 0 { wx } else if axis == 1 { wy } else { wz };
    if width <= 0.0 { return 0; }
    if parts.len <= 64 || width < 1.0e-15 {
        return split_at(parts, axis, start + width * 0.5);
    }
    let scale = 12.0 / width;
    var bins = [Bin {}; 12];
    for &p in parts {
        let index = bin_index(split_coord(p, axis), start, scale);
        let bin .= bins[index];
        include_box(bin.box, p.box);
        bin.count++;
    }
    var cost: f32[11] = [0.0; 11];
    var left = Bounds {};
    var n = 0;
    for i in 11 {
        let bin .= bins[i];
        include_box(left, bin.box);
        n += bin.count;
        cost[i] = box_cost(left) * n;
    }
    // A branch must save at least one intersection over testing the leaf.
    var best = box_cost(box) * (parts.len - 1);
    var cut = 0;
    var right = Bounds {};
    n = 0;
    for i in 11 {
        let j = 11 - i;
        let bin .= bins[j];
        include_box(right, bin.box);
        n += bin.count;
        let value = cost[j-1] + box_cost(right) * n;
        if n > 0 && n < parts.len && value < best {
            best = value;
            cut = j;
        }
    }
    if cut == 0 { return 0; }
    return split_at(parts, axis, start + cut / scale);
}

recursive fn build_branch(tree: Tree&, w: const World&, parts: Primitive[:], level: i64, parent: i32 = -1) {
    var box = Bounds {};
    var centers = Bounds {};
    for &p in parts {
        include_box(box, p.box);
        if p.center.x < centers.lo.x { centers.lo.x = p.center.x; }
        if p.center.y < centers.lo.y { centers.lo.y = p.center.y; }
        if p.center.z < centers.lo.z { centers.lo.z = p.center.z; }
        if p.center.x > centers.hi.x { centers.hi.x = p.center.x; }
        if p.center.y > centers.hi.y { centers.hi.y = p.center.y; }
        if p.center.z > centers.hi.z { centers.hi.z = p.center.z; }
    }
    // Round outwards even on axes where all vertices are coplanar.
    let px: f32 = max(1.0, max(-box.lo.x,box.hi.x)) * 0.000001;
    let py: f32 = max(1.0, max(-box.lo.y,box.hi.y)) * 0.000001;
    let pz: f32 = max(1.0, max(-box.lo.z,box.hi.z)) * 0.000001;
    let lo = float3 { box.lo.x - px, box.lo.y - py, box.lo.z - pz };
    let hi = float3 { box.hi.x + px, box.hi.y + py, box.hi.z + pz };
    let at = tree.nodes.len;
    let first = tree.triangles.len as u32;
    tree.nodes.push(Node { lo, hi, 0, first << 3 });
    var split = 0;
    if parts.len > 4 && level < 48 { split = partition(parts, box, centers); }
    if split > 0 && split < parts.len {
        // The high side comes first for the default +Z, Y-up camera.
        build_branch(tree, w, parts[split..], level+1, at as i32);
        build_branch(tree, w, parts[..split], level+1, at as i32);
    } else {
        let vertices = w.vertices[..];
        let faces = w.facets[..];
        for &p in parts {
            tree.parents[p.id] = parent;
            let f .= faces[p.id].idx;
            let a .= vertices[f.x].p;
            let b .= vertices[f.y].p;
            let c .= vertices[f.z].p;
            let e1 = float3 { b.x - a.x, b.y - a.y, b.z - a.z };
            let e2 = float3 { c.x - a.x, c.y - a.y, c.z - a.z };
            tree.triangles.push(Triangle { a, e1, e2, p.id });
        }
        if parts.len <= 7 { tree.nodes[at].range |= parts.len as u32; }
    }
    tree.nodes[at].skip = tree.nodes.len as i32;
}

// A pick supplies materials to match primary visibility. Ordinary
// transport sees every face, including flags and reflection cards.
fn build_tree(tree: Tree&, w: const World&, camera_materials: const Material[:] = []) {
    let vertices = w.vertices[..];
    let faces = w.facets[..];
    // The 29-bit offset exceeds the capacity of a 1 GiB triangle stack.
    assert(faces.len <= 1 << 29);
    tree.parents.resize(faces.len,-1);
    tree.nodes.clear();
    tree.triangles.clear();
    tree.masks.clear();
    tree.filters.clear();
    tree.opacity.clear();
    if faces.len == 0 { return; }
    var parts: Primitive[>..] = [];
    for &f, i in faces {
        if camera_materials.len > 0 && !camera_materials[f.material].camera_visible {
            tree.parents[i] = -1;
            continue;
        }
        let a .= vertices[f.idx.x].p;
        let b .= vertices[f.idx.y].p;
        let c .= vertices[f.idx.z].p;
        let lo = float3 { min(min(a.x,b.x),c.x), min(min(a.y,b.y),c.y), min(min(a.z,b.z),c.z) };
        let hi = float3 { max(max(a.x,b.x),c.x), max(max(a.y,b.y),c.y), max(max(a.z,b.z),c.z) };
        let center = float3 { (lo.x+hi.x)*0.5, (lo.y+hi.y)*0.5, (lo.z+hi.z)*0.5 };
        parts.push(Primitive { Bounds { lo, hi }, center, i as i32 });
    }
    if parts.len > 0 { build_branch(tree, w, parts, 0); }
}

struct Hit {
    id: i32 = -1,
    t: f32 = 1.0e30,
    u: f32 = 0.0,
    v: f32 = 0.0,
}

// Signed zero gives signed infinity. The interval tests below use strict
// comparisons so 0 * infinity at a parallel boundary never rejects a ray.
inline fn reciprocal(d: f32) -> f32 { 1.0 / d }

// Pick the near and far corners once per ray. Goose specializes the
// three function arguments so that every node uses fixed offsets.
struct RayQuery {
    origin: float3, dir: float3, inv: float3,
    limit: f32, ignore: i32, any_hit: bool, anchor: i32,
    after: f32 = 1.0e-6, opacity_key: i64 = -1, edge_slack: f32 = 0,
}

inline fn octant_lo() -> i64 { 0 }
inline fn octant_hi() -> i64 { 1 }

fn trace(tree: const Tree&, origin: float3, dir: float3, limit: f32,
         ignore: i32, any_hit: bool, after: f32 = 1.0e-6, opacity_key: i64 = -1, edge_slack: f32 = 0) -> Hit {
    let inv = float3 { reciprocal(dir.x), reciprocal(dir.y), reciprocal(dir.z) };
    let anchor = source_node(tree, origin, ignore, limit);
    let ray = RayQuery { origin, dir, inv, limit, ignore, any_hit, anchor, after, opacity_key,edge_slack };
    if inv.x < 0.0 { return trace_y(tree, ray, octant_hi); }
    return trace_y(tree, ray, octant_lo);
}

inline fn trace_y<X>(tree: const Tree&, ray: const RayQuery&) -> Hit {
    if ray.inv.y < 0.0 { return trace_z(tree, ray, X, octant_hi); }
    return trace_z(tree, ray, X, octant_lo);
}

inline fn trace_z<X, Y>(tree: const Tree&, ray: const RayQuery&) -> Hit {
    if ray.inv.z < 0.0 { return trace_octant(tree, ray, X, Y, octant_hi); }
    return trace_octant(tree, ray, X, Y, octant_lo);
}

// A secondary ray often starts in the parent of its source leaf.
// Check the actual offset position, since a grazing ray can start
// outside that box. Missing hints fall back to ordinary traversal.
fn source_node(tree: const Tree&, p: float3, ignore: i32, limit: f32) -> i32 {
    if ignore < 0 || ignore >= tree.parents.len || limit < 0.0 { return -1; }
    let i = tree.parents[ignore];
    if i < 0 { return -1; }
    let box .= tree.nodes[i];
    if p.x < box.lo.x || p.y < box.lo.y || p.z < box.lo.z ||
       p.x > box.hi.x || p.y > box.hi.y || p.z > box.hi.z { return -1; }
    i
}

inline fn leaf_end(range: u32, nodes: const Node[:], next: i64, size: i64) -> u32 {
    let count = range & 7;
    if count > 0 { return (range >> 3) + count; }
    if next < nodes.len { return nodes[next].range >> 3; }
    size as u32
}

// Möller-Trumbore with two-sided triangles. Ignore the originating facet
// for visibility to avoid self-intersection at grazing angles.
fn trace_octant<X, Y, Z>(tree: const Tree&, ray: const RayQuery&) -> Hit {
    let nodes = tree.nodes[..];
    let triangles = tree.triangles[..];
    let ox = ray.origin.x;
    let oy = ray.origin.y;
    let oz = ray.origin.z;
    let ix = ray.inv.x;
    let iy = ray.inv.y;
    let iz = ray.inv.z;
    let ignore = ray.ignore;
    let any_hit = ray.any_hit;
    let anchor = ray.anchor;
    let after = ray.after;
    // At a shared edge two f32 determinants can both round outward.
    // Interior volume rays allow a few ulps for the opposite boundary.
    let lo = -ray.edge_slack;
    let hi = 1.0+ray.edge_slack;
    var id: i32 = -1;
    var max_t = ray.limit;
    var hu: f32 = 0.0;
    var hv: f32 = 0.0;
    // Secondary rays start on geometry. A branch root costs a box
    // test for nearly every ray and passing it only advances to node 1.
    // Its children already test their own conservative bounds.
    var i: i32 = if nodes.len > 1 { 1 } else { 0 };
    while i < nodes.len {
        // Find the next leaf before loading any triangle data. Keeping
        // this scan separate reduces register spills on the AOT path.
        var found = false;
        while i < nodes.len {
            let node .= nodes[i];
            // The entire parent chain contains the origin. Every box
            // there intersects at t = 0. The unsigned difference checks
            // i <= anchor < skip without branching on each comparison.
            if ((anchor-i) as! u32) < ((node.skip-i) as! u32) { i += 1; continue; }
            // If any far face is behind the origin, the entire box is
            // behind on that axis. Compare coordinates before computing
            // slab distances. X/Y/Z fold to constants for each octant.
            let fy = if Y() == 0 { node.hi.y } else { node.lo.y };
            let fz = if Z() == 0 { node.hi.z } else { node.lo.z };
            let fx = if X() == 0 { node.hi.x } else { node.lo.x };
            let past_y = if Y() == 0 { oy > fy } else { oy < fy };
            let past_z = if Z() == 0 { oz > fz } else { oz < fz };
            let past_x = if X() == 0 { ox > fx } else { ox < fx };
            if ((past_y as i32) | (past_z as i32) | (past_x as i32)) != 0 {
                i = node.skip;
                continue;
            }
            // The three slabs now overlap [0,+infinity). Reject if a
            // pair is disjoint or a slab starts beyond the current hit.
            let ly = ((if Y() == 0 { node.lo.y } else { node.hi.y }) - oy) * iy;
            let hy = (fy - oy) * iy;
            let lz = ((if Z() == 0 { node.lo.z } else { node.hi.z }) - oz) * iz;
            let hz = (fz - oz) * iz;
            let lx = ((if X() == 0 { node.lo.x } else { node.hi.x }) - ox) * ix;
            let hx = (fx - ox) * ix;
            if ly > hz || lz > hy || ly > hx || lx > hy || lz > hx || lx > hz ||
               ly > max_t || lz > max_t || lx > max_t {
                i = node.skip;
                continue;
            }
            i += 1;
            if node.skip == i { // Only leaves skip exactly one node.
                found = true;
                break;
            }
        }
        if !found { break; }
        let node .= nodes[i-1];
        let first = node.range >> 3;
        let end = leaf_end(node.range, nodes, i, triangles.len);
        let dx = ray.dir.x;
        let dy = ray.dir.y;
        let dz = ray.dir.z;
        for &tri in triangles[first..end] {
            if tri.id == ignore { continue; }
            let px = dy * tri.e2.z - dz * tri.e2.y;
            let py = dz * tri.e2.x - dx * tri.e2.z;
            let pz = dx * tri.e2.y - dy * tri.e2.x;
            let det = px * tri.e1.x + py * tri.e1.y + pz * tri.e1.z;
            if abs(det) < 1.0e-20 { continue; }
            let inv = 1.0 / det;
            let ax = ox - tri.p.x;
            let ay = oy - tri.p.y;
            let az = oz - tri.p.z;
            let u = (ax * px + ay * py + az * pz) * inv;
            let qx = ay * tri.e1.z - az * tri.e1.y;
            let qy = az * tri.e1.x - ax * tri.e1.z;
            let qz = ax * tri.e1.y - ay * tri.e1.x;
            let bary_v = (dx * qx + dy * qy + dz * qz) * inv;
            // Compute both coordinates before branching. The second
            // cross product can overlap the determinant division.
            if ((u < lo) as i32 | (u > hi) as i32 |
                (bary_v < lo) as i32 | (bary_v + u > hi) as i32) != 0 { continue; }
            let t = (tri.e2.x * qx + tri.e2.y * qy + tri.e2.z * qz) * inv;
            if t > after && t < max_t {
                let hit_u = if ray.edge_slack > 0 { clamp(u,0,1) } else { u };
                let hit_v = if ray.edge_slack > 0 { clamp(bary_v,0,1-hit_u) } else { bary_v };
                if tree.masks.len != 0 {
                    let mask = tree.masks[tri.id];
                    if mask >= 0 {
                        let face .= tree.filters[mask];
                        if (face.cull && det <= 0) || !mask_visible(face,tree.opacity,hit_u,hit_v,ray.opacity_key) { continue; }
                    }
                }
                id = tri.id;
                max_t = t;
                hu = hit_u;
                hv = hit_v;
                if any_hit { return Hit { id, max_t, hu, hv }; }
            }
        }
    }
    return Hit { id, max_t, hu, hv };
}

fn mask_probe(tree: const Tree&, key: i64 = -1) -> MaskProbe {
    MaskProbe { tree.masks[..],tree.filters[..],tree.opacity[..],key }
}

// Borrowing the scene's pixels across frame-cache calls is unsafe. Copy
// each used alpha plane once, regardless of material or instance count.
fn prepare_masks(tree: Tree&, w: const World&, s: const Scene&) {
    tree.masks.clear();
    tree.filters.clear();
    tree.opacity.clear();
    if !masked_scene(s) { return; }
    var planes = dictionary<ImageSpan,i64> {};
    var offsets: i64[>..] = [];
    offsets.resize(s.textures.len,-1);
    tree.masks.resize(w.facets.len,-1);
    for &f,i in w.facets {
        let m .= s.materials[f.material];
        if !m.alpha_mask && !m.alpha_blend { continue; }
        let a .= w.vertices[f.idx.x];
        let b .= w.vertices[f.idx.y];
        let c .= w.vertices[f.idx.z];
        let ab = b.p-a.p;
        let ac = c.p-a.p;
        let n = cross(ab,ac);
        let normal = n/length_sq(n);
        let second = m.texture >= 0 && m.uv_sets.base_color == 1;
        let ua = if second { w.uvs1[f.idx.x] } else { a.uv };
        let ub = if second { w.uvs1[f.idx.y] } else { b.uv };
        let uc = if second { w.uvs1[f.idx.z] } else { c.uv };
        let uv = texture::transform_uv(m,ua)+m.uv_offset;
        var face = MaskFace { a.p,cross(ac,normal),cross(normal,ab),uv,
                              texture::transform_uv(m,ub-ua),texture::transform_uv(m,uc-ua),
                              m.alpha,m.alpha_cutoff };
        face.blend = m.alpha_blend;
        // Even a single-sided volume needs its exit boundary.
        face.cull = m.alpha_blend && !m.double_sided && m.thickness <= 0;
        face.normal = f.normal;
        if m.alpha_blend {
            // The rasterizer assigns each edge to one face. Keep its sample
            // stable under rigid and deforming motion using vertex IDs.
            face.interior = mix_bits(f.idx.x as u32) + mix_bits(f.idx.y as u32) + mix_bits(f.idx.z as u32);
            face.corners = [corner_id(f.object,a.p),corner_id(f.object,b.p),corner_id(f.object,c.p)];
        }
        if w.colors.len > 0 {
            let start = w.colors[f.idx.x].w;
            face.alpha = m.alpha*start;
            face.alpha_u = m.alpha*(w.colors[f.idx.y].w-start);
            face.alpha_v = m.alpha*(w.colors[f.idx.z].w-start);
        }
        if m.texture >= 0 {
            match s.textures[m.texture] {
                Image img => {
                    if img.alpha {
                        let count = img.width*img.height;
                        if offsets[m.texture] < 0 {
                            let span = image_span(s,m.texture,img.first,img.width,img.height);
                            let shared = planes.get(span);
                            if shared { offsets[m.texture] = shared; }
                            else {
                                offsets[m.texture] = tree.opacity.len;
                                planes.insert(span,tree.opacity.len);
                                tree.opacity.append(image_pixels(s,m.texture)[img.first+count..img.first+2*count]);
                            }
                        }
                        face.first = offsets[m.texture];
                        face.width = img.width;
                        face.height = img.height;
                        face.sampler = img.sampler;
                    }
                },
                Procedural _ => {},
            }
        }
        tree.masks[i] = tree.filters.len as i32;
        tree.filters.push(face);
    }
}
