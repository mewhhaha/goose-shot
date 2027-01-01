// Signed distance modeling and streaming surface nets. Distances are negative
// inside. Move a primitive by subtracting its center from the sample point.
namespace sdf;
import .mesh;

fn sphere(p: float3, radius: f32) -> f32 { length(p) - radius }

// Half extents describe the outer dimensions, including the corner rounding.
fn box(p: float3, half: float3, rounding: f32 = 0.0) -> f32 {
    let r = clamp(rounding, 0.0, min(half.x, min(half.y, half.z)));
    let q = v(abs(p.x) - half.x + r, abs(p.y) - half.y + r, abs(p.z) - half.z + r);
    let outside = v(max(q.x, 0.0), max(q.y, 0.0), max(q.z, 0.0));
    length(outside) + min(max(q.x, max(q.y, q.z)), 0.0) - r
}

fn cylinder(p: float3, radius: f32, half_height: f32) -> f32 {
    let x = sqrt(p.x * p.x + p.z * p.z) - radius;
    let y = abs(p.y) - half_height;
    length(float2 { max(x, 0.0), max(y, 0.0) }) + min(max(x, y), 0.0)
}

fn torus(p: float3, major: f32, minor: f32) -> f32 {
    let r = sqrt(p.x * p.x + p.z * p.z) - major;
    sqrt(r * r + p.y * p.y) - minor
}

fn capsule(p: float3, a: float3, b: float3, radius: f32) -> f32 {
    let axis = b - a;
    let d = length_sq(axis);
    if d == 0.0 { return sphere(p - a, radius); }
    let t = clamp(dot(p - a, axis) / d, 0.0, 1.0);
    sphere(p - a - axis * t, radius)
}

fn union(a: f32, b: f32) -> f32 { min(a, b) }
fn intersect(a: f32, b: f32) -> f32 { max(a, b) }
fn subtract(a: f32, b: f32) -> f32 { max(a, -b) }
fn shell(d: f32, thickness: f32) -> f32 { abs(d) - thickness * 0.5 }

// The polynomial blend has continuous first derivatives at both ends.
// Outside the blend width, each operation agrees with the hard boolean.
fn smooth_union(a: f32, b: f32, width: f32) -> f32 {
    let h = width - abs(a - b);
    if h <= 0.0 { return min(a, b); }
    min(a, b) - 0.25 * h * (h / width)
}

fn smooth_intersect(a: f32, b: f32, width: f32) -> f32 { -smooth_union(-a, -b, width) }
fn smooth_subtract(a: f32, b: f32, width: f32) -> f32 { -smooth_union(-a, b, width) }

struct Grid {
    cells: int3,
    // Upper bound on distance change per scene unit. Zero disables pruning.
    lipschitz: f32 = 1.0,
}

struct Stats {
    tiles: i64 = 0,
    active_tiles: i64 = 0,
    samples: i64 = 0,
    vertices: i64 = 0,
    triangles: i64 = 0,
}

// Each tile spans at most 8x8x8 cells. Keep two adjacent sample planes
// per active tile, including the last row and column of corner values.
struct Tile {
    x: i64, y: i64,
    width: i64, height: i64,
    samples: f32[162] = default<f32[162]>(),
    signs: i64[18] = default<i64[18]>(),
}

fn crosses(a: f32, b: f32) -> bool { (a < 0.0) != (b < 0.0) }

fn crossing(sum: float3&, count: i64&, a: f32, b: f32, start: float3, direction: float3) {
    if crosses(a, b) {
        sum += start + direction * (a / (a - b));
        count += 1;
    }
}

// The twelve edges of a cell as pairs of corners, along X, Y and Z, and the
// four edges around each of its six faces.
const EDGES: u8[2][12] = [[0,1],[2,3],[4,5],[6,7],[0,2],[1,3],[4,6],[5,7],[0,4],[1,5],[2,6],[3,7]];
const SIDES: u8[4][6] = [[4,6,8,10],[5,7,9,11],[0,2,8,9],[1,3,10,11],[0,1,4,5],[2,3,6,7]];

// Which sheet of the surface crosses each edge of a cell. Two sheets can
// pass through one cell. Joined in one vertex they would pinch the mesh.
struct Sheets { edge: u8[12] = [0;12], count: u8 = 0 }

// On a face whose corners alternate, the surface goes around each inside
// corner. Both cells next to the face see the same corners and agree.
fn sheets(bits: i64) -> Sheets {
    var out = Sheets {};
    var open: bool[12] = [false;12];
    for e,i in EDGES { open[i] = ((bits >> e[0])&1) != ((bits >> e[1])&1); out.edge[i] = i as u8; }
    for side in SIDES {
        var crossed = 0;
        for i in side { if open[i] { crossed += 1; } }
        for i in side { for j in side {
            if i >= j || !open[i] || !open[j] { continue; }
            var joined = crossed == 2;
            if crossed == 4 {
                for a in EDGES[i] { for b in EDGES[j] { if a == b && ((bits >> a)&1) != 0 { joined = true; } } }
            }
            if !joined { continue; }
            let from = max(out.edge[i],out.edge[j]);
            let to = min(out.edge[i],out.edge[j]);
            for &x in out.edge { if x == from { x = to; } }
        } }
    }
    // Number the sheets from zero.
    var label: u8[12] = [255;12];
    for &x,i in out.edge {
        if !open[i] { x = 0; continue; }
        if label[x] == 255 { label[x] = out.count; out.count += 1; }
        x = label[x];
    }
    out
}

// The mean crossing of one sheet.
fn sheet_vertex(d: f32[8], split: const Sheets&, n: u8) -> float3 {
    var sum = float3_0;
    var count = 0;
    for e,i in EDGES {
        if split.edge[i] != n { continue; }
        let a: i64 = e[0];
        let axis = if i < 4 { v(1,0,0) } else if i < 8 { v(0,1,0) } else { v(0,0,1) };
        crossing(sum,count,d[e[0]],d[e[1]],v(a&1,(a >> 1)&1,a >> 2),axis);
    }
    let p = sum/count;
    v(clamp(p.x,0.0001,0.9999),clamp(p.y,0.0001,0.9999),clamp(p.z,0.0001,0.9999))
}

// A cell's first vertex and the signs of its corners.
struct Spot { first: i32 = 0, bits: u8 = 0 }

fn through(table: const Sheets[256]&, s: Spot, edge: i64) -> i32 { s.first+table[s.bits].edge[edge] }

// Average crossing points on the twelve edges of a mixed-sign cell.
// Corner number is x + 2y + 4z. Keep the vertex slightly inside its cell
// so an exact grid-corner zero cannot collapse adjacent quads.
fn vertex(d: f32[8]) -> float3 {
    var sum = float3_0;
    var count = 0;
    let x = v(1, 0, 0);
    let y = v(0, 1, 0);
    let z = v(0, 0, 1);
    crossing(sum, count, d[0], d[1], float3_0, x);
    crossing(sum, count, d[2], d[3], y, x);
    crossing(sum, count, d[4], d[5], z, x);
    crossing(sum, count, d[6], d[7], y + z, x);
    crossing(sum, count, d[0], d[2], float3_0, y);
    crossing(sum, count, d[1], d[3], x, y);
    crossing(sum, count, d[4], d[6], z, y);
    crossing(sum, count, d[5], d[7], x + z, y);
    crossing(sum, count, d[0], d[4], float3_0, z);
    crossing(sum, count, d[1], d[5], x, z);
    crossing(sum, count, d[2], d[6], y, z);
    crossing(sum, count, d[3], d[7], x + y, z);
    let p = sum / count;
    return v(clamp(p.x, 0.0001, 0.9999), clamp(p.y, 0.0001, 0.9999), clamp(p.z, 0.0001, 0.9999));
}

// Differentiate the trilinear interpolant in world space. This reuses the
// eight corner samples, including for anisotropic grids.
fn normal(d: f32[8], p: float3, step: float3) -> float3 {
    let dx = lerp(lerp(d[1] - d[0], d[3] - d[2], p.y),
                  lerp(d[5] - d[4], d[7] - d[6], p.y), p.z);
    let dy = lerp(lerp(d[2] - d[0], d[3] - d[1], p.x),
                  lerp(d[6] - d[4], d[7] - d[5], p.x), p.z);
    let dz = lerp(lerp(d[4] - d[0], d[5] - d[1], p.x),
                  lerp(d[6] - d[2], d[7] - d[3], p.x), p.y);
    mesh_unit(v(dx, dy, dz) / step, v(0, 1, 0))
}

// A sign-changing grid edge has four incident cells. Their surface vertices
// form a quad. Pick the shorter diagonal and orient toward positive distance.
fn quad(m: Mesh&, a: i32, b: i32, c: i32, d: i32, outward: bool) {
    let ac = length_sq(m.positions[a] - m.positions[c]);
    let bd = length_sq(m.positions[b] - m.positions[d]);
    let left = if outward { b } else { d };
    let right = if outward { d } else { b };
    if ac <= bd {
        mesh_face(m, a, left, c);
        mesh_face(m, a, c, right);
    } else {
        mesh_face(m, a, left, right);
        mesh_face(m, c, right, left);
    }
}

fn cell(m: Mesh&, ids: i32[:], nx: i64, ny: i64, x: i64, y: i64, z: i64,
        lo: float3, step: float3, d: f32[8]) {
    let inside = d[0] < 0.0;
    let p = vertex(d);
    let coord = v(x, y, z) + p;
    let uv = float2 { coord.x / nx, coord.y / ny };
    let id = m.positions.len as i32;
    mesh_vertex(m, lo + coord * step, normal(d, p, step), uv);

    let layer = nx * ny;
    let here = (z & 1) * layer + y * nx + x;
    let prev = ((z + 1) & 1) * layer + y * nx + x;
    ids[here] = id;
    if y > 0 && z > 0 && crosses(d[0], d[1]) {
        quad(m, id, ids[here - nx], ids[prev - nx], ids[prev], inside);
    }
    if z > 0 && x > 0 && crosses(d[0], d[2]) {
        quad(m, id, ids[prev], ids[prev - 1], ids[here - 1], inside);
    }
    if x > 0 && y > 0 && crosses(d[0], d[4]) {
        quad(m, id, ids[here - 1], ids[here - nx - 1], ids[here - nx], inside);
    }
}

// The same with a vertex for each sheet, so that two sheets in one cell
// stay apart. A sheet that folds back through a face can still pinch.
fn sheet_cell(m: Mesh&, ids: Spot[:], table: const Sheets[256]&, nx: i64, ny: i64, x: i64, y: i64, z: i64,
        lo: float3, step: float3, d: f32[8]) {
    let inside = d[0] < 0.0;
    var bits = 0;
    for value,i in d { if value < 0.0 { bits |= 1 << i; } }
    let me = Spot { m.positions.len as i32,bits as u8 };
    let count = table[bits].count;
    for n in count {
        let p = if count == 1 { vertex(d) } else { sheet_vertex(d,table[bits],n) };
        let coord = v(x, y, z) + p;
        let uv = float2 { coord.x / nx, coord.y / ny };
        mesh_vertex(m, lo + coord * step, normal(d, p, step), uv);
    }

    let layer = nx * ny;
    let here = (z & 1) * layer + y * nx + x;
    let prev = ((z + 1) & 1) * layer + y * nx + x;
    ids[here] = me;
    if y > 0 && z > 0 && crosses(d[0], d[1]) {
        quad(m, through(table,me,0), through(table,ids[here - nx],1), through(table,ids[prev - nx],3), through(table,ids[prev],2), inside);
    }
    if z > 0 && x > 0 && crosses(d[0], d[2]) {
        quad(m, through(table,me,4), through(table,ids[prev],6), through(table,ids[prev - 1],7), through(table,ids[here - 1],5), inside);
    }
    if x > 0 && y > 0 && crosses(d[0], d[4]) {
        quad(m, through(table,me,8), through(table,ids[here - 1],9), through(table,ids[here - nx - 1],11), through(table,ids[here - nx],10), inside);
    }
}

// Stream slabs in ascending Z. Within a slab, tiles are ordered by Y and X,
// so all four cells around a crossing have been visited when we emit its quad.
fn surface<F>(m: Mesh&, lo: float3, hi: float3, grid: Grid) -> Stats {
    var stats = Stats {};
    let nx: i64 = grid.cells.x;
    let ny: i64 = grid.cells.y;
    let nz: i64 = grid.cells.z;
    if nx < 1 || ny < 1 || nz < 1 || !mesh_finite(lo) || !mesh_finite(hi) { return stats; }
    let step = (hi - lo) / v(nx, ny, nz);
    if !mesh_positive(step.x) || !mesh_positive(step.y) || !mesh_positive(step.z) { return stats; }
    let first = m.positions.len;
    let start_faces = m.faces.len;
    var ids: Spot[>..] = [];
    ids.resize(2 * nx * ny, Spot {});
    var table: Sheets[256] = [Sheets {};256];
    for &row,bits in table { row = sheets(bits); }
    var tiles: Tile[>..] = [];
    for kz in 0..((nz + 7) / 8) {
        let z0 = 8 * kz;
        let depth = min(8, nz - z0);
        tiles.clear();
        for ky in 0..((ny + 7) / 8) {
            let y = 8 * ky;
            let h = min(8, ny - y);
            for kx in 0..((nx + 7) / 8) {
                let x = 8 * kx;
                let w = min(8, nx - x);
                stats.tiles += 1;
                // With a Lipschitz bound, even the farthest corner cannot
                // change sign if the center is sufficiently far from zero.
                if grid.lipschitz > 0.0 {
                    let half = v(w, h, depth) * step * 0.5;
                    let center = lo + v(x, y, z0) * step + half;
                    let dist: f32 = F(center);
                    stats.samples += 1;
                    if abs(dist) > length(half) * grid.lipschitz * 1.00001 { continue; }
                }
                tiles.push(Tile { x: x, y: y, width: w, height: h });
                stats.active_tiles += 1;
                stats.samples += (w + 1) * (h + 1) * (depth + 1);
            }
        }
        for z in z0..(z0 + depth + 1) {
            let top = (z & 1) * 81;
            let base = 81 - top;
            let row = (z & 1) * 9;
            for &tile in tiles {
                for j in 0..(tile.height + 1) {
                    var bits = 0;
                    for i in 0..(tile.width + 1) {
                        let p = lo + v(tile.x + i, tile.y + j, z) * step;
                        let value: f32 = F(p);
                        tile.samples[top + j * 9 + i] = value;
                        if value < 0.0 { bits |= 1 << i; }
                    }
                    tile.signs[row + j] = bits;
                }
                if z == z0 { continue; }
                let s .= tile.samples;
                for j in tile.height {
                    // Each bit groups four corners with the same X on two
                    // consecutive rows and layers. Combine neighboring bits
                    // to find every mixed cell in this row before loading it.
                    let a0 = tile.signs[j];
                    let a1 = tile.signs[j + 1];
                    let b0 = tile.signs[j + 9];
                    let b1 = tile.signs[j + 10];
                    let negative = a0 | a1 | b0 | b1;
                    let positive = ~(a0 & a1 & b0 & b1);
                    var candidates = (negative | (negative >> 1)) & (positive | (positive >> 1))
                                     & ((1 << tile.width) - 1);
                    while candidates != 0 {
                        let i = ctz(candidates as u64);
                        candidates &= candidates - 1;
                        let a = base + j * 9 + i;
                        let b = top + j * 9 + i;
                        let d = [s[a], s[a + 1], s[a + 9], s[a + 10],
                                 s[b], s[b + 1], s[b + 9], s[b + 10]];
                        sheet_cell(m, ids, table, nx, ny, tile.x + i, tile.y + j, z - 1, lo, step, d);
                    }
                }
            }
        }
    }
    stats.vertices = m.positions.len - first;
    stats.triangles = m.faces.len - start_faces;
    return stats;
}

fn surface<F>(m: Mesh&, lo: float3, hi: float3, cells: i64) -> Stats {
    if cells < 1 || cells > 2147483647 { return Stats {}; }
    let n = cells as i32;
    return surface(m, lo, hi, Grid { cells: int3 { n, n, n } }) { p => F(p) };
}
