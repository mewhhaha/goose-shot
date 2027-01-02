namespace normal_bake;
import .projection;
import .asset_tangents;
import .bake_texture;

struct Settings {
    width: i64 = 512,
    height: i64 = 512,
    outward: f32 = 0.15,
    inward: f32 = 0.15,
    padding: i64 = 4,
    uv_set: u8 = 0,
    min_cos: f32 = 0, // target normal vs. source winding and interpolated normal
}

struct Stats {
    covered: i64 = 0,
    hits: i64 = 0,
    missed: i64 = 0,
    padded: i64 = 0,
    degenerate_uv: i64 = 0,
    degenerate_source: i64 = 0,
    degenerate_target: i64 = 0,
    peak_distance: f64 = 0,
    failed_face: i64 = -1,
}

root struct Result {
    settings: Settings = Settings {},
    stats: Stats = Stats {},
    pixels: float3[>..] = [], // linear RGB
    coverage: u8[>..] = [],   // 0 empty, 1 projected, 2 padded, 3 missed
}

struct Corner {
    x: f64, y: f64, p: float3, normal: float3, tangent: float3, sign: f32,
}

fn corners(dst: Corner[>..]&, target: const Mesh&, cfg: Settings, xf: Transform,
           world: float4x4, authored: const float4[:] = []) -> const u8[:] {
    let range = asset::whole_mesh(target);
    let issue = asset::check_mesh(target,range);
    if issue != "" { return issue; }
    if !asset::valid_transform(xf) { return "invalid normal bake target transform"; }
    let second = cfg.uv_set == 1;
    if second && !range.has_uv1 { return "normal bake needs TEXCOORD_1"; }
    var sums: asset::TangentSum[>..] = [];
    if authored.len == 0 { asset::tangent_sums(target,range,sums,second); }
    else if authored.len != range.vertex_count { return "invalid normal bake tangent count"; }
    let shear = world != float4x4_identity;
    let linear = to3x3(world);
    let det = determinant(linear);
    if !is_finite(det) || det == 0 { return "invalid normal bake target matrix"; }
    let inverse_t = transpose(inverse(linear));
    let flip = if shear { det < 0 } else { ((xf.scale.x < 0) != (xf.scale.y < 0)) != (xf.scale.z < 0) };
    let rotation = normalize(xf.rotation);
    for i in range.vertex_count {
        let local = asset::unit_normal(target.normals[i]);
        let frame = if authored.len > 0 { authored[i] } else { asset::tangent_frame(local,sums[i]) };
        if abs(frame.w) != 1 { return "invalid normal bake tangent sign"; }
        let axis = v(frame.x,frame.y,frame.z);
        let t = if shear { mul(linear,axis) } else { rotate(rotation,axis*xf.scale) };
        let n = if shear { mul(inverse_t,local) } else { rotate(rotation,local/xf.scale) };
        let p = if shear { mul(linear,target.positions[i])+xyz(world[3]) }
                else { rotate(rotation,target.positions[i]*xf.scale)+xf.translation };
        let uv = if second { target.uvs1[i] } else { target.uvs[i] };
        if !(uv.x >= 0 && uv.x <= 1 && uv.y >= 0 && uv.y <= 1) { return "normal bake needs UVs in [0,1]"; }
        if !mesh_finite(p) || !mesh_positive(length_sq(t)) || !mesh_positive(length_sq(n)) {
            return "invalid normal bake target frame";
        }
        dst.push(Corner { (uv.x as f64)*cfg.width-0.5,(uv.y as f64)*cfg.height-0.5,
                          p,normalize(n),normalize(t),if flip { -frame.w } else { frame.w } });
    }
    return "";
}

fn sample(out: Result&, w: const World&, tree: const Tree&, i: i64,
          a: const Corner&, b: const Corner&, c: const Corner&, u: f64, v0: f64, face: float3) {
    let wa = (1-u-v0) as f32;
    let wb = u as f32;
    let wc = v0 as f32;
    let n = mesh_unit(a.normal*wa+b.normal*wb+c.normal*wc,float3_0);
    let raw = a.tangent*wa+b.tangent*wb+c.tangent*wc;
    let t = mesh_unit(raw-n*dot(n,raw),float3_0);
    let bitangent = cross(n,t)*(if dot(n,face) < 0 { -a.sign } else { a.sign });
    out.stats.covered++;
    out.coverage[i] = 3;
    if n == float3_0 || t == float3_0 { out.stats.missed++; return; }
    let p = projection::wide(a.p)*(1-u-v0)+projection::wide(b.p)*u+projection::wide(c.p)*v0;
    let cfg .= out.settings;
    let hit = projection::cast(w,tree,p,n,cfg.inward,cfg.outward,cfg.min_cos);
    if hit.face < 0 { out.stats.missed++; return; }
    let local = v(dot(hit.normal,t),dot(hit.normal,bitangent),dot(hit.normal,n));
    out.pixels[i] = (normalize(local)+float3_1)*0.5;
    out.coverage[i] = 1;
    out.stats.hits++;
    out.stats.peak_distance = max(out.stats.peak_distance,abs(hit.distance));
}

// Use the same half-open scanlines as the color baker. A missed projection
// still owns its texel, so a second island cannot hide an overlap.
fn raster(out: Result&, w: const World&, tree: const Tree&,
          var a: Corner, var b: Corner, var c: Corner, mixed: bool) -> const u8[:] {
    var face = float3_0;
    if mixed {
        // Different variant charts cannot share a generated TANGENT.
        // Match surface_axes on the unsorted face, including reflections.
        let ab = b.p-a.p;
        let ac = c.p-a.p;
        face = cross(ab,ac);
        let side: f32 = if (b.x-a.x)*(c.y-a.y) < (b.y-a.y)*(c.x-a.x) { -1 } else { 1 };
        let du = (ab*((c.y-a.y) as f32)-ac*((b.y-a.y) as f32))*side;
        a.tangent = du; b.tangent = du; c.tangent = du;
        a.sign = side; b.sign = side; c.sign = side;
    }
    if a.y > b.y { swap(a,b); }
    if b.y > c.y { swap(b,c); }
    if a.y > b.y { swap(a,b); }
    let bx = b.x-a.x;
    let by = b.y-a.y;
    let cx = c.x-a.x;
    let cy = c.y-a.y;
    let area = bx*cy-by*cx;
    let cfg .= out.settings;
    if abs(area) < 1e-20*cfg.width*cfg.height { out.stats.degenerate_uv++; return ""; }
    if length_sq(cross(projection::wide(b.p)-projection::wide(a.p),
                       projection::wide(c.p)-projection::wide(a.p))) == 0 {
        out.stats.degenerate_target++;
        return "";
    }
    if a.sign != b.sign || a.sign != c.sign { return "split the target at mirrored UV seams"; }
    let slope = cx/cy;
    let upper = if by == 0 { 0.0 } else { bx/by };
    let lower = if b.y == c.y { 0.0 } else { (c.x-b.x)/(c.y-b.y) };
    for y in (ceil(a.y) as i64)..(ceil(c.y) as i64) {
        let dy = y-a.y;
        let u = a.x+dy*slope;
        let v0 = if y < b.y { a.x+dy*upper } else { b.x+(y-b.y)*lower };
        let left = ceil(min(u,v0)) as i64;
        let right = ceil(max(u,v0)) as i64;
        for x in left..right {
            let i = y*cfg.width+x;
            if out.coverage[i] != 0 { return "normal bake needs disjoint target UVs"; }
            let dx = x-a.x;
            sample(out,w,tree,i,a,b,c,(dx*cy-dy*cx)/area,(dy*bx-dx*by)/area,face);
        }
    }
    return "";
}

// The target owns the output charts. Both transforms map local mesh
// coordinates into the same space. Projection limits use world units.
fn project(out: Result&, source: const Mesh&, target: const Mesh&, cfg: Settings = Settings {},
           source_transform: Transform = Transform {}, target_transform: Transform = Transform {}) -> const u8[:] {
    project_chart(out,source,target,cfg,source_transform,target_transform,float4x4_identity)
}

fn project_chart(out: Result&, source: const Mesh&, target: const Mesh&, cfg: Settings,
                 source_transform: Transform, target_transform: Transform, world: float4x4,
                 authored: const float4[:] = [], mixed: bool = false) -> const u8[:] {
    out.settings = cfg;
    out.stats = Stats {};
    out.pixels.clear();
    out.coverage.clear();
    if !file_format::texture_size(cfg.width,cfg.height) || cfg.padding < 0 || cfg.uv_set > 1 ||
       !(cfg.min_cos >= 0 && cfg.min_cos < 1 && cfg.inward >= 0 && cfg.outward >= 0 &&
         mesh_positive(max(cfg.inward,cfg.outward)) && is_finite(cfg.inward) && is_finite(cfg.outward)) {
        return "invalid normal bake dimensions or limits";
    }
    var vertices: Corner[>..] = [];
    let err = corners(vertices,target,cfg,target_transform,world,authored);
    if err != "" { return err; }
    var w = World {};
    var tree = Tree {};
    let issue = projection::build(w,tree,source,source_transform);
    out.stats.degenerate_source = source.faces.len-w.facets.len;
    if issue != "" { return issue; }
    out.pixels.resize(cfg.width*cfg.height,v(0.5,0.5,1));
    out.coverage.resize(cfg.width*cfg.height,0);
    for f,i in target.faces {
        let problem = raster(out,w,tree,vertices[f.x],vertices[f.y],vertices[f.z],mixed);
        if problem != "" { out.stats.failed_face = i; return problem; }
    }
    if out.stats.covered == 0 { return "no texel centers covered by target UVs"; }
    if cfg.padding > 0 && out.stats.hits > 0 {
        atlas::dilate(out.pixels,out.coverage,cfg.width,cfg.padding);
        for value in out.coverage { if value == 2 { out.stats.padded++; } }
    }
    return "";
}

// Attach to a single instance. Never change another user's shared material.
fn bake(s: Scene&, out: Result&, source_id: i64, target_id: i64,
        cfg: Settings = Settings {}) -> i32,const u8[:] {
    if source_id < 0 || source_id >= s.instances.len || target_id < 0 || target_id >= s.instances.len {
        return -1,"invalid normal bake instance";
    }
    let high = s.instances[source_id];
    let low = s.instances[target_id];
    if low.original >= 0 { return -1,"restore the target default before normal baking"; }
    let variants = looks::validate(s);
    if variants != "" { return -1,variants; }
    if low.tangent < -1 || low.tangent >= s.tangent_streams.len { return -1,"invalid normal bake tangent binding"; }
    if low.material < 0 || low.material >= s.materials.len { return -1,"invalid target material"; }
    var mat = s.materials[low.material];
    if mat.unlit_base { return -1,"normal baking needs a lit target material"; }
    if mat.uv_scale != float2_1 || mat.uv_offset != float2_0 || mat.uv_rotation != 0 {
        return -1,"normal bake requires an identity material UV transform";
    }
    var source = Mesh {};
    var target = Mesh {};
    let src = extract_mesh(source,s,high.mesh);
    if src != "" { return -1,src; }
    var replacement = asset::FrameCache {};
    let mesh,tangent,world,hierarchy = asset::frame_source(s,target_id,replacement);
    if hierarchy != "" { return -1,hierarchy; }
    let dst = extract_mesh(target,s,mesh);
    if dst != "" { return -1,dst; }
    var authored = s.tangents[..0];
    if tangent != -1 {
        if tangent < 0 || tangent >= s.tangent_streams.len { return -1,"invalid normal bake tangent binding"; }
        let binding = s.tangent_streams[tangent];
        let count = target.positions.len;
        if binding.mesh != mesh || !asset::check_range(binding.first,count,s.tangents.len) {
            return -1,"invalid normal bake tangent stream";
        }
        if binding.generated_uv < 0 { authored = s.tangents[binding.first..binding.first+count]; }
    }
    var sets: i32[>..] = [];
    asset::tangent_sets(s,sets);
    let mixed = asset::mixed_destination(s,low,sets,cfg.uv_set);
    let err = project_chart(out,source,target,cfg,high.transform,low.transform,world,authored,mixed);
    if err != "" { return -1,err; }
    if out.stats.hits == 0 { return -1,"no source points within normal bake limits"; }
    let problem = asset::destination_frame(s,target_id,cfg.uv_set,mixed,replacement);
    if problem != "" { return -1,problem; }
    let id,issue = texture_linear(s,cfg.width,cfg.height,out.pixels);
    if issue != "" { return -1,issue; }
    mat.normal_texture = id;
    mat.uv_sets.normal = cfg.uv_set;
    mat.normal_scale = 1;
    atlas::bind_material(s,target_id,mat);
    asset::bind_frame(s,target_id,cfg.uv_set,replacement.values);
    return id,"";
}
