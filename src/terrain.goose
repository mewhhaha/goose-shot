// Regular Y-up terrain. Build a single field, then sample or mesh subregions
// in any order. Tile coordinates and dimensions count vertices, not cells.
namespace terrain;
import .mesh;
import .textures;

struct Grid {
    columns: i64,
    rows: i64,
    origin: float3 = float3_0,    // XZ at sample (0,0), Y at zero input
    spacing: float2 = float2_1,  // world distance along X and Z
    uv_scale: f32 = 1.0,         // repeats per world unit
}

struct Relief {
    seed: u32 = 1,
    amplitude: f32 = 0.0,        // maximum absolute height offset
    wavelength: f32 = 32.0,      // world distance between coarse noise knots
    octaves: i64 = 5,
    ridge: f32 = 0.6,            // 0 smooth hills, 1 sharp ridges
}

root struct Field {
    grid: Grid = Grid { 0, 0 },
    heights: f32[>..] = [],      // world Y in row-major order
}

struct Ground {
    height: f32 = 0,
    normal: float3 = float3 { 0, 1, 0 },
    slope: f32 = 0,              // radians from horizontal
}

// Payloads in bytes, excluding allocator rounding and the caller's buffers.
// Zero means the dimensions are outside the indexed mesh representation.
fn field_bytes(columns: i64, rows: i64) -> i64 {
    if columns < 2 || rows < 2 || columns > 2147483647 / rows { return 0; }
    return columns * rows * 4;
}

fn tile_bytes(columns: i64, rows: i64) -> i64 {
    if field_bytes(columns,rows) == 0 { return 0; }
    return columns * rows * 32 + (columns - 1) * (rows - 1) * 24;
}

inline fn coordinate(start: f32, delta: f32, index: i64) -> f32 {
    (start + index * (delta as f64)) as f32
}

fn valid_axis(start: f32, delta: f32, count: i64, uv_scale: f32) -> bool {
    if !is_finite(start) || !mesh_positive(delta) { return false; }
    let end = coordinate(start,delta,count-1);
    let extent = max(abs(start),abs(end));
    // Keep distinct coordinates after conversion to the mesh's float32.
    return extent * 1.1920929e-7 <= delta && is_finite(extent*uv_scale);
}

fn valid(g: const Grid&) -> bool {
    field_bytes(g.columns,g.rows) > 0 && mesh_positive(g.uv_scale)
        && is_finite(g.origin.y)
        && valid_axis(g.origin.x,g.spacing.x,g.columns,g.uv_scale)
        && valid_axis(g.origin.z,g.spacing.y,g.rows,g.uv_scale)
}

fn valid(f: const Field&) -> bool {
    valid(f.grid) && f.heights.len == f.grid.columns*f.grid.rows
}

fn offset(x: f32, z: f32, r: const Relief&) -> f32 {
    var p = v(x / r.wavelength, 0, z / r.wavelength);
    var total: f32 = 0;
    var weight: f32 = 1;
    var sum: f32 = 0;
    for octave in r.octaves {
        let q = 2.0 * texture::noise(p,r.seed + (octave as u32)) - 1.0;
        total += weight * lerp(q,1.0-2.0*abs(q),r.ridge);
        sum += weight;
        weight *= 0.5;
        // Rotate each octave to avoid aligning fine details with coarse cells.
        p = v(1.6*p.x+1.2*p.z,0,1.6*p.z-1.2*p.x);
    }
    return r.amplitude * clamp(total/sum,-1.0,1.0);
}

// Input heights are signed linear samples. units converts one sample unit to
// world distance. Reject invalid configurations before replacing the field.
fn build(f: Field&, g: Grid, r: Relief = Relief {}, samples: const f32[:] = [],
         units: f32 = 1.0, max_bytes: i64 = 536870912) -> const u8[:] {
    if !valid(g) { return "invalid terrain grid or insufficient coordinate precision"; }
    if field_bytes(g.columns,g.rows) > max_bytes { return "terrain field exceeds byte budget"; }
    let n = g.columns * g.rows;
    if !mesh_positive(units) || (samples.len != 0 && samples.len != n) {
        return "terrain needs one height per vertex and positive height units";
    }
    if !is_finite(r.amplitude) || r.amplitude < 0 || !mesh_positive(r.wavelength)
       || r.octaves < 1 || r.octaves > 12 || !(r.ridge >= 0 && r.ridge <= 1) {
        return "invalid terrain relief";
    }
    let endx = coordinate(g.origin.x,g.spacing.x,g.columns-1);
    let endz = coordinate(g.origin.z,g.spacing.y,g.rows-1);
    let extent = max(max(abs(g.origin.x),abs(endx)),max(abs(g.origin.z),abs(endz)));
    if r.amplitude > 0 && extent / r.wavelength > 1e7 {
        return "terrain noise scale too small for world coordinates";
    }
    var peak: f64 = 0;
    for h in samples {
        if !is_finite(h) { return "non-finite terrain height"; }
        peak = max(peak, abs(h as f64));
    }
    if peak*units + abs(g.origin.y) + r.amplitude > 3.4028234e38 {
        return "terrain elevation exceeds float32 range";
    }
    f.grid = g;
    f.heights.resize(n,0.0);
    for row in g.rows {
        let z = coordinate(g.origin.z,g.spacing.y,row);
        for col in g.columns {
            let i = row*g.columns + col;
            var y: f64 = g.origin.y;
            if samples.len > 0 { y += (samples[i] as f64) * units; }
            if r.amplitude > 0 { y += offset(coordinate(g.origin.x,g.spacing.x,col),z,r); }
            f.heights[i] = y as f32;
        }
    }
    return "";
}

// Exact world-space bounds, including any edits made after generation.
fn height_range(f: const Field&) -> f32, f32, bool {
    if !valid(f) { return 0.0,0.0,false; }
    var lo = f.heights[0];
    var hi = lo;
    for h in f.heights {
        if !is_finite(h) { return 0.0,0.0,false; }
        lo = min(lo,h);
        hi = max(hi,h);
    }
    return lo,hi,true;
}

// Centered differences on the parent grid. Only the outer world boundary
// needs one-sided differences. Use the actual rounded positions in the mesh.
fn vertex_normal(f: const Field&, col: i64, row: i64) -> float3 {
    let g .= f.grid;
    let left = max(0,col-1);
    let right = min(col+1,g.columns-1);
    let top = max(0,row-1);
    let bottom = min(row+1,g.rows-1);
    let dx = (coordinate(g.origin.x,g.spacing.x,right) as f64) - coordinate(g.origin.x,g.spacing.x,left);
    let dz = (coordinate(g.origin.z,g.spacing.y,bottom) as f64) - coordinate(g.origin.z,g.spacing.y,top);
    let x = ((f.heights[row*g.columns+left] as f64) - f.heights[row*g.columns+right]) / dx;
    let z = ((f.heights[top*g.columns+col] as f64) - f.heights[bottom*g.columns+col]) / dz;
    let scale = 1.0 / sqrt(x*x+z*z+1.0);
    return v((x*scale) as f32,scale as f32,(z*scale) as f32);
}

// Snap the cell search to the same float32 coordinates used by tile().
fn cell(p: f32, start: f32, delta: f32, count: i64) -> i64, f32 {
    if !(p >= start && p <= coordinate(start,delta,count-1)) { return -1,0.0; }
    var i = min(floor(((p as f64)-start)/delta) as i64,count-2);
    if i > 0 && coordinate(start,delta,i) > p { i--; }
    else if i < count-2 && coordinate(start,delta,i+1) < p { i++; }
    let a = coordinate(start,delta,i);
    let b = coordinate(start,delta,i+1);
    return i, (((p as f64)-a)/((b as f64)-a)) as f32;
}

// The diagonal runs from (0,0) to (1,1). Interpolate the same triangle
// as tile(), including the smooth normal used by the renderer.
fn sample(f: const Field&, xz: float2) -> Ground, bool {
    if !valid(f) { return Ground {},false; }
    let g .= f.grid;
    let col, u = cell(xz.x,g.origin.x,g.spacing.x,g.columns);
    let row, t = cell(xz.y,g.origin.z,g.spacing.y,g.rows);
    if col < 0 || row < 0 { return Ground {},false; }
    let cx = col + (if u >= t { 1 } else { 0 });
    let cz = row + (if u >= t { 0 } else { 1 });
    let a = 1.0 - max(u,t);
    let b = abs(u-t);
    let c = min(u,t);
    let i = row*g.columns+col;
    let y = (f.heights[i] as f64)*a + (f.heights[cz*g.columns+cx] as f64)*b
          + (f.heights[i+g.columns+1] as f64)*c;
    let n = vertex_normal(f,col,row)*a + vertex_normal(f,cx,cz)*b + vertex_normal(f,col+1,row+1)*c;
    if !is_finite(y as f32) || !mesh_finite(n) { return Ground {},false; }
    let normal = mesh_unit(n, v(0,1,0));
    let slope = trig::atan2(sqrt(normal.x*normal.x+normal.z*normal.z),normal.y);
    return Ground { y as f32, normal, slope },true;
}

// Append a rectangular tile. Neighboring tiles share their final row or column.
fn tile(m: Mesh&, f: const Field&, x: i64, z: i64, columns: i64, rows: i64,
        max_bytes: i64 = 536870912) -> const u8[:] {
    let g .= f.grid;
    let bytes = tile_bytes(columns,rows);
    if !valid(f) || bytes == 0 || x < 0 || z < 0 || x > g.columns-columns || z > g.rows-rows {
        return "terrain tile outside the field";
    }
    if m.positions.len != m.uvs.len || m.positions.len != m.normals.len {
        return "terrain destination needs a normal and a UV per vertex";
    }
    if bytes > max_bytes || m.positions.len > 2147483647-columns*rows {
        return "terrain tile exceeds byte or vertex budget";
    }
    let start = m.positions.len;
    let face_start = m.faces.len;
    for row in z..z+rows {
        let first = m.positions.len;
        let pz = coordinate(g.origin.z,g.spacing.y,row);
        for col in x..x+columns {
            let px = coordinate(g.origin.x,g.spacing.x,col);
            let py = f.heights[row*g.columns+col];
            let normal = vertex_normal(f,col,row);
            // A field may have been edited after build(), including samples
            // just outside this tile that contribute to its border normals.
            if !is_finite(py) || !mesh_finite(normal) {
                m.positions.resize(start);
                m.normals.resize(start);
                m.uvs.resize(start);
                if m.uvs1.len > 0 { m.uvs1.resize(start); }
                if m.colors.len > 0 { m.colors.resize(start); }
                m.faces.resize(face_start);
                return "non-finite terrain height or normal";
            }
            m.positions.push(v(px,py,pz));
            m.normals.push(normal);
            m.uvs.push(float2 { px*g.uv_scale,pz*g.uv_scale });
            if m.uvs1.len > 0 { m.uvs1.push(float2_0); }
            if m.colors.len > 0 { m.colors.push(float4_1); }
        }
        if row > z { mesh_strip(m,first,first-columns,columns-1); }
    }
    return "";
}
