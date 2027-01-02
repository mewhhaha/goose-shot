// A companion sheet supplies the directions the surface faces. One view
// can paint the normal map. Changing the solid takes two neighbouring views.
namespace carve;
import .carve;

enum Relief { Normals, Depth }

fn marked(rgba: const u8[:], i: i64) -> bool {
    rgba[i+3] >= 128 && (rgba[i] != 0 || rgba[i+1] != 0 || rgba[i+2] != 0)
}

// Depth 1..255 runs from far to near over one tile width. Difference
// across a few pixels to keep byte quantisation out of shallow slopes.
fn depth_normal(rgba: const u8[:], x: i64, y: i64, w: i64, h: i64, tile: i64) -> float3 {
    let r = max(1,(tile+127)/254);
    if x < r || x+r >= w || y < r || y+r >= h { return float3_0; }
    let i = 4*(y*w+x);
    for step in [4*r,-4*r,4*r*w,-4*r*w] {
        if !marked(rgba,i+step) { return float3_0; }
    }
    let scale: f32 = tile/(2.0*r*254);
    let dx = ((rgba[i-4*r] as f32)-rgba[i+4*r])*scale;
    let dy = ((rgba[i+4*r*w] as f32)-rgba[i-4*r*w])*scale;
    if dx*dx+dy*dy > 36 { return float3_0; }
    unit(v(dx,dy,1))
}

// Attach after the last add. Reject a bad sheet as a whole, including
// the case where a different pose was supplied at exactly the right size.
fn relief(d: Drawings&, rgba: const u8[:], w: i64, h: i64, kind: Relief = Relief.Normals,
          columns: i64 = 0) -> const u8[:] {
    d.normals.clear();
    if !file_format::texture_size(w,h) || rgba.len != 4*w*h { return "expected four RGBA bytes per pixel"; }
    let count = d.views.len;
    if count == 0 { return "add the drawings first"; }
    let cols = if columns == 0 { d.views[0].crop.columns } else { columns };
    if cols < 1 || cols > count { return "invalid relief columns"; }
    let rows = (count+cols-1)/cols;
    var normals: float3[>..] = [];
    normals.resize(d.cover.len,float3_0);
    var total: i64 = 0;
    for view,k in d.views {
        let c = view.crop;
        var x0 = c.x;
        var y0 = c.y;
        if c.count == 1 {
            if w != c.width*cols || h != c.height*rows { return "relief dimensions differ from the drawings"; }
            x0 += (k%cols)*c.width;
            y0 += (k/cols)*c.height;
        } else if c.width != w || c.height != h || c.columns != cols || c.count != count {
            return "relief layout differs from the drawing sheet";
        }
        var matched: i64 = 0;
        var area: i64 = 0;
        for y in 0..view.height {
            for x in 0..view.width {
                let j = view.first+y*view.width+x;
                if d.cover[j] < 0.5 { continue; }
                area++;
                let i = 4*((y0+y)*w+x0+x);
                if !marked(rgba,i) { continue; }
                if kind == Relief.Depth {
                    if rgba[i] != rgba[i+1] || rgba[i] != rgba[i+2] { return "expected greyscale depth"; }
                    normals[j] = depth_normal(rgba,x0+x,y0+y,w,h,w/cols);
                } else {
                    let n = v(rgba[i],rgba[i+1],rgba[i+2])*(2.0/255)-float3_1;
                    if n.z < 0 || abs(length_sq(n)-1) > 0.12 { return "expected camera-space normals"; }
                    normals[j] = unit(n);
                }
                matched++;
            }
        }
        if matched*100 < area*94 { return "relief outline differs from a drawing"; }
        total += matched;
    }
    var ink: i64 = 0;
    for i in w*h { if marked(rgba,4*i) { ink++; } }
    if total*100 < ink*94 { return "relief extends beyond the drawings"; }
    // A thin strand crossing the surface can project a line of dents.
    // Bridge only an outlier between two similar directions.
    d.normals.append(normals);
    for view in d.views {
        for y in 2..view.height-2 {
            for x in 2..view.width-2 {
                let i = view.first+y*view.width+x;
                let n = normals[i];
                if n.z <= 0 { continue; }
                var best: f32 = 0.96;
                for step in [1,view.width,2,2*view.width] {
                    let a = normals[i-step];
                    let b = normals[i+step];
                    let same = dot(a,b);
                    if same > best && dot(n,a+b) < same+0.98 {
                        d.normals[i] = unit(a+b);
                        best = same;
                    }
                }
            }
        }
    }
    ""
}

fn sample3(c: const float3[:], view: const View&, p: float2) -> float3 {
    sample(c[view.first..view.first+view.width*view.height],view.width,view.height,p.x,p.y)
}

// A single visible camera can supply a texel. Keep the two most
// direct readings so we can also test whether they agree on depth.
struct NormalSample { n: float3 = float3_0, weight: f32 = 0, index: i64 = 0 }
struct Pair { a: NormalSample = NormalSample {}, b: NormalSample = NormalSample {} }

fn read_direction(d: const Drawings&, index: i64, at: float2, n: float3, right: float3, toward: float3) -> NormalSample {
    let local = sample3(d.normals,d.views[index],at);
    if local.z < 0.12 || length_sq(local) < 0.36 { return NormalSample {}; }
    let world = unit(right*local.x+v(0,local.y,0)+toward*local.z);
    if dot(n,world) < 0.4 { return NormalSample {}; }
    NormalSample { world,dot(n,toward)*local.z,index }
}

fn observe(pair: Pair&, value: NormalSample) {
    if value.weight <= pair.b.weight { return; }
    pair.b = value;
    if value.weight > pair.a.weight { swap(pair.a,pair.b); }
}

fn direction_of(pair: Pair) -> float3 {
    let a = pair.a;
    let b = pair.b;
    if dot(a.n,b.n) < 0.8 { return a.n; }
    unit(a.n*a.weight+b.n*b.weight)
}

fn separation(a: f32, b: f32) -> f32 { abs(a-b-360*floor((a-b)/360+0.5)) }

struct Target { slope: float3 = float3_0, offset: f32 = 0, supported: bool = false }

// Carving starts with the intersection of silhouette volumes. A hollow
// lies inside that hull. Look inward for the first good match of the
// two views' world normals, favouring the hull on featureless surfaces.
fn match_surface(d: const Drawings&, f: const Form&, p: float3, n: float3, pair: Pair, height: f32) -> Target {
    if pair.b.weight < 0.08 { return Target {}; }
    let i = pair.a.index;
    let j = pair.b.index;
    let a = d.views[i].yaw;
    let b = d.views[j].yaw;
    let gap = separation(a,b);
    if gap < 1 || gap > 90.01 { return Target {}; }
    for view in d.views {
        if max(separation(view.yaw,a),separation(view.yaw,b)) < gap-0.01 { return Target {}; }
    }
    let ax,az = axes(a);
    let bx,bz = axes(b);
    var cost: f32 = 1;
    var target = Target {};
    for k in 16 {
        let offset = -0.002*k*height;
        let q = p+n*offset;
        let left = read_direction(d,i,pixel(d,f,i,q),n,ax,az);
        let right = read_direction(d,j,pixel(d,f,j,q),n,bx,bz);
        let same = dot(left.n,right.n);
        if same < 0.88 { continue; }
        let error = 1-same+0.0015*k*k/225.0;
        if error < cost {
            let m = direction_of(Pair { left,right });
            let trust = clamp((same-0.88)/0.08,0.0,1.0)*clamp((min(left.weight,right.weight)-0.07)/0.17,0.0,1.0);
            target = Target { (n-m/dot(n,m))*trust,offset*trust,trust > 0 };
            cost = error;
        }
    }
    target
}

// Solve for small offsets along the welded vertices' normals. Across an
// edge e the offset should rise by dot(e, slope). Unsupported points and
// the two ends of the height measurement stay where the outlines put them.
fn displace(m: Mesh&, targets: const Target[:], height: f32) -> i64 {
    var offsets: f32[>..] = [];
    var sums: f32[>..] = [];
    var weights: f32[>..] = [];
    offsets.resize(targets.len,0);
    sums.resize(targets.len,0);
    weights.resize(targets.len,0);
    for round in 12 {
        for &s in sums { s = 0; }
        for f in m.faces {
            let ids = [f.x,f.y,f.z];
            for i,k in ids {
                let j = ids[(k+1)%3];
                let e = m.positions[j]-m.positions[i];
                let w = 1/max(length_sq(e),height*height*1e-6);
                let rise = dot(e,targets[i].slope+targets[j].slope)*0.125;
                sums[i] += w*(offsets[j]-rise);
                sums[j] += w*(offsets[i]+rise);
                if round == 0 { weights[i] += w; weights[j] += w; }
            }
        }
        for &h,i in offsets {
            if !targets[i].supported || weights[i] == 0 { continue; }
            let y = m.positions[i].y;
            let limit = max(0.0,min(min(y,height-y),0.03*height));
            h = clamp(0.82*sums[i]/weights[i]+0.18*targets[i].offset,-limit,0.0);
        }
    }
    // Back off locally at narrow creases. Never turn over a triangle.
    for pass in 40 {
        var safe = true;
        for f in m.faces {
            let a = m.positions[f.x];
            let b = m.positions[f.y];
            let c = m.positions[f.z];
            let before = cross(b-a,c-a);
            let p = a+m.normals[f.x]*offsets[f.x];
            let after = cross(b+m.normals[f.y]*offsets[f.y]-p,c+m.normals[f.z]*offsets[f.z]-p);
            let area = dot(after,before);
            if area < 0.4*length_sq(before) || area*area < 0.80*length_sq(before)*length_sq(after) {
                safe = false;
                for i in [f.x,f.y,f.z] { offsets[i] *= 0.85; }
            }
        }
        if safe {
            var moved: i64 = 0;
            for h,i in offsets {
                if h == 0 { continue; }
                m.positions[i] += h*m.normals[i];
                moved++;
            }
            if moved > 0 { recompute_normals(m); }
            return moved;
        }
    }
    0
}
