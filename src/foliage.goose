// Branches and blades are ordinary, independently reusable indexed meshes.
namespace foliage;
import .mesh;
import .sampling;

struct Tree {
    seed: u32 = 1,
    height: f32 = 2.0,         // trunk length before the crown extends it
    radius: f32 = 0.075,
    levels: i64 = 3,
    forks: i64 = 5,
    crown_start: f32 = 0.34,   // first branch as a fraction of trunk length
    spread: f32 = 51.0,        // degrees off the parent axis
    shrink: f32 = 0.56,
    lift: f32 = 0.22,          // upward bias of new shoots
    lean: float2 = float2_0,   // XZ slope of the trunk
    sides: i64 = 9,
    leaves: i64 = 9,           // blades per terminal stem
    leaf_length: f32 = 0.155,
    leaf_width: f32 = 0.078,
    wind: float2 = float2_0,   // XZ sway in fractions of trunk length
    hz: f32 = 0.35,
}

fn valid(t: const Tree&) -> bool {
    if t.levels < 0 || t.levels > 5 || t.forks < 1 || t.forks > 8 ||
       t.leaves < 0 || t.leaves > 48 || t.sides < 4 || t.sides > 16 { return false; }
    var tips = 1;
    var stems = 1;
    for i in t.levels { tips *= t.forks; stems += tips; }
    return stems <= 4096 && tips*t.leaves <= 32768 &&
           t.height >= 0.01 && t.height <= 1000.0 &&
           t.radius >= 0.003*t.height && t.radius <= 0.10*t.height &&
           t.crown_start >= 0.0 && t.crown_start <= 0.92 &&
           t.spread >= 5.0 && t.spread <= 105.0 &&
           t.shrink >= 0.35 && t.shrink <= 0.8 &&
           t.lift >= -0.5 && t.lift <= 0.75 && length_sq(t.lean) <= 1.0 &&
           t.leaf_length >= 0.002*t.height && t.leaf_length <= 0.5*t.height &&
           t.leaf_width >= 0.1*t.leaf_length && t.leaf_width <= 1.5*t.leaf_length &&
           length_sq(t.wind) <= 0.0144 && t.hz >= 0.0 && t.hz <= 10.0;
}

struct Stem {
    origin: float3, axis: float3, length: f32, radius: f32, depth: i64, seed: u32,
}

fn transverse(axis: float3) -> float3 {
    let up = if abs(axis.y) < 0.95 { v(0,1,0) } else { v(0,0,1) };
    normalize(cross(axis,up))
}

// Successive leaves and shoots advance by the golden angle in radians.
let DIVERGENCE: f32 = 2.3999632;

fn radial(axis: float3, angle: f32) -> float3 {
    let u = transverse(axis);
    u * trig::cos(angle) + cross(axis,u) * trig::sin(angle)
}

// A tapered curve with a broad bend and a second, smaller lateral deviation.
// Grow each segment along a unit tangent so bend never stretches the wood.
fn branch(wood: Mesh&, path: SweepPoint[..10]&, stem: Stem, sides: i64) {
    var seed = stem.seed;
    let u = radial(stem.axis, 6.2831853*next_random(seed));
    let w = cross(stem.axis,u);
    let trunk = stem.depth == 0;
    let steps = if trunk { 9 } else { 4 };
    let phase = 6.2831853*next_random(seed);
    var p = stem.origin;
    path.push(SweepPoint { p, stem.radius * (if trunk { 1.24 } else { 1.0 }) });
    for i in steps {
        let t: f32 = (i+1) / (steps as f32);
        let x = trig::sin(phase + 6.2831853*t) * (if trunk { 0.43 } else { 0.23 });
        let z = 0.16 * trig::sin(phase*2.0 + 4.7*t);
        let dir = if trunk && i == 0 { v(0,1,0) } else { normalize(stem.axis + u*x + w*z) };
        p += dir * (stem.length / steps);
        path.push(SweepPoint { p, stem.radius * (1.0 - 0.77*t) });
    }
    sweep(wood,path,max(4,sides-2*stem.depth),true);
}

// Place the root on the actual polyline, even between ring centers.
fn socket(path: const SweepPoint[:], t: f32) -> float3, float3 {
    let pos = t*(path.len-1);
    let j = min(floor(pos) as i64,path.len-2);
    let p = path[j].center;
    let q = path[j+1].center;
    return lerp(p,q,pos-j), normalize(q-p);
}

fn shoot(stem: Stem, path: const SweepPoint[:], tree: const Tree&, i: i64, azimuth: f32) -> Stem {
    let key = mix_bits(stem.seed + (i as u32 + 1)*0x9e3779b9);
    var seed = key ^ 0x684bc12f;
    let leader = i+1 == tree.forks;
    let u: f32 = if leader { 1.0 } else { (i+0.38*next_random(seed))/(tree.forks-1) };
    let start = if stem.depth == 0 { tree.crown_start } else { 0.22 };
    let t = start + (1.0-start)*u;
    let p, tangent = socket(path,t);
    let scale = if leader { 0.25 } else { 1.11 - 0.22*u };
    let angle = radians(tree.spread*scale*(0.84 + 0.32*next_random(seed)));
    let out = radial(stem.axis,azimuth + 0.52*(next_random(seed)-0.5));
    let side = mesh_transport(out,stem.axis,tangent);
    let axis = normalize(tangent*trig::cos(angle) + side*trig::sin(angle) + v(0,tree.lift,0));
    let span = tree.shrink*(1.15 - 0.46*u)*(0.88 + 0.24*next_random(seed));
    let len = max(0.01*tree.height,stem.length*span);
    let radius = clamp(stem.radius*(0.51-0.30*t),0.0001*tree.height,0.08*len);
    Stem { p,axis,len,radius,stem.depth+1,key }
}

// Each blade has a curved midrib, two gently folded wings and pointed
// ends. Its UV occupies a full sheet with the tip at (0.5, 0).
fn blade(m: Mesh&, root: float3, axis: float3, side: float3, len: f32, width: f32) {
    let base = m.positions.len;
    let n = cross(side,axis);
    mesh_vertex(m,root,normalize(n - axis*0.32),float2 { 0.5,0 });
    for j in 3 {
        let t = [0.23 as f32,0.53,0.81][j];
        let r = [0.77 as f32,1.0,0.61][j];
        let center = root + (axis*t + n*(0.32*t*(1.0-t)))*len;
        for i in 3 {
            let k: f32 = i-1;
            let x = 0.5*r*k;
            let p = center + (side*x - n*(0.17*abs(x)))*width;
            let normal = normalize(n + side*(0.17*k) - axis*(0.32-0.64*t));
            mesh_vertex(m,p,normal,float2 { 0.5+x,t });
        }
        let row = base + 1 + j*3;
        if j == 0 {
            mesh_face(m,base,row+1,row);
            mesh_face(m,base,row+2,row+1);
        } else { mesh_strip(m,row-3,row,2); }
    }
    mesh_vertex(m,root+axis*len,normalize(n+axis*0.32),float2 { 0.5,1 });
    mesh_face(m,base+7,base+8,base+10);
    mesh_face(m,base+8,base+9,base+10);
}

fn spray(m: Mesh&, stem: Stem, path: const SweepPoint[:], tree: const Tree&, phase: f32) {
    var seed = stem.seed ^ 0x9f936fc9;
    let start = 6.2831853*next_random(seed);
    let flutter = 2.2*length(tree.wind);
    for i in tree.leaves {
        let t = 1.0 - 0.88*(i + 0.35*next_random(seed))/tree.leaves;
        let p, tangent = socket(path,t);
        let out = radial(stem.axis,start + i*DIVERGENCE);
        let axis = normalize(tangent*(0.32+0.45*next_random(seed)) +
                             mesh_transport(out,stem.axis,tangent) + v(0,0.14,0));
        var roll = (next_random(seed)-0.5)*1.8;
        if flutter > 0.0 { roll += flutter*trig::sin(phase*3.0+start+i); }
        let side = radial(axis,roll);
        let size = 0.76 + 0.44*next_random(seed);
        blade(m,p,axis,side,size*tree.leaf_length,size*tree.leaf_width);
    }
}

// One continuous shear field moves every joint, including leaf roots.
// Apply the inverse transpose of that shear to the shading normals.
fn sway(m: Mesh&, first: i64, tree: const Tree&, phase: f32) {
    let wind = v(tree.wind.x,0,tree.wind.y);
    if wind == float3_0 { return; }
    let wave = 0.77*trig::sin(phase) + 0.23*trig::sin(phase*2.0+1.4);
    for i in first..m.positions.len {
        let y = max(0.0,m.positions[i].y/tree.height);
        let gain = 1.4/(1.0 + 0.4*y*y);
        let slope = 2.0*y*gain*gain/1.4;
        m.positions[i] += wind*(wave*tree.height*y*y*gain);
        let n = m.normals[i];
        m.normals[i] = normalize(n - v(0,wave*slope*dot(n,wind),0));
    }
}

// Append one tree to a pair of meshes. All randomness is local to each
// stem. Changing leaf count or seeking in time leaves its skeleton intact.
fn grow(wood: Mesh&, leaves: Mesh&, tree: Tree, time: f32 = 0.0) -> bool {
    if !valid(tree) || !(abs(time) <= 1.0e8) { return false; }
    let phase = 6.2831853*(time*tree.hz + uniform(tree.seed));
    let first = wood.positions.len;
    let blades = leaves.positions.len;
    let axis = normalize(v(tree.lean.x,1,tree.lean.y));
    // Depth-first traversal holds at most 1 + levels*(forks-1) stems.
    var stack: Stem[..36] = [Stem { float3_0,axis,tree.height,tree.radius,0,tree.seed }];
    while stack.len > 0 {
        let stem = stack[stack.len-1];
        stack.pop();
        var path: SweepPoint[..10] = [];
        branch(wood,path,stem,tree.sides);
        if stem.depth == tree.levels {
            spray(leaves,stem,path,tree,phase);
        } else {
            let azimuth = 6.2831853*uniform(stem.seed ^ 0x73adc462);
            for i in tree.forks {
                stack.push(shoot(stem,path,tree,i,azimuth+i*DIVERGENCE));
            }
        }
    }
    sway(wood,first,tree,phase);
    sway(leaves,blades,tree,phase);
    return true;
}
