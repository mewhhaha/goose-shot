// Species-specific trees with a stable branch skeleton. This is additive
// to foliage::grow and shares its sweep, attachment and folded leaf helpers.
namespace species;
import .foliage;
import .rigid;
import .accel;

enum Form { Broadleaf, Conifer, Weeping }
enum Stage { Sapling, Mature }
enum Detail { Close, Reduced }

struct Profile {
    form: Form = Form.Broadleaf,
    seed: u32 = 1,
    height: f32 = 5.2,
    radius: f32 = 0.18,
    flare: f32 = 0.55,        // extra root radius as a fraction of radius
    taper: f32 = 0.84,        // fractional radius loss toward a branch tip
    crown_start: f32 = 0.31,  // fraction of trunk height
    crown_peak: f32 = 0.35,   // position of widest part within crown
    spread: f32 = 2.0,        // horizontal radius of primary branches
    angle: f32 = 69,          // branch angle in degrees from the trunk
    droop: f32 = 0,           // hanging twig length as a fraction of height
    bud_spacing: f32 = 0.55,  // vertical distance between whorls
    spokes: i64 = 4,
    twigs: i64 = 5,
    clusters: i64 = 5,
    blades: i64 = 6,
    leaf_length: f32 = 0.31,
    leaf_width: f32 = 0.19,
}

fn oak(seed: u32 = 1) -> Profile { Profile { seed: seed } }

fn pine(seed: u32 = 1) -> Profile {
    Profile { form: Form.Conifer, seed: seed, height: 6.6, radius: 0.15,
              flare: 0.3, taper: 0.91, crown_start: 0.11, crown_peak: 0.06,
              spread: 1.65, angle: 82, bud_spacing: 0.55, spokes: 6, twigs: 6,
              clusters: 6, blades: 8, leaf_length: 0.29, leaf_width: 0.048 }
}

fn willow(seed: u32 = 1) -> Profile {
    Profile { form: Form.Weeping, seed: seed, height: 5.4, radius: 0.22,
              flare: 0.72, taper: 0.78, crown_start: 0.45, crown_peak: 0.34,
              spread: 2.45, angle: 64, droop: 0.51, bud_spacing: 0.68,
              spokes: 5, twigs: 8, clusters: 7, blades: 4, leaf_length: 0.36, leaf_width: 0.09 }
}

struct Branch {
    id: i64, parent: i64, t: f32, // parent branch index and socket parameter
    first: i64, count: i64,       // section range in the tree
    first_vertex: i64, vertex_count: i64, sides: i64,
    depth: i64,
}

struct Leaf {
    id: i64, branch: i64, t: f32, first_vertex: i64, vertex_count: i64,
}

struct Counts { branches: i64 = 0, wood_faces: i64 = 0, leaves: i64 = 0, leaf_faces: i64 = 0 }

root struct Tree {
    profile: Profile = Profile {},
    stage: Stage = Stage.Mature,
    detail: Detail = Detail.Close,
    branches: Branch[>..] = [],
    sections: SweepPoint[>..] = [],
    leaves: Leaf[>..] = [],
    pivot: float3 = float3_0,
    wood_lo: float3 = float3_0,
    wood_hi: float3 = float3_0,
    lo: float3 = float3_0,
    hi: float3 = float3_0,
    collider: rigid::Body = rigid::Body { shape: rigid::Shape.Box { float3_1 }, mass: 0 },
    counts: Counts = Counts {},
}

fn valid(p: const Profile&) -> bool {
    return p.height >= 0.1 && p.height <= 200 && p.radius >= p.height*0.005 && p.radius <= p.height*0.075
        && p.flare >= 0 && p.flare <= 2 && p.taper >= 0.2 && p.taper <= 0.95
        && p.crown_start >= 0.08 && p.crown_start <= 0.8 && p.crown_peak >= 0.01 && p.crown_peak <= 0.95
        && p.spread >= p.height*0.08 && p.spread <= p.height*0.8 && p.angle >= 20 && p.angle <= 90
        && p.droop >= 0 && p.droop <= 0.75 && p.bud_spacing >= 0.05*p.height && p.bud_spacing <= p.height
        && p.spokes >= 1 && p.spokes <= 8 && p.twigs >= 1 && p.twigs <= 12
        && p.clusters >= 1 && p.clusters <= 10 && p.blades >= 1 && p.blades <= 12
        && p.leaf_length >= p.height*0.005 && p.leaf_length <= p.height*0.25
        && p.leaf_width >= p.leaf_length*0.035 && p.leaf_width <= p.leaf_length;
}

fn rings(p: const Profile&) -> i64 {
    max(2,ceil(p.height*(1-p.crown_start)/p.bud_spacing) as i64)
}

fn sides(detail: Detail, depth: i64) -> i64 {
    if detail == Detail.Close { return [10,6,4][depth]; }
    return [5,4,3][depth];
}

fn step(stage: Stage) -> i64 { if stage == Stage.Sapling { 2 } else { 1 } }
fn scale(stage: Stage) -> f32 { if stage == Stage.Sapling { 0.5 } else { 1 } }

fn leaf_count(p: const Profile&, detail: Detail) -> i64 {
    if detail == Detail.Close { p.blades } else { max(1,(p.blades+1)/2) }
}

// Each sweep adds two cap fans, giving 2*sides*point_count faces.
fn estimate(p: Profile, stage: Stage = Stage.Mature, detail: Detail = Detail.Close) -> Counts {
    if !valid(p) { return Counts {}; }
    let stride = step(stage);
    let primary = (rings(p)*p.spokes+stride-1)/stride;
    let twigs = primary*((p.twigs+stride-1)/stride);
    let bark = 2*(11*sides(detail,0)+primary*7*sides(detail,1)+twigs*6*sides(detail,2));
    let leaves = twigs*p.clusters*leaf_count(p,detail);
    let faces = if p.form == Form.Conifer { 2 } else if detail == Detail.Close { 12 } else { 2 };
    return Counts { 1+primary+twigs,bark,leaves,leaves*faces };
}

fn clear(m: Mesh&) {
    m.positions.clear();
    m.normals.clear();
    m.uvs.clear();
    m.uvs1.clear();
    m.colors.clear();
    m.faces.clear();
}

fn limb(wood: Mesh&, tree: Tree&, path: const SweepPoint[:], id: i64,
        parent: i64, t: f32, depth: i64) {
    let n = sides(tree.detail,depth);
    let base = wood.positions.len;
    sweep(wood,path,n,true);
    tree.branches.push(Branch { id,parent,t,tree.sections.len,path.len,base,wood.positions.len-base,n,depth });
    tree.sections.append(path);
}

fn trunk(wood: Mesh&, tree: Tree&) {
    let p = tree.profile;
    let height = p.height*scale(tree.stage);
    let radius = p.radius*scale(tree.stage);
    let dir = foliage::radial(v(0,1,0),6.2831853*uniform(p.seed));
    var path: SweepPoint[..11] = [];
    for i in 11 {
        let t: f32 = i/10.0;
        let y = height*t;
        let offset: f32 = if i < 2 { 0 } else { 0.014*height*trig::sin(5*t)*t };
        let r = radius*(1-p.taper*t+p.flare*max(0.0,1-5*t));
        path.push(SweepPoint { v(0,y,0)+dir*offset,r });
    }
    limb(wood,tree,path,0,-1,0,0);
    let half = height*p.crown_start*0.5;
    let width = radius*(1+p.flare)+0.014*height*p.crown_start;
    tree.collider = rigid::Body { shape: rigid::Shape.Box { v(width,half,width) },
                                  position: v(0,half,0), mass: 0 };
}

fn envelope(p: const Profile&, u: f32) -> f32 {
    let q = if u < p.crown_peak { (p.crown_peak-u)/p.crown_peak }
            else { (u-p.crown_peak)/(1-p.crown_peak) };
    if p.form == Form.Conifer { return 1-0.95*q; }
    let radial = sqrt(max(0.05,1-q*q));
    if p.form == Form.Broadleaf && u > p.crown_peak { return radial*(1-0.58*q); }
    return radial;
}

fn socket(tree: const Tree&, branch: i64, t: f32) -> float3,float3 {
    if branch < 0 || branch >= tree.branches.len || !(t >= 0 && t <= 1) { return float3_0,float3_0; }
    let b = tree.branches[branch];
    return foliage::socket(tree.sections[b.first..b.first+b.count],t);
}

fn primary(wood: Mesh&, tree: Tree&, slot: i64) {
    let p = tree.profile;
    let size = scale(tree.stage);
    let id = slot+1;
    var state = mix_bits(p.seed^(id as u32));
    let band = slot/p.spokes;
    let u: f32 = (band+0.21+0.58*next_random(state))/rings(p);
    let t = p.crown_start+(1-p.crown_start)*u;
    let start,axis = socket(tree,0,t);
    let azimuth = band*foliage::DIVERGENCE + 6.2831853*(slot%p.spokes)/p.spokes
                  + 0.38*(next_random(state)-0.5);
    let dir = foliage::radial(v(0,1,0),azimuth);
    let reach = p.spread*size*envelope(p,u)*(0.86+0.25*next_random(state));
    let angle = p.angle*0.017453293;
    var lift = min(reach*trig::cos(angle)/trig::sin(angle),p.height*size*(1-t)*0.87);
    if p.form == Form.Broadleaf { lift += p.height*size*0.13*u*u; }
    // Narrow crowns can make a shoot shorter than the trunk radius.
    // Bound the section radius so the inner side of its arch cannot fold.
    let radius = min(p.radius*size*(1-p.taper*t)*0.54,reach*0.25);
    let arch = if p.form == Form.Conifer { -0.09 } else { 0.11 };
    let bend = cross(v(0,1,0),dir)*(0.17*(next_random(state)-0.5));
    var path: SweepPoint[..7] = [];
    for i in 7 {
        let f: f32 = i/6.0;
        let curve = 4*f*(1-f);
        let point = start+(dir*f+bend*curve)*reach+v(0,lift*f+arch*reach*curve,0);
        path.push(SweepPoint { point,radius*(1-p.taper*f) });
    }
    limb(wood,tree,path,id,0,t,1);
}

fn twig(wood: Mesh&, tree: Tree&, parent: i64, slot: i64) {
    let p = tree.profile;
    let size = scale(tree.stage);
    let b = tree.branches[parent];
    let id = 1000+b.id*16+slot;
    var state = mix_bits(p.seed^(id as u32));
    let t: f32 = 1-0.82*slot/(p.twigs as f32);
    let start,tangent = socket(tree,parent,t);
    let side = mesh_unit(cross(v(0,1,0),tangent),v(1,0,0));
    let sign: f32 = if slot%2 == 0 { 1 } else { -1 };
    let radial = normalize(tangent+side*(sign*(0.6+next_random(state))));
    let reach = length(tree.sections[b.first+6].center-tree.sections[b.first].center);
    let span = reach*(0.23+0.22*next_random(state));
    let radius = tree.sections[b.first].radius*(1-p.taper*t)*0.56;
    let clearance = max(0.0,start.y*0.98-1.2*p.leaf_length);
    let fall = min(clearance,p.height*size*p.droop*(0.64+0.62*next_random(state)));
    // A pendant tip curls back only if it can also descend. Otherwise
    // the two final rings can fold against the preceding segment.
    let curl = min(1.0,fall/span);
    var path: SweepPoint[..6] = [];
    var limit = radius;
    for i in 6 {
        let f: f32 = i/5.0;
        var point = start;
        if p.form == Form.Weeping {
            point += radial*(span*f*(1.55-curl*f))+v(0,span*f*(1-f)-fall*f,0);
        } else {
            let up: f32 = if p.form == Form.Conifer { 0.22 } else { 0.89 };
            point += (radial+v(0,up*(0.6+0.4*f),0))*span*f - v(0,fall*f*f,0);
        }
        if i > 0 && (fall > 0 || p.form == Form.Weeping) {
            limit = min(limit,distance(point,path[i-1].center)*0.25);
        }
        path.push(SweepPoint { point,radius*(1-p.taper*f) });
    }
    // At a tight bend the inner surface must fit between adjacent rings.
    if limit < radius { for &section in path { section.radius *= limit/radius; } }
    limb(wood,tree,path,id,parent,t,2);
}

// A two-triangle kite works for narrow needles and distant folded leaves.
fn kite(m: Mesh&, root: float3, axis: float3, right: float3, len: f32, width: f32, needle: bool) {
    let n = normalize(cross(right,axis));
    let t: f32 = if needle { 0.24 } else { 0.5 };
    let mid = root+axis*(len*t);
    let first = m.positions.len;
    mesh_vertex(m,root,n,float2 { 0.5,0 });
    mesh_vertex(m,mid+right*(width*0.5),n,float2 { 1,t });
    mesh_vertex(m,mid-right*(width*0.5),n,float2 { 0,t });
    mesh_vertex(m,root+axis*len,n,float2 { 0.5,1 });
    mesh_face(m,first,first+1,first+2);
    mesh_face(m,first+2,first+1,first+3);
}

fn cluster(m: Mesh&, tree: Tree&, branch: i64, slot: i64) {
    let p = tree.profile;
    let b = tree.branches[branch];
    let group = b.id*1024+slot*32;
    var state = mix_bits(p.seed^(group as u32));
    let t: f32 = 1-0.98*(slot+0.72*next_random(state))/p.clusters;
    let root,tangent = socket(tree,branch,t);
    let phase = next_random(state)*6.2831853;
    let reduced = tree.detail == Detail.Reduced;
    let needle = p.form == Form.Conifer;
    let length_scale: f32 = if tree.stage == Stage.Sapling { 0.72 } else { 1 };
    for j in leaf_count(p,tree.detail) {
        let spoke = foliage::radial(tangent,phase+j*foliage::DIVERGENCE);
        var axis = normalize(spoke+tangent*0.65+v(0,0.12,0));
        if p.form == Form.Weeping { axis = normalize(spoke*0.41+v(0,-1,0)); }
        if needle { axis = normalize(spoke*0.88+tangent*0.78+v(0,0.3,0)); }
        let roll = next_random(state)*6.2831853;
        let right = foliage::radial(axis,roll);
        let multiplier = length_scale*(0.78+0.38*next_random(state));
        let len = multiplier*p.leaf_length;
        let width = multiplier*p.leaf_width*(if reduced { 1.8 } else { 1 });
        let first = m.positions.len;
        if needle || reduced { kite(m,root,axis,right,len,width,needle); }
        else { foliage::blade(m,root,axis,right,len,width); }
        tree.leaves.push(Leaf { group+j,branch,t,first,m.positions.len-first });
    }
}

// Rebuild or remove only the foliage. No bark mesh is needed.
fn season(leaves: Mesh&, tree: Tree&, leafless: bool) -> bool {
    if tree.branches.len == 0 { return false; }
    clear(leaves);
    tree.leaves.clear();
    tree.lo = tree.wood_lo;
    tree.hi = tree.wood_hi;
    if !leafless {
        for i in tree.branches.len {
            if tree.branches[i].depth != 2 { continue; }
            for j in tree.profile.clusters { cluster(leaves,tree,i,j); }
        }
        for pt in leaves.positions {
            tree.lo = min3(tree.lo,pt);
            tree.hi = max3(tree.hi,pt);
        }
    }
    tree.counts.leaves = tree.leaves.len;
    tree.counts.leaf_faces = leaves.faces.len;
    return true;
}

fn grow(wood: Mesh&, leaves: Mesh&, tree: Tree&, profile: Profile,
        stage: Stage = Stage.Mature, detail: Detail = Detail.Close,
        max_branches: i64 = 4096, max_triangles: i64 = 500000) -> const u8[:] {
    let predicted = estimate(profile,stage,detail);
    if predicted.branches == 0 { return "invalid species profile"; }
    if predicted.branches > max_branches { return "tree exceeds branch budget"; }
    if predicted.wood_faces+predicted.leaf_faces > max_triangles { return "tree exceeds triangle budget"; }
    clear(wood);
    tree.profile = profile;
    tree.stage = stage;
    tree.detail = detail;
    tree.branches.clear();
    tree.sections.clear();
    tree.pivot = float3_0;
    trunk(wood,tree);
    let stride = step(stage);
    for slot in rings(profile)*profile.spokes {
        if slot%stride == 0 { primary(wood,tree,slot); }
    }
    let end = tree.branches.len;
    for branch in 1..end {
        for slot in profile.twigs {
            if slot%stride == 0 { twig(wood,tree,branch,slot); }
        }
    }
    tree.wood_lo = wood.positions[0];
    tree.wood_hi = wood.positions[0];
    for pt in wood.positions {
        tree.wood_lo = min3(tree.wood_lo,pt);
        tree.wood_hi = max3(tree.wood_hi,pt);
    }
    tree.counts.branches = tree.branches.len;
    tree.counts.wood_faces = wood.faces.len;
    season(leaves,tree,false);
    return "";
}
