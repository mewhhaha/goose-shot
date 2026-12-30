namespace unwrap;
import .unwrap_chart;
import dictionary;

struct Span { lo: double2, hi: double2, face: i64 }

fn separated(a: double2[3], b: double2[3]) -> bool {
    for p,i in a {
        let d = a[(i+1)%3]-p;
        if det(d,b[0]-p) <= 0 && det(d,b[1]-p) <= 0 && det(d,b[2]-p) <= 0 { return true; }
    }
    return false;
}

fn shape(v: const Vertex[:], t: Triangle) -> double2[3] { [v[t.a].uv,v[t.b].uv,v[t.c].uv] }

// Sweep projected bounds and test positive-area overlap geometrically.
// Faces sharing an edge or touching at a point can occupy the same island.
fn overlap(points: const Vertex[:], tris: const Triangle[:]) -> i64 {
    var spans: Span[>..] = [];
    for t,i in tris {
        let q = shape(points,t);
        let x = double2 { min(q[0].x,min(q[1].x,q[2].x)),min(q[0].y,min(q[1].y,q[2].y)) };
        let y = double2 { max(q[0].x,max(q[1].x,q[2].x)),max(q[0].y,max(q[1].y,q[2].y)) };
        spans.push(Span { x,y,i });
    }
    stable_sort(spans[..]) { a,b => a.lo.x < b.lo.x }
    for s,i in spans {
        let a = shape(points,tris[s.face]);
        for &r in spans[i+1..] {
            if s.hi.x <= r.lo.x { break; }
            if s.hi.y <= r.lo.y || r.hi.y <= s.lo.y { continue; }
            let b = shape(points,tris[r.face]);
            if !separated(a,b) && !separated(b,a) { return tris[r.face].face; }
        }
    }
    return -1;
}

// Largest singular value and reciprocal of the smallest, with the
// requested density or the provisional chart area factored out.
fn stretch(u: double2, v: double2, factor: f64) -> f64 {
    let trace = (length_sq(u)+length_sq(v))*factor*factor;
    let d = det(u,v)*factor*factor;
    let high = (sqrt(trace+2*d)+sqrt(max(0.0,trace-2*d)))*0.5;
    max(high,high/d)
}

fn flatten(g: Graph&, out: Layout&, cfg: Settings, points: Vertex[:], tris: const Triangle[:]) -> const u8[:] {
    var longest = double2_0;
    var area: f64 = 0;
    var surface: f64 = 0;
    for t in tris {
        let a = points[t.a].uv;
        let uv = det(points[t.b].uv-a,points[t.c].uv-a);
        if !(uv > 0) {
            out.failed_face = t.face;
            return "folded UV triangle, add seams or reduce split angle";
        }
        area += uv;
        surface += t.e*t.y;
        for j in 3 {
            let i = (3*t.face+j) as i32;
            if g.twin[i] >= 0 { continue; }
            let d = points[g.local[next(i)]].uv-points[g.local[i]].uv;
            if length_sq(d) > length_sq(longest) { longest = d; }
        }
    }
    let factor = sqrt(surface/area);
    var peak: f64 = 1;
    for t in tris {
        let origin = points[t.a].uv;
        let u = (points[t.b].uv-origin)/t.e;
        let v = (points[t.c].uv-origin-u*t.x)/t.y;
        let ratio = stretch(u,v,factor);
        if !is_finite(ratio) || ratio > cfg.distortion+1e-7 {
            out.failed_face = t.face;
            out.peak = max(out.peak,ratio);
            return "excessive UV distortion, add seams or reduce split angle";
        }
        peak = max(peak,ratio);
    }
    let collision = overlap(points,tris);
    if collision >= 0 {
        out.failed_face = collision;
        return "overlap within UV island, add seams or reduce split angle";
    }
    let axis = normalize(longest);
    var lo = double2 { 1e100,1e100 };
    var hi = -lo;
    for &p in points {
        p.uv = double2 { dot(p.uv,axis),dot(p.uv,turn(axis)) }*factor;
        lo = double2 { min(lo.x,p.uv.x),min(lo.y,p.uv.y) };
        hi = double2 { max(hi.x,p.uv.x),max(hi.y,p.uv.y) };
    }
    let extent = (hi-lo)*cfg.density;
    if !(extent.x > 0 && extent.y > 0 && extent.x <= 65535 && extent.y <= 65535) {
        return "invalid or oversized island at requested density";
    }
    for t in tris {
        for j in 3 {
            let i = 3*t.face+j;
            g.flat[i] = (points[g.local[i]].uv-lo)*cfg.density;
        }
    }
    out.peak = max(out.peak,peak);
    out.charts.push(Chart { tris[0].face,tris.len,surface*0.5,extent,peak });
    return "";
}

struct Box { id: i64, width: i64, height: i64 }
struct Slot { x: i64 = 0, top: i64 = 65536, width: i64 = 0, height: i64 = 0, rotate: bool = false }

// Sliding maximum of the skyline under every possible placement. Ties
// prefer the leftmost slot, then the original orientation.
fn fit(best: Slot&, skyline: const i64[:], queue: i64[:], w: i64, h: i64, rotate: bool) {
    if w > skyline.len { return; }
    var a: i64 = 0;
    var b: i64 = 0;
    for level,i in skyline {
        if a < b && queue[a] <= i-w { a++; }
        while a < b && skyline[queue[b-1]] <= level { b--; }
        queue[b] = i;
        b++;
        let x = i+1-w;
        if x < 0 { continue; }
        let top = skyline[queue[a]]+h;
        if top < best.top || (top == best.top && x < best.x) {
            best = Slot { x,top,w,h,rotate };
        }
    }
}

fn arrange(out: Layout&, cfg: Settings) -> const u8[:] {
    var boxes: Box[>..] = [];
    for c,i in out.charts {
        let w = max(1,ceil(c.extent.x-1e-9) as i64)+cfg.gutter;
        let h = max(1,ceil(c.extent.y-1e-9) as i64)+cfg.gutter;
        boxes.push(Box { i,w,h });
    }
    stable_sort(boxes[..]) { a,b =>
        let ma = max(a.width,a.height);
        let mb = max(b.width,b.height);
        ma > mb || (ma == mb && a.width*a.height > b.width*b.height)
    }
    var skyline: i64[>..] = [];
    var queue: i64[>..] = [];
    skyline.resize(cfg.width,0);
    queue.resize(cfg.width,0);
    for box in boxes {
        var slot = Slot {};
        fit(slot,skyline,queue,box.width,box.height,false);
        if cfg.rotate && box.width != box.height { fit(slot,skyline,queue,box.height,box.width,true); }
        if slot.top > cfg.height {
            out.failed_chart = box.id;
            return "cannot pack chart at requested texel density and gutter";
        }
        let chart .= out.charts[box.id];
        chart.rotated = slot.rotate;
        let padding = cfg.gutter*0.5;
        chart.origin = double2 { slot.x+padding,slot.top-slot.height+padding };
        for x in slot.x..slot.x+slot.width { skyline[x] = slot.top; }
    }
    return "";
}

fn coordinates(g: Graph&, m: const Mesh&, cfg: Settings, out: Layout&) -> const u8[:] {
    for id,f in out.island {
        let chart = out.charts[id];
        var uv: double2[3] = [double2_0;3];
        for i in 3 {
            var p = g.flat[f*3+i];
            if chart.rotated { p = double2 { chart.extent.y-p.y,p.x }; }
            let q = p+chart.origin;
            // Store top-left image UVs. Test winding at the actual f32
            // storage precision so small triangles cannot vanish silently.
            let u = clamp(q.x/cfg.width,0.0,1.0) as f32;
            let v = clamp(1-q.y/cfg.height,0.0,1.0) as f32;
            uv[i] = double2 { u,v };
            g.flat[f*3+i] = uv[i];
        }
        if !(det(uv[1]-uv[0],uv[2]-uv[0]) < 0) {
            out.failed_face = f;
            out.failed_chart = id;
            return "UV triangle collapsed at output precision";
        }
        // A thin triangle can retain its orientation while rounding to
        // nearly twice the intended width in the actual float UV stream.
        let face = m.faces[f];
        let a = shell::wide(m.positions[face.x]);
        let ab = shell::wide(m.positions[face.y])-a;
        let ac = shell::wide(m.positions[face.z])-a;
        let e = length(ab);
        let x = dot(ab,ac)/e;
        let y = length(cross(ab,ac))/e;
        let size = double2 { cfg.width,-cfg.height };
        let u = (uv[1]-uv[0])*size/e;
        let v = ((uv[2]-uv[0])*size-u*x)/y;
        let ratio = stretch(u,v,1.0/cfg.density);
        out.peak = max(out.peak,ratio);
        out.charts[id].distortion = max(chart.distortion,ratio);
        if !is_finite(ratio) || ratio > cfg.distortion+1e-5 {
            out.failed_face = f;
            out.failed_chart = id;
            return "excessive UV distortion at output precision, raise density or enlarge small features";
        }
    }
    return "";
}

fn commit(m: Mesh&, out: Layout&, g: const Graph&, cfg: Settings) -> const u8[:] {
    var result = Mesh {};
    asset::copy_part(result,m,asset::whole_mesh(m));
    if cfg.target == 1 { result.uvs1.resize(m.positions.len,float2_0); }
    var used: bool[>..] = [];
    used.resize(m.positions.len,false);
    for i in m.positions.len { out.source.push(i as i32); }
    var mapped = dictionary<i64,i32> {};
    for &f,face in result.faces {
        var ids: i32[3] = [0;3];
        for i in 3 {
            let corner = face*3+i;
            let source = g.source[corner];
            let key = ((source as i64)<<32)|g.point[corner];
            let index .= get_or_insert(mapped,key,-1);
            if index < 0 {
                index = source;
                if used[source] {
                    if result.positions.len >= 2147483647 { return "unwrap exceeds vertex index budget"; }
                    index = result.positions.len as i32;
                    result.positions.push(m.positions[source]);
                    result.normals.push(m.normals[source]);
                    result.uvs.push(m.uvs[source]);
                    if m.uvs1.len > 0 { result.uvs1.push(m.uvs1[source]); }
                    else if cfg.target == 1 { result.uvs1.push(float2_0); }
                    if m.colors.len > 0 { result.colors.push(m.colors[source]); }
                    out.source.push(source);
                }
                used[source] = true;
                let uv = g.flat[corner];
                let value = float2 { uv.x as f32,uv.y as f32 };
                if cfg.target == 1 { result.uvs1[index] = value; }
                else { result.uvs[index] = value; }
            }
            ids[i] = index;
        }
        f = int3 { ids[0],ids[1],ids[2] };
    }
    asset::copy_part(m,result,asset::whole_mesh(result));
    return "";
}

// Generate a second UV set by default. Overwriting either set needs an
// explicit replace flag. A diagnostic leaves the mesh unchanged.
fn pack(m: Mesh&, out: Layout&, cfg: Settings = Settings {}, seams: const Seam[:] = []) -> const u8[:] {
    out.charts.clear();
    out.source.clear();
    out.island.clear();
    out.peak = 1;
    out.failed_face = -1;
    out.failed_chart = -1;
    if !file_format::texture_size(cfg.width,cfg.height) || cfg.gutter < 0 || cfg.gutter >= min(cfg.width,cfg.height)
        || !(cfg.angle >= 0 && cfg.angle <= 180 && cfg.density > 0 && is_finite(cfg.density)
             && cfg.distortion >= 1 && is_finite(cfg.distortion)) || cfg.target > 1 {
        return "invalid UV packing settings";
    }
    if m.uvs.len == 0 && m.positions.len > 0 {
        // A projected mesh can enter without any UVs. Supply the primary
        // stream while splitting seams, and roll it back if packing fails.
        m.uvs.resize(m.positions.len,float2_0);
        var chosen = cfg;
        if chosen.target == 0 { chosen.replace = true; }
        let issue = pack_charted(m,out,chosen,seams);
        if issue.len > 0 { m.uvs.clear(); }
        return issue;
    }
    return pack_charted(m,out,cfg,seams);
}

fn pack_charted(m: Mesh&, out: Layout&, cfg: Settings, seams: const Seam[:]) -> const u8[:] {
    if !cfg.replace && ((cfg.target == 0 && m.uvs.len > 0) || (cfg.target == 1 && m.uvs1.len > 0)) {
        return "UV set already exists, opt into replacement";
    }
    var g = Graph {};
    let error = connect(g,m,seams,cfg,out);
    if error != "" { return error; }
    var points: Vertex[>..] = [];
    var tris: Triangle[>..] = [];
    for start in m.faces.len {
        if out.island[start] >= 0 { continue; }
        points.clear();
        tris.clear();
        let err = unfold(g,m,out,start,points,tris);
        if err != "" { out.failed_chart = out.charts.len; return err; }
        let issue = flatten(g,out,cfg,points,tris);
        if issue != "" { out.failed_chart = out.charts.len; return issue; }
    }
    let failure = arrange(out,cfg);
    if failure != "" { return failure; }
    let problem = coordinates(g,m,cfg,out);
    if problem != "" { return problem; }
    return commit(m,out,g,cfg);
}
