// Streamable terrain patches. Export in a small scene coordinate system
// and place that system in the larger world using a separate integer origin.
namespace chunks;
import .ecology;
import .interchange;
import .image;
import .coverage;
import .wind;
import dictionary;
import os;

struct Layout {
    cells: i64 = 16,             // square tiles, even number of fine intervals
    world_x_mm: i64 = 0,         // world placement of local (0,0,0)
    world_y_mm: i64 = 0,
    world_z_mm: i64 = 0,
    albedo: float3 = float3 { 0.21,0.29,0.12 },
}

struct Prototype {
    id: i64,                     // asset-ID.glb, optionally also asset-ID.png
    layer: ecology::Layer,
    collider: float3 = float3_0, // full box size, zero disables
    center: float3 = float3_0,   // collider center relative to model pivot
    card_size: f32 = 0,          // square side, zero retains geometry at distance
    card_y: f32 = 0,             // offset from pivot to center of billboard
    wind: bool = false,          // accompanying wind bundle
}

fn origin(g: terrain::Grid, t: biome::Tile) -> float3 {
    return v(terrain::coordinate(g.origin.x,g.spacing.x,t.column),g.origin.y,
             terrain::coordinate(g.origin.z,g.spacing.y,t.row));
}

// A tile contains 2×2 fine cells per coarse cell. Preserve the entire rim.
// An edge fan uses the true center sample and only splits outer edges.
// Interior edges are always a single segment, including between fans.
fn coarse_cell(m: Mesh&, ids: const i32[:], x: i64, z: i64, size: i64) {
    let a = z*size+x;
    let b = a+2*size;
    let c = b+2;
    let d = a+2;
    if x > 0 && z > 0 && x+3 < size && z+3 < size {
        mesh_face(m,ids[a],ids[b],ids[c]);
        mesh_face(m,ids[a],ids[c],ids[d]);
        return;
    }
    let center = ids[a+size+1];
    let ring = [a,a+size,b,b+1,c,c-size,d,d-1,a];
    var prev = ids[a];
    for next in ring[1..] {
        let id = ids[next];
        if id < 0 { continue; }
        mesh_face(m,center,prev,id);
        prev = id;
    }
}

// Builds either mesh in its own local frame. Both use the same parent
// normals and the same texel-center mapping. starts indexes coarse faces.
fn build(m: Mesh&, starts: i32[>..]&, f: const terrain::Field&, t: biome::Tile,
         coarse: bool) -> const u8[:] {
    let n = t.columns;
    let g = f.grid;
    if !terrain::valid(f) || n != t.rows || n < 5 || n > 513 || n%2 != 1
        || t.column < 0 || t.row < 0 || t.column > g.columns-n || t.row > g.rows-n {
        return "expected a square tile of 4 to 512 even terrain intervals";
    }
    let base = origin(g,t);
    m.positions.clear();
    m.normals.clear();
    m.uvs.clear();
    m.uvs1.clear();
    m.colors.clear();
    m.faces.clear();
    starts.clear();
    var ids: i32[>..] = [];
    ids.resize(n*n,-1);
    for z in n {
        for x in n {
            if coarse {
                let edge = x == 0 || z == 0 || x+1 == n || z+1 == n;
                let corner = x%2 == 0 && z%2 == 0;
                let center = x%2 == 1 && z%2 == 1 && (x == 1 || z == 1 || x+2 == n || z+2 == n);
                if !edge && !corner && !center { continue; }
            }
            let col = t.column+x;
            let row = t.row+z;
            let pos = v(terrain::coordinate(g.origin.x,g.spacing.x,col),f.heights[row*g.columns+col],
                        terrain::coordinate(g.origin.z,g.spacing.y,row))-base;
            let normal = terrain::vertex_normal(f,col,row);
            if !mesh_finite(pos) || !mesh_finite(normal) { return "non-finite chunk geometry"; }
            ids[z*n+x] = m.positions.len as i32;
            m.positions.push(pos);
            m.normals.push(normal);
            m.uvs.push(float2 { (x+0.5)/n,(z+0.5)/n });
        }
        if z > 0 && !coarse { mesh_strip(m,z*n,(z-1)*n,n-1); }
    }
    if coarse {
        for row in n/2 {
            for col in n/2 {
                starts.push(m.faces.len as i32);
                coarse_cell(m,ids,col*2,row*2,n);
            }
        }
        starts.push(m.faces.len as i32);
    }
    return "";
}

fn area(a: float3, b: float3) -> f64 {
    return (a.z as f64)*b.x-(a.x as f64)*b.z;
}

// Evaluate exactly the rendered triangles, including the boundary fans.
// Input and returned height are in the same local scene frame as the field.
fn height(m: const Mesh&, starts: const i32[:], g: terrain::Grid, t: biome::Tile,
          p: float2) -> f32,bool {
    let n = t.columns;
    let side = n/2;
    if !terrain::valid(g) || n < 5 || n > 513 || n%2 != 1 || n != t.rows || starts.len != side*side+1
        || t.column < 0 || t.row < 0 || t.column > g.columns-n || t.row > g.rows-n {
        return 0,false;
    }
    let col,u = terrain::cell(p.x,g.origin.x,g.spacing.x,g.columns);
    let row,w = terrain::cell(p.y,g.origin.z,g.spacing.y,g.rows);
    if col < 0 || row < 0 { return 0,false; }
    let x = col-t.column;
    let z = row-t.row;
    if x+u < 0 || z+w < 0 || x+u > n-1 || z+w > n-1 { return 0,false; }
    let i = min(max(z,0)/2,side-1)*side+min(max(x,0)/2,side-1);
    let base = origin(g,t);
    let q = v(p.x,0,p.y)-base;
    if starts[i] < 0 || starts[i+1] > m.faces.len || starts[i+1] < starts[i] { return 0,false; }
    for j in (starts[i] as i64)..(starts[i+1] as i64) {
        let face = m.faces[j];
        if face.x < 0 || face.y < 0 || face.z < 0 || face.x >= m.positions.len ||
           face.y >= m.positions.len || face.z >= m.positions.len { return 0,false; }
        let a = m.positions[face.x];
        let b = m.positions[face.y];
        let c = m.positions[face.z];
        let det = area(b-a,c-a);
        if det <= 0 { continue; }
        let v1 = area(q-a,c-a)/det;
        let v2 = area(b-a,q-a)/det;
        let v0 = 1-v1-v2;
        if min(v0,min(v1,v2)) >= -0.000002 {
            return (v0*a.y+v1*b.y+v2*c.y+base.y) as f32,true;
        }
    }
    return 0,false;
}

// Capture an upright prototype around its root at (0,0,0). The default
// card is a relightable albedo cutout with straight sRGB and coverage.
fn capture(s: Scene&, path: const u8[:], p: Prototype, pixels: i64 = 128) -> const u8[:] {
    if !mesh_positive(p.card_size) || !is_finite(p.card_y) || pixels < 8 || pixels > 2048
        || s.instances.len == 0 { return "invalid billboard settings or empty model"; }
    let old = s.camera;
    s.camera = Camera { eye: v(0,p.card_y,p.card_size*2), aim: v(0,p.card_y,0), ortho_height: p.card_size };
    let cfg = Render { width: pixels, height: pixels, spp: 4, pass: Pass.Albedo, transparent: true };
    var color: float3[>..] = [];
    var alpha: f32[>..] = [];
    ::render_covered(s,cfg,color,alpha);
    s.camera = old;
    var visible = false;
    for a,i in alpha {
        if a <= 0 { continue; }
        if i%pixels == 0 || i%pixels == pixels-1 || i < pixels || i >= pixels*(pixels-1) {
            return "impostor clips the capture window";
        }
        visible = true;
    }
    if !visible { return "empty impostor"; }
    return ::save_frame(path,cfg,Grade { curve: Curve.SRGB, despeckle: false },color,false,alpha);
}

fn vec3(out: u8[>..]&, p: float3) {
    format(out,"[",p.x,",",p.y,",",p.z,"]");
}

fn changed(path: const u8[:], data: const u8[:]) -> bool {
    var old: u8[>..] = [];
    if read_file(path,old) && old == data { return true; }
    return write_file_atomic(path,data);
}

fn write_geometry(path: const u8[:], m: const Mesh&, cfg: Layout, t: biome::Tile,
                  atlas: const biome::Atlas&, palette: const biome::Surface[:]) -> const u8[:] {
    var scene = Scene {};
    var mat = Material { albedo: cfg.albedo, roughness: 0.9 };
    if palette.len > 0 {
        let surface,err = biome::material(scene,atlas,t,palette);
        if err != "" { return err; }
        mat = surface;
        mat.uv_scale = float2_1;
        mat.uv_offset = float2_0;
    }
    instance(scene,add_mesh(scene,m),Transform {},mat);
    let checked = asset::check_scene(scene);
    if checked != "" { return checked; }
    var data: u8[>..] = [];
    let err = asset::write_gltf(data,scene,true);
    if err != "" { return err; }
    if !changed(path,data) { return "unable to write terrain GLB"; }
    return "";
}

fn owner(p: f32, start: f32, spacing: f32, count: i64, cells: i64) -> i64 {
    let i,u = terrain::cell(p,start,spacing,count);
    if i < 0 { return -1; }
    let boundary = u == 1 && p == terrain::coordinate(start,spacing,i+1);
    return min(i+(if boundary { 1 } else { 0 }),count-2)/cells;
}

fn instances(folder: const u8[:], name: const u8[:], f: const terrain::Field&, t: biome::Tile,
             mesh: const Mesh&, starts: const i32[:], placements: const ecology::Placement[:],
             next: const i64[:], head: i64) -> i64,const u8[:] {
    var out: u8[>..] = [];
    let base = origin(f.grid,t);
    out.append("{\"version\":1,\"instances\":[");
    var count = 0;
    var i = head;
    while i >= 0 {
        let p = placements[i];
        let xf = p.transform;
        let local = xf.translation-base;
        let q = xf.rotation;
        let point = ecology::location(xf);
        let ground,ok = terrain::sample(f,point);
        let coarse,found = height(mesh,starts,f.grid,t,point);
        let far_y = local.y+(coarse-ground.height);
        if !found || !ok || !mesh_finite(local) || !is_finite(far_y) { return 0,"invalid placement height"; }
        if count > 0 { out.push(','); }
        format(out,"{\"id\":\"",p.id,"\",\"prototype\":\"",p.prototype,"\",\"translation\":");
        vec3(out,local);
        format(out,",\"coarse_y\":",far_y,",\"rotation\":[",q.x,",",q.y,",",q.z,",",q.w,"],\"scale\":");
        vec3(out,xf.scale);
        out.push('}');
        count++;
        i = next[i];
    }
    out.append("]}\n");
    if !changed(str(folder,"/",name),out) { return 0,"unable to write chunk instances"; }
    return count,"";
}

fn describe(out: u8[>..]&, p: Prototype) {
    let names = ["tree","rock","deadwood","shrub","fern","grass","flower","mushroom"];
    format(out,"{\"id\":\"",p.id,"\",\"model\":\"asset-",p.id,".glb\",\"layer\":\"",
           names[ecology::slot(p.layer)],"\",\"wind\":",p.wind,",\"collider\":");
    if p.collider == float3_0 {
        out.append("null");
    } else {
        out.append("{\"shape\":\"box\",\"size\":");
        vec3(out,p.collider);
        out.append(",\"center\":");
        vec3(out,p.center);
        out.push('}');
    }
    if p.card_size > 0 {
        format(out,",\"card\":{\"image\":\"asset-",p.id,".png\",\"size\":",p.card_size,
               ",\"center_y\":",p.card_y,"}");
    }
    out.push('}');
}

fn tile(folder: const u8[:], out: u8[>..]&, cfg: Layout, f: const terrain::Field&, x: i64, z: i64,
        nx: i64, nz: i64, placements: const ecology::Placement[:], head: i64, next: const i64[:],
        atlas: const biome::Atlas&, palette: const biome::Surface[:]) -> const u8[:] {
    let n = cfg.cells;
    let t = biome::Tile { x*n,z*n,n+1,n+1 };
    let base = origin(f.grid,t);
    var m = Mesh {};
    var starts: i32[>..] = [];
    let id = str("tile-",x,"-",z);
    let near = str(id,"-0.glb");
    let far = str(id,"-1.glb");
    let data = str(id,".json");
    let built = build(m,starts,f,t,false);
    if built != "" { return built; }
    let fine = m.faces.len;
    let hi_err = write_geometry(str(folder,"/",near),m,cfg,t,atlas,palette);
    if hi_err != "" { return hi_err; }
    var lo = m.positions[0];
    var hi = lo;
    for pos in m.positions {
        lo = min3(lo,pos);
        hi = max3(hi,pos);
    }
    let reduced = build(m,starts,f,t,true);
    if reduced != "" { return reduced; }
    let lo_err = write_geometry(str(folder,"/",far),m,cfg,t,atlas,palette);
    if lo_err != "" { return lo_err; }
    let count,err = instances(folder,data,f,t,m,starts,placements,next,head);
    if err != "" { return err; }
    if x > 0 || z > 0 { out.push(','); }
    format(out,"{\"coord\":[",x,",",z,"],\"origin\":");
    vec3(out,base);
    out.append(",\"min\":");
    vec3(out,lo+base);
    out.append(",\"max\":");
    vec3(out,hi+base);
    out.append(",\"neighbors\":[");
    var first = true;
    for d in [int3 { -1,0,0 },int3 { 1,0,0 },int3 { 0,0,-1 },int3 { 0,0,1 }] {
        let a = x+d.x;
        let b = z+d.z;
        if a >= 0 && b >= 0 && a < nx && b < nz {
            if !first { out.push(','); }
            format(out,"[",a,",",b,"]");
            first = false;
        }
    }
    format(out,"],\"lod\":[{\"file\":\"",near,"\",\"step\":1,\"triangles\":",fine,
           "},{\"file\":\"",far,"\",\"step\":2,\"triangles\":",m.faces.len,"}],",
           "\"collision\":{\"shape\":\"trimesh\",\"file\":\"",near,"\"},",
           "\"instances\":\"",data,"\",\"count\":",count,"}");
    return "";
}

// The optional biome palette bakes the same color and finish fields for
// both LODs. Pass an empty atlas and omit the palette for a solid material.
// The caller supplies one shared model per prototype in the output folder.
fn save(folder: const u8[:], cfg: Layout, f: const terrain::Field&, prototypes: const Prototype[:],
        placements: const ecology::Placement[:], atlas: const biome::Atlas&,
        palette: const biome::Surface[:] = []) -> const u8[:] {
    let g = f.grid;
    let n = cfg.cells;
    if folder.len == 0 || !terrain::valid(f) || n < 4 || n > 512 || n%2 != 0
        || (g.columns-1)%n != 0 || (g.rows-1)%n != 0 || !texture::valid_rgb(cfg.albedo)
        || (palette.len > 0 && atlas.grid != g) { return "invalid terrain layout or atlas"; }
    let nx = (g.columns-1)/n;
    let nz = (g.rows-1)/n;
    var index = dictionary<i64,i64> {};
    var out: u8[>..] = [];
    format(out,"{\"version\":1,\"up\":\"+Y\",\"world_origin_mm\":[\"",cfg.world_x_mm,"\",\"",
           cfg.world_y_mm,"\",\"",cfg.world_z_mm,"\"],\"columns\":",nx,",\"rows\":",nz,
           ",\"cells\":",n,",\"prototypes\":[");
    for p,i in prototypes {
        if p.id < 0 || !index.insert(p.id,i) || !mesh_finite(p.center) || !mesh_finite(p.collider)
            || (p.collider != float3_0 && !(p.collider.x > 0 && p.collider.y > 0 && p.collider.z > 0))
            || !(p.card_size >= 0 && is_finite(p.card_size) && is_finite(p.card_y)) {
            return "invalid or duplicate chunk prototype";
        }
        if i > 0 { out.push(','); }
        describe(out,p);
    }
    out.append("],\"tiles\":[");
    var heads: i64[>..] = [];
    heads.resize(nx*nz,-1);
    var next: i64[>..] = [];
    next.resize(placements.len,-1);
    var ids = dictionary<i64,bool> {};
    for reverse in placements.len {
        let i = placements.len-reverse-1;
        let p = placements[i];
        let tr = p.transform;
        let k = index.get(p.prototype);
        if !k || prototypes[k].layer != p.layer || p.id <= 0 || !ids.insert(p.id,true)
            || !mesh_finite(tr.translation) || !mesh_finite(tr.scale)
            || !(tr.scale.x > 0 && tr.scale.y > 0 && tr.scale.z > 0 && abs(length_sq(tr.rotation)-1) < 0.0001) {
            return "invalid chunk placement, duplicate ID or missing prototype";
        }
        if prototypes[k].wind && !wind::transform_ok(tr) {
            return "wind placements require positive uniform scale";
        }
        let x = owner(tr.translation.x,g.origin.x,g.spacing.x,g.columns,n);
        let z = owner(tr.translation.z,g.origin.z,g.spacing.y,g.rows,n);
        if x < 0 || z < 0 { return "placement outside chunk domain"; }
        let key = z*nx+x;
        next[i] = heads[key];
        heads[key] = i;
    }
    for z in nz {
        for x in nx {
            let err = tile(folder,out,cfg,f,x,z,nx,nz,placements,heads[z*nx+x],next,atlas,palette);
            if err != "" { return err; }
        }
    }
    out.append("]}\n");
    if !changed(str(folder,"/chunks.json"),out) { return "unable to write terrain manifest"; }
    return "";
}
