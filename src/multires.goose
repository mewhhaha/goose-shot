// Sparse displacement in moving frames of logical Catmull-Clark points.
// Keep face-varying attributes separate so a UV or normal split cannot
// introduce an additional position at a crease.
namespace multires;
import .subdivision;
import .normal_bake;

struct Detail {
    point: i64,
    axis: i64,       // stable neighbor defining the first tangent
    vector: float3,  // tangent, bitangent and normal distances in mesh units
}

struct Layer {
    level: i64,
    first: i64,
    count: i64,
    gain: f32 = 1,
}

root struct Stack {
    config: subdivision::Settings = subdivision::Settings {},
    points: i64 = 0,
    degrees: i64[>..] = [],
    vertices: i64[>..] = [],
    creases: subdivision::Crease[>..] = [],
    layers: Layer[>..] = [],
    details: Detail[>..] = [],
}

struct Brush { radius: f32, height: f32 }
struct Frame { tangent: double3, bitangent: double3, normal: double3 }

fn matches(s: const Stack&, base: const cage::Model&) -> bool {
    if !base.ready || base.points.len != s.points || base.faces.len != s.degrees.len ||
       base.corners.len != s.vertices.len { return false; }
    var at: i64 = 0;
    for f,i in base.faces {
        if s.degrees[i] != f.count || f.first != at { return false; }
        at += f.count;
    }
    if at != base.corners.len { return false; }
    for &c,i in base.corners { if s.vertices[i] != c.vertex { return false; } }
    return true;
}

fn same(a: const cage::Model&, b: const cage::Model&) -> bool {
    if !a.ready || !b.ready || a.points.len != b.points.len || a.faces.len != b.faces.len ||
       a.corners.len != b.corners.len { return false; }
    for f,i in a.faces { if f.count != b.faces[i].count || f.first != b.faces[i].first { return false; } }
    for &c,i in a.corners { if c.vertex != b.corners[i].vertex { return false; } }
    return true;
}

fn begin(s: Stack&, base: const cage::Model&,
         config: subdivision::Settings = subdivision::Settings { level: 3 },
         creases: const subdivision::Crease[:] = []) -> const u8[:] {
    let cost,ok = subdivision::estimate(base,config.level);
    if !ok || config.level < 1 || !subdivision::fits(cost,config) {
        return "invalid cage or multiresolution budget exceeded";
    }
    var sharp: f32[>..] = [];
    if !subdivision::weights(sharp,base,creases) { return "invalid multiresolution crease"; }
    s.config = config;
    s.points = base.points.len;
    s.degrees.clear();
    s.vertices.clear();
    s.creases.clear();
    s.layers.clear();
    s.details.clear();
    for f in base.faces { s.degrees.push(f.count); }
    for &c in base.corners { s.vertices.push(c.vertex); }
    s.creases.append(creases);
    return "";
}

fn valid(s: const Stack&, base: const cage::Model&) -> bool {
    if !matches(s,base) { return false; }
    let peak,ok = subdivision::estimate(base,s.config.level);
    if !ok || s.config.level < 1 || !subdivision::fits(peak,s.config) { return false; }
    var prev: i64 = 0;
    var start: i64 = 0;
    for layer in s.layers {
        if layer.first != start || layer.level <= prev || layer.level > s.config.level ||
           layer.count <= 0 || layer.count > s.details.len-start || !is_finite(layer.gain) { return false; }
        let cost,good = subdivision::estimate(base,layer.level);
        if !good { return false; }
        var last: i64 = -1;
        for d in s.details[start..start+layer.count] {
            if d.point <= last || d.point >= cost.points || d.axis < 0 || d.axis >= cost.points ||
               d.axis == d.point || !mesh_finite(d.vector) { return false; }
            last = d.point;
        }
        start += layer.count;
        prev = layer.level;
    }
    return start == s.details.len;
}

// Sum both sides of any crease to define one displacement frame per point.
// Tangent selection is topological. A coarse edit cannot silently switch it
// to a different edge because another incident edge became longer.
fn normal(m: const cage::Model&, id: i64) -> double3 {
    var sum = double3_0;
    var c = m.heads[id];
    while c >= 0 {
        sum += m.areas[m.half[c].face];
        c = m.half[c].sibling;
    }
    if sum == double3_0 { return sum; }
    return normalize(sum);
}

fn axis(m: const cage::Model&, id: i64) -> i64 {
    let n = normal(m,id);
    let p = subdivision::wide(m.points[id]);
    var best: f64 = 0;
    var winner: i64 = -1;
    var c = m.heads[id];
    while c >= 0 {
        let half = m.half[c];
        for i in [half.next,half.prev] {
            let neighbor = m.corners[i].vertex;
            let v0 = subdivision::wide(m.points[neighbor])-p;
            let score = length_sq(v0-n*dot(n,v0));
            if score > best { best = score; winner = neighbor; }
        }
        c = half.sibling;
    }
    return winner;
}

fn frame(m: const cage::Model&, id: i64, neighbor: i64) -> Frame,bool {
    let zero = Frame { double3_0,double3_0,double3_0 };
    if cage::find(m,cage::Pair { id,neighbor }) < 0 { return zero,false; }
    let n = normal(m,id);
    if n == double3_0 { return zero,false; }
    let v0 = subdivision::wide(m.points[neighbor])-subdivision::wide(m.points[id]);
    let u = v0-n*dot(n,v0);
    if length_sq(u) <= 1e-14*length_sq(v0) { return zero,false; }
    let t = normalize(u);
    return Frame { t,cross(n,t),n },true;
}

fn apply(m: cage::Model&, s: const Stack&, layer: Layer) -> const u8[:] {
    var moved: float3[>..] = [];
    let data = s.details[layer.first..layer.first+layer.count];
    for d in data {
        let basis,ok = frame(m,d.point,d.axis);
        if !ok { return "multiresolution frame collapsed, reproject the detail"; }
        let offset = basis.tangent*d.vector.x+basis.bitangent*d.vector.y+basis.normal*d.vector.z;
        let p = subdivision::wide(m.points[d.point])+offset*layer.gain;
        if !asset::fits_float(p.x) || !asset::fits_float(p.y) || !asset::fits_float(p.z) {
            return "non-finite displaced point";
        }
        moved.push(subdivision::position(p));
    }
    // Compute every frame before touching a single point.
    var old: double3[>..] = [];
    old.append(m.areas);
    for d,i in data { m.points[d.point] = moved[i]; }
    let err = cage::seal(m);
    if err != "" { return err; }
    for area,i in m.areas {
        if dot(old[i],area) <= 0 { return "detail displacement inverted a polygon"; }
    }
    return "";
}

fn reconstruct(dst: cage::Model&, base: const cage::Model&, s: const Stack&, level: i64, omit: i64) -> const u8[:] {
    if !matches(s,base) { return "control topology changed, detail needs reprojection"; }
    if !valid(s,base) || level < 0 || level > s.config.level { return "invalid detail stack or requested level"; }
    if level == 0 { cage::copy(dst,base); return ""; }
    var current = cage::Model {};
    var next = cage::Model {};
    cage::copy(current,base);
    var edges: subdivision::Crease[>..] = [];
    edges.append(s.creases);
    var result = subdivision::Result {};
    for step in 1..level+1 {
        let issue = subdivision::refine(next,result,current,[],edges,s.config.boundary,false);
        if issue != "" { return issue; }
        for layer in s.layers {
            if layer.level != step || layer.level == omit { continue; }
            let err = apply(next,s,layer);
            if err != "" { return err; }
        }
        if step == level {
            // Derive hard shading fans only after the final displacement.
            // Intermediate normals must not become authored corner normals.
            var hard: subdivision::Crease[>..] = [];
            for c in edges {
                if c.sharpness < 1 { continue; }
                let mid = current.points.len+cage::find(current,c.edge);
                for endpoint in [c.edge.a,c.edge.b] {
                    hard.push(subdivision::Crease { cage::Pair { endpoint,mid },c.sharpness });
                }
            }
            subdivision::split_normals(next,hard);
            cage::copy(dst,next);
            return "";
        }
        edges.clear();
        edges.append(result.remaining);
        cage::copy(current,next);
    }
    return "invalid reconstruction level";
}

fn evaluate(dst: cage::Model&, base: const cage::Model&, s: const Stack&, level: i64) -> const u8[:] {
    reconstruct(dst,base,s,level,-1)
}

// Replace one level's displacement. Higher layers retain their original
// local coefficients. Empty changes erase just this level.
fn capture(s: Stack&, base: const cage::Model&, edited: const cage::Model&, level: i64) -> const u8[:] {
    if level <= 0 { return "edit the control cage directly at level zero"; }
    var raw = cage::Model {};
    let err = reconstruct(raw,base,s,level,level);
    if err != "" { return err; }
    if !same(raw,edited) { return "sculpt topology changed, reproject before recording detail"; }
    var check = cage::Model {};
    cage::copy(check,edited);
    let issue = cage::seal(check);
    if issue != "" { return issue; }
    for area,i in raw.areas {
        if dot(area,check.areas[i]) <= 0 { return "sculpt inverts a polygon"; }
    }
    var changes: Detail[>..] = [];
    for p,id in edited.points {
        if raw.points[id] == p { continue; }
        let neighbor = axis(raw,id);
        let basis,ok = frame(raw,id,neighbor);
        if !ok { return "unable to capture detail at a singular frame"; }
        let v0 = subdivision::wide(p)-subdivision::wide(raw.points[id]);
        let local = double3 { dot(v0,basis.tangent),dot(v0,basis.bitangent),dot(v0,basis.normal) };
        if !asset::fits_float(local.x) || !asset::fits_float(local.y) || !asset::fits_float(local.z) {
            return "invalid local displacement";
        }
        changes.push(Detail { id,neighbor,subdivision::position(local) });
    }
    var layers: Layer[>..] = [];
    var details: Detail[>..] = [];
    for k in 1..s.config.level+1 {
        if k == level {
            if changes.len > 0 {
                layers.push(Layer { k,details.len,changes.len });
                details.append(changes);
            }
        } else {
            for layer in s.layers {
                if layer.level == k {
                    layers.push(Layer { k,details.len,layer.count,layer.gain });
                    details.append(s.details[layer.first..layer.first+layer.count]);
                }
            }
        }
    }
    // A broad replacement can fold a finer layer. Validate the entire
    // dependency chain before committing either array.
    var proposed = Stack {};
    let start = begin(proposed,base,s.config,s.creases);
    if start != "" { return start; }
    proposed.layers.append(layers);
    proposed.details.append(details);
    let result = evaluate(check,base,proposed,s.config.level);
    if result != "" { return result; }
    s.layers.clear();
    s.layers.append(layers);
    s.details.clear();
    s.details.append(details);
    return "";
}

fn gain(s: Stack&, level: i64, amount: f32) -> bool {
    if !is_finite(amount) { return false; }
    for &layer in s.layers {
        if layer.level == level { layer.gain = amount; return true; }
    }
    return false;
}

fn path_distance(p: double3, path: const float3[:]) -> f64 {
    var a = subdivision::wide(path[0]);
    var d = length_sq(p-a);
    for q in path[1..] {
        let b = subdivision::wide(q);
        let ab = b-a;
        if ab == double3_0 { continue; }
        let t = clamp(dot(p-a,ab)/length_sq(ab),0.0,1.0);
        d = min(d,length_sq(p-(a+ab*t)));
        a = b;
    }
    return d;
}

// A swept, signed normal displacement with compact quartic falloff.
fn stroke(s: Stack&, base: const cage::Model&, level: i64, brush: Brush, path: const float3[:],
          mask: const f32[:] = []) -> const u8[:] {
    if level < 1 || !mesh_positive(brush.radius) || brush.height == 0 || !is_finite(brush.height) ||
       path.len == 0 { return "invalid detail brush"; }
    for p in path { if !mesh_finite(p) { return "invalid detail path"; } }
    var model = cage::Model {};
    let err = evaluate(model,base,s,level);
    if err != "" { return err; }
    if mask.len > 0 && mask.len != model.points.len { return "expected one mask value per logical point"; }
    let r2 = (brush.radius as f64)*brush.radius;
    var changed = false;
    for p,i in model.points {
        let locked = if mask.len == 0 { 0.0 as f32 } else { mask[i] };
        if !(locked >= 0 && locked <= 1) { return "invalid detail mask"; }
        let d = path_distance(subdivision::wide(p),path);
        if d >= r2 || locked == 1 { continue; }
        let w = 1-d/r2;
        let delta = normal(model,i)*(w*w*brush.height*(1-locked));
        let q = subdivision::wide(p)+delta;
        if !asset::fits_float(q.x) || !asset::fits_float(q.y) || !asset::fits_float(q.z) {
            return "invalid sculpted point";
        }
        let next = subdivision::position(q);
        if p != next { changed = true; }
        model.points[i] = next;
    }
    if !changed { return ""; }
    let issue = cage::seal(model);
    if issue != "" { return issue; }
    return capture(s,base,model,level);
}

fn bake(low: Mesh&, out: normal_bake::Result&, base: const cage::Model&, s: const Stack&,
        fine: i64, coarse: i64, cfg: normal_bake::Settings = normal_bake::Settings {}) -> const u8[:] {
    if coarse < 0 || coarse >= fine { return "the bake needs a lower target level"; }
    var shape = cage::Model {};
    var high = Mesh {};
    var target = Mesh {};
    var map = cage::RenderMap {};
    let a = evaluate(shape,base,s,fine);
    if a != "" { return a; }
    let b = cage::triangulate(high,map,shape);
    if b != "" { return b; }
    let c = evaluate(shape,base,s,coarse);
    if c != "" { return c; }
    let d = cage::triangulate(target,map,shape);
    if d != "" { return d; }
    let issue = normal_bake::project(out,high,target,cfg);
    if issue != "" { return issue; }
    if out.stats.hits == 0 { return "no detail in projection range"; }
    asset::copy_part(low,target,asset::whole_mesh(target));
    return "";
}
