// Y-up octahedral impostors. A tile is a square orthographic sensor.
// Albedo, object-space normals, axial depth and coverage share a hit test.
namespace impostor;
import .impostor;

struct Octahedral {
    grid: i64 = 5, size: i64 = 96, pivot: float3 = float3_0,
    hemisphere: bool = false,
    margin: i64 = 2, padding: i64 = 1, extrude: i64 = 1,
    limit: i64 = 8192, texture_bytes: i64 = 268435456,
    spp: i64 = 4,
}

root struct OctBake {
    color: sprite::Sheet&, normal: sprite::Sheet&, depth: sprite::Sheet&,
    views: ViewData[>..] = [],
    pivot: float3 = float3_0, span: f32 = 0,
    depth_min: f32 = 0, depth_max: f32 = 0,
    bottom: f32 = 0, top: f32 = 0, radial: f32 = 0,
    hemisphere: bool = false,
}

inline fn sign_nonzero(x: f32) -> f32 { if x < 0 { -1.0 } else { 1.0 } }

// Return a coordinate in [0,1]^2. For the upper hemisphere, clamp a view
// below the horizon to the same azimuth at Y=0. At nadir choose +Z.
fn oct_encode(direction: float3, hemi: bool = false) -> float2 {
    if !finite3(direction) || direction == float3_0 { return float2 { -1,-1 }; }
    var n = direction/max(abs(direction.x),max(abs(direction.y),abs(direction.z)));
    if hemi && n.y < 0 {
        n.y = 0;
        if n == float3_0 { n.z = 1; }
    }
    let denom = abs(n.x)+abs(n.y)+abs(n.z);
    let x = n.x/denom;
    let z = n.z/denom;
    var p = float2 { x,z };
    if hemi {
        // Rotate the upper diamond 45 degrees and fill the square.
        p = float2 { x+z,z-x };
    } else if n.y < 0 {
        p = float2 { (1-abs(z))*sign_nonzero(x),(1-abs(x))*sign_nonzero(z) };
    }
    return float2 { clamp(0.5+0.5*p.x,0.0,1.0),clamp(0.5+0.5*p.y,0.0,1.0) };
}

fn oct_decode(uv: float2, hemi: bool = false) -> float3 {
    if !(uv.x >= 0 && uv.x <= 1 && uv.y >= 0 && uv.y <= 1) { return float3_0; }
    let a = 2*uv.x-1;
    let b = 2*uv.y-1;
    if hemi {
        let x = (a-b)*0.5;
        let z = (a+b)*0.5;
        return unit(v(x,max(0.0,1-abs(x)-abs(z)),z));
    }
    let y = 1-abs(a)-abs(b);
    if y < 0 { return unit(v((1-abs(b))*sign_nonzero(a),y,(1-abs(a))*sign_nonzero(b))); }
    unit(v(a,y,b))
}

// A closed grid duplicates mirrored boundary directions. The texture
// budget includes all three padded RGBA8 planes, without mipmaps.
fn oct_plan(layout: sprite::Layout&, options: Octahedral) -> i64, const u8[:] {
    let n = options.grid;
    if n < 3 || n > 65 || n%2 == 0 { return 0,"octahedral grid needs an odd side from 3 to 65"; }
    let size = options.size;
    if size < 4 || size > 8192 || options.margin < 1 || options.margin >= (size+1)/2 ||
       !finite3(options.pivot) || options.spp < 1 || options.spp > 256 {
        return 0,"invalid octahedral tile size, pivot, margin or sample count";
    }
    let settings = sprite::Settings { columns: n,padding: options.padding,extrude: options.extrude,limit: options.limit };
    var grid = sprite::Layout {};
    let issue = sprite::plan(grid,size,size,n*n,settings);
    if issue.len != 0 { return 0,issue; }
    let bytes = grid.width*grid.height*12;
    if bytes > options.texture_bytes { return bytes,"octahedral atlas exceeds texture budget"; }
    layout = grid;
    return bytes,"";
}

fn oct_camera(pivot: float3, direction: float3, span: f32, distance: f32) -> Camera {
    var up = v(0,1,0);
    if abs(direction.y) > 0.999999 { up = v(0,0,-sign_nonzero(direction.y)); }
    Camera { eye: pivot+direction*distance,aim: pivot,up: up,ortho_height: span,near: min(0.001,distance*0.25) }
}

// Decode a covered texel into scene units using the inner pixel center.
fn reconstruct(frame: ViewData, uv: float2, span: f32, depth: f32) -> float3 {
    frame.eye + frame.forward*depth + frame.right*((uv.x-0.5)*span) + frame.up*((0.5-uv.y)*span)
}

inline fn unorm(value: f32) -> u8 { floor(clamp(value,0.0,1.0)*255.0+0.5) as u8 }

struct Pixel {
    color: float3 = float3_0, normal: float3 = float3_0,
    depth: f64 = 0, count: f32 = 0,
}

root struct Tile {
    colors: u8[>..] = [], normals: u8[>..] = [], depths: u8[>..] = [],
    hits: Visible[>..] = [], accum: Pixel[>..] = [],
}

fn encode_pixel(tile: Tile&, i: i64, px: const Pixel&, table: const GradeStep[:], low: f32, high: f32, spp: i64) {
    let j = 4*i;
    let a = unorm(px.count/spp);
    tile.colors[j+3] = a;
    tile.normals[j+3] = a;
    tile.depths[j+3] = a;
    if a == 0 {
        for c in 3 { tile.colors[j+c] = 0; tile.normals[j+c] = 0; tile.depths[j+c] = 0; }
        return;
    }
    let rgb = px.color/px.count;
    let n = unit(px.normal);
    tile.colors[j] = grade_byte(rgb.x,table);
    tile.colors[j+1] = grade_byte(rgb.y,table);
    tile.colors[j+2] = grade_byte(rgb.z,table);
    tile.normals[j] = unorm(0.5+0.5*n.x);
    tile.normals[j+1] = unorm(0.5+0.5*n.y);
    tile.normals[j+2] = unorm(0.5+0.5*n.z);
    let z = clamp((px.depth/px.count-low)/(high-low),0.0,1.0);
    let code = floor(65535.0*z+0.5) as i64;
    tile.depths[j] = (code >> 8) as u8;
    tile.depths[j+1] = (code & 255) as u8;
    tile.depths[j+2] = 0;
}

// A strip needs only size*16 accumulators. Working on one hit for all
// layers avoids reprojecting geometry, mismatched silhouettes and extra BVHs.
fn oct_tile(tile: Tile&, s: const Scene&, cfg: Render, world: const World&, shaders: const Shading&,
            tree: const Tree&, table: const GradeStep[:], low: f32, high: f32) {
    let side = cfg.width;
    tile.colors.resize(4*side*side,0);
    tile.normals.resize(4*side*side,0);
    tile.depths.resize(4*side*side,0);
    tile.hits.resize(side*min(TILE_H,side),Visible { 0,0 });
    var none: f32[0] = [];
    for k in (side+TILE_H-1)/TILE_H {
        let top = k*TILE_H;
        let end = min(top+TILE_H,side);
        let count = side*(end-top);
        let hits = tile.hits[..count];
        tile.accum.clear();
        tile.accum.resize(count,Pixel {});
        let order = shaders.order[shaders.offsets[k]..shaders.offsets[k+1]];
        for sample in cfg.spp {
            let pixel = pixel_sample(sample,cfg.spp,cfg.seed);
            let cam = view(s.camera,side,side,pixel);
            let jitter = float2 { cam.cx-0.5*(side-1),cam.cy-0.5*(side-1) };
            rasterize_tile(cam,Band { top,end },jitter,hits,none,shaders.plan,order,false,coverage_probe(tree,cfg,sample));
            for hit,i in hits {
                if hit.q == 0 { continue; }
                let origin = camera_origin(cam,i%side,top+i/side);
                let pt = primary_surface(world,shaders,origin,cam.forward,hit);
                let m .= s.materials[world.facets[hit.id].material];
                let p .= tile.accum[i];
                if s.decals.len > 0 {
                    let sample0 = gloss::surface(s,m,world,shaders,hit.id,pt,-cam.forward,false);
                    p.color += sample0.pigment.albedo;
                    p.normal += sample0.normal;
                } else {
                    p.color += surface_albedo(s,m,pt,-cam.forward);
                    p.normal += mapped_normal(s,m,world,hit.id,if m.uv_sets.normal == 1 { pt.uv1 } else { pt.uv },
                                              pt.p,pt.n,-cam.forward,pt.tangent);
                }
                p.depth += 1.0/hit.q;
                p.count += 1;
            }
        }
        for &p,i in tile.accum { encode_pixel(tile,top*side+i,p,table,low,high,cfg.spp); }
    }
}

fn bake_oct(dst: OctBake&, src: const Scene&, group: const i32[:], options: Octahedral = Octahedral {}) -> const u8[:] {
    var layout = sprite::Layout {};
    let _,invalid = oct_plan(layout,options);
    if invalid.len > 0 { return invalid; }
    var s = Scene {};
    let selected = subject(s,src,group);
    if selected.len > 0 { return selected; }
    let bottom,top,radial,problem = bounds(s,options.pivot,v(0,1,0));
    if problem.len > 0 { return problem; }
    let vertical = max(abs(bottom),abs(top));
    let radius = sqrt(vertical*vertical+radial*radial);
    // Scale the camera distance with the subject. A fixed minimum can
    // consume most of a tiny prop's depth precision before quantization.
    let distance = 2*radius;
    let size = options.size;
    let side = options.grid;
    let span = 2*radius*size/(size-2*options.margin);
    if !is_finite(span) || !(span > 1e-8) || !(distance+radius > distance-radius) {
        return "empty or invalid octahedral bounds";
    }
    // Check before replacing the output. A centered projection alone
    // cannot detect vertices rounded onto the same plane far from zero.
    let delta = 2*radius/65535.0;
    let offset = options.pivot+rgb(delta);
    if offset.x == options.pivot.x || offset.y == options.pivot.y || offset.z == options.pivot.z {
        return "octahedral pivot loses depth precision at this location";
    }
    var cameras: Camera[>..] = [];
    let denom: f32 = side-1;
    for i in layout.count {
        let uv = float2 { (i%side)/denom,(i/side)/denom };
        let direction = oct_decode(uv,options.hemisphere);
        let c = oct_camera(options.pivot,direction,span,distance);
        let cam = view(c,size,size);
        let projected = project(cam,options.pivot);
        if !finite3(projected) || dot(-cam.forward,direction) < 0.99999 ||
           abs(projected.z-distance) > span*0.00001 ||
           abs(projected.x+0.5-size*0.5) > 0.01 || abs(projected.y+0.5-size*0.5) > 0.01 {
            return "octahedral pivot loses precision at this location";
        }
        cameras.push(c);
    }
    let settings = sprite::Settings { side,options.padding,options.extrude,layout.pivot,options.limit };
    let a = sprite::begin(dst.color,size,size,layout.count,settings);
    let b = sprite::begin(dst.normal,size,size,layout.count,settings);
    let c = sprite::begin(dst.depth,size,size,layout.count,settings);
    if a.len+b.len+c.len > 0 { return "could not initialize octahedral layers"; }
    dst.views.clear();
    dst.hemisphere = options.hemisphere;
    dst.pivot = options.pivot;
    dst.span = span;
    dst.depth_min = distance-radius;
    dst.depth_max = distance+radius;
    dst.bottom = bottom;
    dst.top = top;
    dst.radial = radial;
    let cfg = Render { width: size,height: size,spp: options.spp,pass: Pass.Albedo };
    var world = World {};
    var tree = Tree {};
    var grid = ShadowGrid {};
    var lut = Energy {};
    var shaders = Shading {};
    var tile = Tile {};
    var table: GradeStep[2048] = [GradeStep { 0,0 }; 2048];
    grade_table(Curve.SRGB,table);
    for camera,i in cameras {
        s.camera = camera;
        let cam = view(s.camera,size,size);
        if i == 0 { prepare(s,cfg,world,tree,grid,lut,shaders); }
        else { plan_camera(s,cfg,world,shaders); }
        oct_tile(tile,s,cfg,world,shaders,tree,table,dst.depth_min,dst.depth_max);
        let color = sprite::push(dst.color,i,tile.colors);
        let normal = sprite::push(dst.normal,i,tile.normals);
        let depth = sprite::push(dst.depth,i,tile.depths);
        if color.len+normal.len+depth.len > 0 { return "could not pack octahedral layers"; }
        dst.views.push(basis(cam));
    }
    ""
}

// Name the data maps from the base color PNG. All paths in the sidecar
// are relative to the containing directory.
fn save_oct(bake: const OctBake&, path: const u8[:]) -> const u8[:] {
    let grid .= bake.color.layout;
    if bake.views.len == 0 || bake.views.len != grid.count || bake.normal.layout != grid || bake.depth.layout != grid ||
       bake.color.frames.len != grid.count || bake.normal.frames.len != grid.count || bake.depth.frames.len != grid.count {
        return "incomplete octahedral bake";
    }
    var sidecar: u8[>..] = [];
    let problem = sprite::check_paths(sidecar,path);
    if problem.len != 0 { return problem; }
    let base = path[..path.len-4];
    let normals = str(base,"-normal.png");
    let depths = str(base,"-depth.png");
    if !regular_or_missing(normals) || !regular_or_missing(depths) { return "impostor data maps need regular files"; }
    var start = 0;
    for ch,i in path { if ch == '/' { start = i+1; } }
    var out: u8[>..] = [];
    out.append("{\"version\":1,\"kind\":\"octahedral\",\"image\":");
    json::format_string(out,path[start..]);
    out.append(",\"normal\":");
    json::format_string(out,normals[start..]);
    out.append(",\"depth\":");
    json::format_string(out,depths[start..]);
    out.append(",\"origin\":\"top-left\",\"up\":[0,1,0],\"lighting\":\"albedo\",\"alpha\":\"straight\",\"color_space\":\"srgb\"");
    out.append(",\"normal_encoding\":\"object-xyz-unorm8\",\"depth_encoding\":\"axial-rg16be\",\"depth_units\":\"scene\"");
    format(out,",\"grid\":",grid.columns,",\"hemisphere\":",bake.hemisphere,
           ",\"size\":[",grid.width,",",grid.height,"],\"pivot_px\":[",grid.pivot.x,",",grid.pivot.y,
           "],\"span\":",bake.span,",\"depth_min\":",bake.depth_min,",\"depth_max\":",bake.depth_max,
           ",\"bounds\":[",bake.bottom,",",bake.top,",",bake.radial,"],\"padding\":",grid.padding,",\"extrude\":",grid.extrude,",\"texture_bytes\":",grid.width*grid.height*12);
    xyz(out,"pivot",bake.pivot);
    out.append(",\"views\":[");
    for frame,i in bake.views {
        if i > 0 { out.push(','); }
        camera_record(out,frame,sprite::rect(grid,i));
        out.push('}');
    }
    out.append("]}\n");
    let a = save_rgba(path,grid.width,grid.height,bake.color.pixels);
    if a.len > 0 { return a; }
    let b = save_rgba(normals,grid.width,grid.height,bake.normal.pixels,false);
    if b.len > 0 { return b; }
    let c = save_rgba(depths,grid.width,grid.height,bake.depth.pixels,false);
    if c.len > 0 { return c; }
    if !write_file_atomic(sidecar,out) { return "unable to write octahedral metadata"; }
    ""
}
