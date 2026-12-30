// One shared environmental field drives named terrain layers and independent
// vegetation density. Keep the parent atlas when extracting adjacent tiles.
namespace biome;
import .terrain;
import .image;
import json;

struct Band {
    low: f32 = -1e20,
    high: f32 = 1e20,
    feather: f32 = 0, // extension beyond each endpoint
}

struct Layer {
    name: const u8[:],
    elevation: Band = Band {},
    slope: Band = Band {}, // degrees
    moisture: Band = Band {},
    water: Band = Band {}, // distance to water in world units
    aspect: float2 = float2_0, // preferred downhill heading in XZ
    influence: f32 = 0,        // aspect influence
    strength: f32 = 1,
    variation: f32 = 0,        // signed noise response
    vegetation: f32 = 0,       // vegetation coverage per unit of material
}

struct Input {
    elevation: f32,
    slope: f32,
    aspect: float2,
    moisture: f32,
    water: f32,
    noise: f32,
    exclusion: f32,
}

struct Paint { sample: i64, layer: i64, opacity: f32 = 1 }
struct Entry { start: i64, end: i64, vegetation: f32 }

root struct Atlas {
    grid: terrain::Grid = terrain::Grid { 0,0 },
    inputs: Input[>..] = [],
    entries: Entry[>..] = [],
    names: u8[>..] = [],
    weights: f32[>..] = [], // sample index * layer count + layer
}

struct Tile { column: i64, row: i64, columns: i64, rows: i64 }

struct Surface {
    albedo: float3,
    roughness: f32,
    normal: float3 = float3 { 0,0,1 }, // tangent space, +Z up
    bump: f32 = 0,                      // fine relief from the shared noise
}

fn valid(b: Band) -> bool {
    is_finite(b.low) && b.low <= b.high && is_finite(b.high)
        && b.feather >= 0 && is_finite(b.feather)
}

fn unit_range(x: f32) -> bool { x >= 0 && x <= 1 }

fn valid(p: const Layer&) -> bool {
    return p.name.len > 0 && p.name.len <= 255 && valid(p.elevation) && valid(p.slope)
        && valid(p.moisture) && valid(p.water) && unit_range(p.influence)
        && unit_range(p.strength) && abs(p.variation) <= 1 && unit_range(p.vegetation)
        && (p.influence == 0 || mesh_positive(length_sq(p.aspect)));
}

inline fn gate(x: f32, b: Band) -> f32 {
    let d = max(b.low-x,x-b.high);
    if d <= 0 { return 1; }
    if d >= b.feather { return 0; }
    let t = d/b.feather;
    return clamp(1-t*t*(3-2*t),0.0,1.0);
}

fn coverage(q: Input, p: const Layer&) -> f32 {
    let gates = gate(q.elevation,p.elevation)*gate(q.slope,p.slope)
              * gate(q.moisture,p.moisture)*gate(q.water,p.water);
    var amount = gates*p.strength*(1+p.variation*(2*q.noise-1));
    if p.influence > 0 {
        let facing = max(0.0,dot(q.aspect,normalize(p.aspect)));
        amount *= 1-p.influence*(1-facing);
    }
    return clamp(amount,0.0,1.0);
}

fn name(a: const Atlas&, layer: i64) -> const u8[:] {
    if layer < 0 || layer >= a.entries.len { return ""; }
    let e = a.entries[layer];
    return a.names[e.start..e.end];
}

// Earlier layers claim coverage first. Unclaimed area goes to fallback.
// Paint strokes then blend in order over the normalized result.
fn build(a: Atlas&, field: const terrain::Field&, layers: const Layer[:],
         moisture: const f32[:] = [], water: const f32[:] = [], exclusion: const f32[:] = [],
         strokes: const Paint[:] = [], fallback: i64 = 0, seed: u32 = 1,
         wavelength: f32 = 12, max_bytes: i64 = 536870912) -> const u8[:] {
    let n = field.heights.len;
    let k = layers.len;
    if !terrain::valid(field) || k == 0 || k > 16 || fallback < 0 || fallback >= k
        || !mesh_positive(wavelength) { return "invalid biome field, layers or scale"; }
    if (moisture.len != 0 && moisture.len != n) || (water.len != 0 && water.len != n)
        || (exclusion.len != 0 && exclusion.len != n) { return "expected one biome input per vertex"; }
    for w in moisture { if !unit_range(w) { return "biome moisture outside 0 to 1"; } }
    for d in water { if !(d >= 0 && is_finite(d)) { return "invalid biome water distance"; } }
    for w in exclusion { if !unit_range(w) { return "biome exclusion outside 0 to 1"; } }
    for h in field.heights { if !is_finite(h) { return "non-finite biome height"; } }
    var bytes = n*(32+4*k)+k*24;
    for &p,i in layers {
        if !valid(p) { return "invalid biome layer"; }
        for &earlier in layers[..i] { if p.name == earlier.name { return "duplicate biome name"; } }
        bytes += p.name.len;
    }
    if bytes > max_bytes { return "biome exceeds byte budget"; }
    for stroke in strokes {
        if stroke.sample < 0 || stroke.sample >= n || stroke.layer < 0 || stroke.layer >= k
            || !unit_range(stroke.opacity) { return "invalid biome stroke"; }
    }
    let g = field.grid;
    let x1 = terrain::coordinate(g.origin.x,g.spacing.x,g.columns-1);
    let z1 = terrain::coordinate(g.origin.z,g.spacing.y,g.rows-1);
    let extent = max(max(abs(x1),abs(g.origin.x)),max(abs(z1),abs(g.origin.z)));
    if extent/wavelength > 1e7 { return "biome noise scale too small for world coordinates"; }
    a.grid = g;
    a.entries.clear();
    a.names.clear();
    for &p in layers {
        let first = a.names.len;
        a.names.append(p.name);
        a.entries.push(Entry { first,a.names.len,p.vegetation });
    }
    a.inputs.clear();
    a.weights.clear();
    for h,i in field.heights {
        let col = i%g.columns;
        let row = i/g.columns;
        let x = terrain::coordinate(g.origin.x,g.spacing.x,col);
        let z = terrain::coordinate(g.origin.z,g.spacing.y,row);
        let normal = terrain::vertex_normal(field,col,row);
        let horiz = float2 { normal.x,normal.z };
        let slope = trig::atan2(length(horiz),normal.y)*57.29578;
        let aspect = if length_sq(horiz) > 0 { normalize(horiz) } else { float2_0 };
        let wet: f32 = if moisture.len == 0 { 0 } else { moisture[i] };
        let shore: f32 = if water.len == 0 { 1e20 } else { water[i] };
        let empty: f32 = if exclusion.len == 0 { 0 } else { exclusion[i] };
        let noise = texture::noise(v(x/wavelength,0,z/wavelength),seed);
        let q = Input { h,slope,aspect,wet,shore,noise,empty };
        a.inputs.push(q);
        var remaining: f32 = 1;
        for &p in layers {
            let w = remaining*coverage(q,p);
            a.weights.push(w);
            remaining -= w;
        }
        a.weights[i*k+fallback] += remaining;
    }
    for stroke in strokes {
        let pos = stroke.sample*k;
        for j in k { a.weights[pos+j] *= 1-stroke.opacity; }
        a.weights[pos+stroke.layer] += stroke.opacity;
    }
    return "";
}

fn value(a: const Atlas&, i: i64, layer: i64, plants: bool) -> f32 {
    let k = a.entries.len;
    if !plants { return a.weights[i*k+layer]; }
    var amount: f32 = 0;
    if layer >= 0 {
        amount = a.weights[i*k+layer]*a.entries[layer].vegetation;
    } else {
        for entry,j in a.entries { amount += a.weights[i*k+j]*entry.vegetation; }
    }
    return clamp(amount*(1-a.inputs[i].exclusion),0.0,1.0);
}

// Layer -1 combines all plant types. Exclusions never recolor the ground.
fn density(dst: f32[>..]&, a: const Atlas&, layer: i64 = -1) -> bool {
    if a.entries.len == 0 || layer < -1 || layer >= a.entries.len { return false; }
    dst.clear();
    for i in a.inputs.len { dst.push(value(a,i,layer,true)); }
    return true;
}

// Bilinear lookup for world-space placement, independent of render tiles.
fn sample(a: const Atlas&, point: float2, layer: i64, plants: bool = false) -> f32,bool {
    let g = a.grid;
    if a.entries.len == 0 || layer < -1 || (layer < 0 && !plants) || layer >= a.entries.len {
        return 0,false;
    }
    let col,u = terrain::cell(point.x,g.origin.x,g.spacing.x,g.columns);
    let row,v0 = terrain::cell(point.y,g.origin.z,g.spacing.y,g.rows);
    if col < 0 || row < 0 { return 0,false; }
    let i = row*g.columns+col;
    let j = i+g.columns;
    let top = lerp(value(a,i,layer,plants),value(a,i+1,layer,plants),u);
    let bottom = lerp(value(a,j,layer,plants),value(a,j+1,layer,plants),u);
    return lerp(top,bottom,v0),true;
}

fn valid(a: const Atlas&, t: Tile) -> bool {
    let g = a.grid;
    return a.entries.len > 0 && t.column >= 0 && t.row >= 0 && t.columns >= 2 && t.rows >= 2
        && t.columns <= g.columns-t.column && t.rows <= g.rows-t.row
        && file_format::texture_size(t.columns,t.rows);
}

// Largest-remainder quantization. All channels together sum to exactly 255,
// even when a sample crosses the boundary between two RGB textures.
fn quantize(a: const Atlas&, i: i64) -> u8[18] {
    var values: u8[18] = [0;18];
    var fraction: f64[16] = [0;16];
    let k = a.entries.len;
    var total: f64 = 0;
    for j in k { total += a.weights[i*k+j]; }
    var rest = 255;
    for j in k {
        let w = (a.weights[i*k+j] as f64)*255/total;
        let base = floor(w);
        values[j] = base as u8;
        rest -= values[j];
        fraction[j] = w-base;
    }
    for pass in rest {
        var best = 0;
        for j in k { if fraction[j] > fraction[best] { best = j; } }
        values[best] += 1;
        fraction[best] = -1;
    }
    return values;
}

fn mapping(a: const Atlas&, t: Tile) -> float2,float2 {
    let g = a.grid;
    let x = terrain::coordinate(g.origin.x,g.spacing.x,t.column);
    let z = terrain::coordinate(g.origin.z,g.spacing.y,t.row);
    let scale = float2 { 1/(g.spacing.x*t.columns),1/(g.spacing.y*t.rows) };
    let offset = float2 { 0.5/t.columns-x*scale.x,0.5/t.rows-z*scale.y };
    return scale,offset;
}

// For one terrain tile in row-major order, address texel centers directly.
// Large world coordinates can lose the half-texel shift in scale + offset.
fn local_uv(m: Mesh&, t: Tile, surface: Material&) -> bool {
    if terrain::field_bytes(t.columns,t.rows) == 0 || m.positions.len != t.columns*t.rows
        || m.uvs.len != m.positions.len { return false; }
    for &uv,i in m.uvs {
        uv = float2 { (i%t.columns+0.5)/t.columns,(i/t.columns+0.5)/t.rows };
    }
    surface.uv_scale = float2_1;
    surface.uv_offset = float2_0;
    surface.uv_rotation = 0;
    return true;
}

fn index(a: const Atlas&, t: Tile, i: i64) -> i64 {
    (t.row+i/t.columns)*a.grid.columns+t.column+i%t.columns
}

// Each map is raw linear RGB8. The manifest is written after its images.
fn save(a: const Atlas&, t: Tile, prefix: const u8[:]) -> const u8[:] {
    if !valid(a,t) || prefix.len == 0 { return "invalid biome tile or prefix"; }
    let g = a.grid;
    let scale,offset = mapping(a,t);
    if !texture::finite2(scale) || !texture::finite2(offset) { return "invalid biome transform"; }
    let x = terrain::coordinate(g.origin.x,g.spacing.x,t.column);
    let z = terrain::coordinate(g.origin.z,g.spacing.y,t.row);
    var out: u8[>..] = [];
    out.append("{\"version\":1,\"transfer\":\"linear\",\"range\":[0,1],\"encoding\":\"RGB8_UNORM\",");
    out.append("\"orientation\":{\"top_left\":\"min_x_min_z\",\"columns\":\"+X\",\"rows\":\"+Z\"},");
    format(out,"\"first\":[",t.column,",",t.row,"],\"size\":[",t.columns,",",t.rows,"],");
    format(out,"\"origin_xz\":[",x,",",z,"],\"spacing_xz\":[",g.spacing.x,",",g.spacing.y,"],");
    format(out,"\"uv_scale\":[",scale.x,",",scale.y,"],\"uv_offset\":[",offset.x,",",offset.y,"],\"maps\":[");
    let count = (a.entries.len+2)/3;
    let n = t.columns*t.rows;
    var pixels: u8[>..] = [];
    pixels.resize(n*count*3,0);
    for i in n {
        let q = quantize(a,index(a,t,i));
        for j in a.entries.len { pixels[(j/3*n+i)*3+j%3] = q[j]; }
    }
    for slot in count {
        let file = str(prefix,"-",slot,".png");
        let err = save_rgb(file,t.columns,t.rows,pixels[slot*n*3..(slot+1)*n*3],false);
        if err != "" { return err; }
        var start = 0;
        for c,i in file { if c == '/' || c == '\\' { start = i+1; } }
        if slot > 0 { out.push(','); }
        out.append("{\"file\":");
        json::format_string(out,file[start..]);
        out.append(",\"channels\":[");
        for j in 3 {
            if j > 0 { out.push(','); }
            let layer = slot*3+j;
            if layer < a.entries.len { json::format_string(out,name(a,layer)); }
            else { out.append("null"); }
        }
        out.append("]}");
    }
    out.append("]}\n");
    if !write_file_atomic(str(prefix,".json"),out) { return "unable to write biome manifest"; }
    return "";
}

fn detail(a: const Atlas&, i: i64) -> float3 {
    let g = a.grid;
    let x = i%g.columns;
    let z = i/g.columns;
    let left = i-min(x,1);
    let right = i+min(g.columns-1-x,1);
    let top = i-min(z,1)*g.columns;
    let bottom = i+min(g.rows-1-z,1)*g.columns;
    return v(a.inputs[left].noise-a.inputs[right].noise,a.inputs[top].noise-a.inputs[bottom].noise,0);
}

// Reference bake using the same normalized bytes as the exported maps.
// Only albedo is color. Normal detail and roughness stay linear throughout.
fn material(s: Scene&, a: const Atlas&, t: Tile, surfaces: const Surface[:]) -> Material,const u8[:] {
    if !valid(a,t) || surfaces.len != a.entries.len { return Material {},"expected one surface per biome layer"; }
    for p in surfaces {
        if !texture::valid_rgb(p.albedo) || max(p.albedo.x,max(p.albedo.y,p.albedo.z)) > 1
            || !unit_range(p.roughness) || !(p.normal.z > 0 && mesh_positive(length_sq(p.normal)))
            || !(p.bump >= 0 && p.bump <= 10) { return Material {},"invalid biome surface"; }
    }
    let world,offset = mapping(a,t);
    let scale = world/a.grid.uv_scale;
    if !texture::finite2(scale) || !texture::finite2(offset) { return Material {},"invalid material transform"; }
    let n = t.columns*t.rows;
    let color = texture::image(s,t.columns,t.rows);
    let start = s.texels.len;
    s.texels.resize(start+n,float3_0);
    let rough = texture::image(s,t.columns,t.rows);
    s.texels.resize(start+2*n,float3_0);
    let normal = texture::image(s,t.columns,t.rows);
    s.texels.resize(start+3*n,float3_0);
    for i in n {
        let sample = index(a,t,i);
        let q = quantize(a,sample);
        let relief = detail(a,sample);
        var base = float3_0;
        var finish: f32 = 0;
        var dir = float3_0;
        for p,j in surfaces {
            if q[j] == 0 { continue; }
            let w: f32 = q[j]/255.0;
            base += p.albedo*w;
            finish += p.roughness*w;
            dir += normalize(normalize(p.normal)+relief*p.bump)*w;
        }
        s.texels[start+i] = base;
        s.texels[start+n+i] = v(1,finish,0);
        s.texels[start+2*n+i] = (normalize(dir)+float3_1)*0.5;
    }
    return Material { albedo: float3_1, roughness: 1, texture: color,
                      metallic_roughness_texture: rough, normal_texture: normal,
                      uv_scale: scale, uv_offset: offset },"";
}
