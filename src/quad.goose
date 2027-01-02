// Measured quadrupeds. Follow glTF in metres with +Y up, +Z forward,
// anatomical left on +X and the neutral floor at origin.y.
namespace quad;
import .rig;
import .body_guard;
import .scene_skin;

// Width is the lateral distance from centreline to one limb. The contact
// pivot lies sole metres above the floor, advance metres ahead of the root.
struct Leg {
    height: f32, width: f32, upper: f32, lower: f32, distal: f32, sole: f32, advance: f32,
    ratio: f32, // bind ankle flexion per radian of elbow or stifle flexion
    min_flex: f32 = 0.08, max_flex: f32 = 2.45,
    min_ankle: f32 = 0, max_ankle: f32 = 2.10, // a negative minimum permits extension
}

// Auto keeps the original sizing rule for custom pawed rigs.
enum PawProfile { Auto, Canine, Feline }

struct Shape {
    length: f32, arch: f32, fore: Leg, hind: Leg,
    neck: float3, head: float3, tail: float3[4],
    hoof: bool = false, origin: float3 = float3_0,
    paw_profile: PawProfile = PawProfile.Auto,
}

// Hooves have their own gait. Resolve paw timing, recovery and impact
// mass together so changing a link length cannot switch an explicit fit.
fn feline(shape: const Shape&) -> bool {
    !shape.hoof && (shape.paw_profile == PawProfile.Feline ||
        (shape.paw_profile == PawProfile.Auto && shape.fore.distal < shape.fore.height*0.19))
}

fn scaled_leg(var leg: Leg, height: f32) -> Leg {
    leg.height *= height;
    leg.width *= height;
    leg.upper *= height;
    leg.lower *= height;
    leg.distal *= height;
    leg.sole *= height;
    leg.advance *= height;
    leg
}

fn cat(height: f32 = 0.25) -> Shape {
    Shape {
        1.12*height,0.085*height,
        scaled_leg(Leg { 1,0.17,0.392,0.452,0.166,0.060,0.04,0.07,0.08,2.45,-0.79,2.35 },height),
        scaled_leg(Leg { 1.028,0.18,0.39,0.414,0.265,0.08,-0.035,0.85,0.08,2.45,0,2.20 },height),
        v(0,0.046,0.074)*height,v(0,0.148,0.173)*height,
        [v(0,0.094,-0.144)*height,v(0,0.211,-0.106)*height,
         v(0,0.249,-0.064)*height,v(0,0.22,0.081)*height],
        false,float3_0,PawProfile.Feline,
    }
}

fn dog(height: f32 = 0.55) -> Shape {
    Shape {
        1.08*height,0.045*height,
        scaled_leg(Leg { 1,0.17,0.37,0.475,0.21,0.036,0.04,-0.50,0.08,2.45,-1.36 },height),
        scaled_leg(Leg { 0.98,0.17,0.395,0.435,0.315,0.036,-0.04,0.80 },height),
        v(0,0.09,0.11)*height,v(0,0.21,0.19)*height,
        [v(0,0.05,-0.13)*height,v(0,-0.05,-0.24)*height,
         v(0,-0.14,-0.22)*height,v(0,-0.19,-0.16)*height],
        false,float3_0,PawProfile.Canine,
    }
}

fn horse(height: f32 = 1.40) -> Shape {
    Shape {
        1.06*height,-0.022*height,
        scaled_leg(Leg { 1,0.136,0.325,0.365,0.34,0.085,0.02,0.22,0.12,2.1 },height),
        scaled_leg(Leg { 1.035,0.144,0.355,0.388,0.335,0.085,-0.045,0.72,0.15,2.15 },height),
        v(0,0.14,0.05)*height,v(0,0.43,0.31)*height,
        [v(0,0.05,-0.14)*height,v(0,-0.19,-0.14)*height,
         v(0,-0.29,-0.07)*height,v(0,-0.32,-0.04)*height],true,
    }
}

// ForeL, ForeR, HindL, HindR. The ankle is the carpus or hock.
struct Limb { root: i32, bend: i32, ankle: i32, foot: i32 }
struct Ids {
    pelvis: i32 = 0, spine: i32 = 1, chest: i32 = 2, neck: i32 = 3, head: i32 = 4,
    tail: i32[4] = [5,6,7,8],
    legs: Limb[4] = [Limb { 9,10,11,12 },Limb { 13,14,15,16 },
                     Limb { 17,18,19,20 },Limb { 21,22,23,24 }],
}

fn labels(shape: Shape) -> const u8[:][25] {
    ["Pelvis","Spine","Chest","Neck","Head","TailBase","Tail1","Tail2","TailTip",
     "ShoulderL","ElbowL","CarpusL","ForeL","ShoulderR","ElbowR","CarpusR","ForeR",
     "HipL","StifleL","HockL","HindL","HipR","StifleR","HockR","HindR"]
}

fn neutral(shape: Shape, index: i64) -> float3 {
    let leg = if index < 2 { shape.fore } else { shape.hind };
    let z = if index < 2 { 0.5*shape.length } else { -0.5*shape.length };
    shape.origin+v(if index%2 == 0 { leg.width } else { -leg.width },leg.sole,z+leg.advance)
}

struct Result {
    message: const u8[:] = "", limited: bool = false, residual: f32 = 0,
    flex: f32 = 0, ankle: f32 = 0,
}

fn valid_leg(leg: Leg) -> bool {
    for size in [leg.height,leg.width,leg.upper,leg.lower,leg.distal] {
        if size <= 0 || !mesh_positive(size*size) { return false; }
    }
    leg.sole >= 0 && leg.sole < leg.height && is_finite(leg.advance) &&
    leg.ratio >= MIN_RATIO && leg.ratio <= 1 &&
    leg.min_flex >= 0 && leg.min_flex <= leg.max_flex && leg.max_flex < PI &&
    leg.min_ankle > -PI && leg.min_ankle <= leg.max_ankle && leg.max_ankle < PI &&
    valid_coupling(leg,leg.ratio)
}

fn valid_shape(shape: const Shape&) -> bool {
    if !valid_leg(shape.fore) || !valid_leg(shape.hind) || shape.length <= 0 ||
       !mesh_positive(shape.length*shape.length) || !is_finite(shape.arch*shape.arch) ||
       !is_finite(length_sq(shape.origin)) { return false; }
    for p in [shape.neck,shape.head,shape.tail[0],shape.tail[1],shape.tail[2],shape.tail[3]] {
        if !mesh_positive(length_sq(p)) { return false; }
    }
    true
}

// The three pairwise angles are flex, abs(ratio)*flex and
// abs(1-ratio)*flex. The squared radius is a constant plus a positive
// multiple of each cosine. It decreases while all angles stay in [0,pi].
// For extension, the outer links reach pi first. Stop there even
// if both hinges individually allow more travel.
fn flex_limits(leg: const Leg&, ratio: f32) -> f64, f64 {
    var lo: f64 = leg.min_flex;
    var hi: f64 = leg.max_flex;
    if ratio > 0 {
        lo = max(lo,(leg.min_ankle as f64)/ratio);
        hi = min(hi,(leg.max_ankle as f64)/ratio);
    } else if ratio < 0 {
        lo = max(lo,(leg.max_ankle as f64)/ratio);
        hi = min(hi,min((leg.min_ankle as f64)/ratio,PI/(1.0-(ratio as f64))));
    }
    if lo > hi {
        // A stop authored as flex*ratio is rounded to f32. Dividing
        // it in f64 can miss a shared endpoint. Check the actual angle
        // applied by plant_coupled without widening either limit.
        let stop = if lo > leg.max_flex { leg.max_flex } else { leg.min_flex };
        let ankle = stop*ratio;
        if ankle >= leg.min_ankle && ankle <= leg.max_ankle &&
           abs((1.0-(ratio as f64))*stop) <= PI {
            return stop,stop;
        }
    }
    return lo,hi;
}

// A running dog's wrist opens further under load than its elbow bends.
const MIN_RATIO: f32 = -2;

fn valid_coupling(leg: const Leg&, ratio: f32) -> bool {
    if !(ratio >= MIN_RATIO && ratio <= 2) || (ratio < 0 && leg.min_ankle >= 0) { return false; }
    if ratio == 0 { return leg.min_ankle <= 0 && leg.max_ankle >= 0; }
    let lo,hi = flex_limits(leg,ratio);
    lo <= hi
}

fn offset(leg: const Leg&, flex: f64) -> f64, f64 {
    let last = flex*(1-(leg.ratio as f64));
    let along = leg.upper+leg.lower*trig::cos(flex)+leg.distal*trig::cos(last);
    let forward = leg.lower*trig::sin(flex)+leg.distal*trig::sin(last);
    return along,forward;
}

fn angles(leg: const Leg&, distance2: f64) -> f32, f32 {
    let lower,upper = flex_limits(leg,leg.ratio);
    var lo = lower;
    var hi = upper;
    for step in 30 {
        let angle = (lo+hi)*0.5;
        let y,z = offset(leg,angle);
        if y*y+z*z > distance2 { lo = angle; } else { hi = angle; }
    }
    let flex = clamp(((lo+hi)*0.5) as f32,leg.min_flex,leg.max_flex);
    let y,z = offset(leg,flex);
    return flex,trig::atan2(z,y) as f32;
}

fn pitch(angle: f32) -> floatq { spin(v(1,0,0),angle) }

const TRUNK_PARENTS: i32[9] = [-1,0,1,2,3,0,5,6,7];

fn trunk(shape: const Shape&) -> float3[9] {
    let rise = (shape.fore.height-shape.hind.height)*0.5;
    [shape.origin+v(0,shape.hind.height,-0.5*shape.length),
     v(0,rise+shape.arch,shape.length*0.5),v(0,rise-shape.arch,shape.length*0.5),
     shape.neck,shape.head,shape.tail[0],shape.tail[1],shape.tail[2],shape.tail[3]]
}

fn links(leg: const Leg&, index: i64) -> float3[4] {
    [v(if index%2 == 0 { leg.width } else { -leg.width },0,0),
     v(0,-leg.upper,0),v(0,-leg.lower,0),v(0,-leg.distal,0)]
}

// Pre-bend the four chains at their neutral targets. Store those rotations
// in the bind pose so a reset restores the standing animal.
fn build(out: rig::Skeleton&, shape: Shape = dog()) -> Ids, const u8[:] {
    let ids = Ids {};
    if !valid_shape(shape) { return ids,"invalid quadruped measurements or joint limits"; }
    var s = rig::Skeleton {};
    for p,i in trunk(shape) { rig::joint(s,TRUNK_PARENTS[i],p); }
    for limb,i in ids.legs {
        let leg = if i < 2 { shape.fore } else { shape.hind };
        let sign: f32 = if i < 2 { 1 } else { -1 };
        let down = leg.height-leg.sole;
        let flex,lead = angles(leg,(down as f64)*down+(leg.advance as f64)*leg.advance);
        let aim = sign*lead-trig::atan2(leg.advance,down);
        let offsets = links(leg,i);
        rig::joint(s,if i < 2 { ids.chest } else { ids.pelvis },offsets[0],pitch(aim));
        rig::joint(s,limb.root,offsets[1],pitch(-sign*flex));
        rig::joint(s,limb.bend,offsets[2],pitch(sign*clamp(leg.ratio*flex,leg.min_ankle,leg.max_ankle)));
        rig::joint(s,limb.ankle,offsets[3],conjugate(s.joints[limb.ankle].world.rotation));
        if !(distance(s.joints[limb.foot].world.translation,neutral(shape,i)) <= 1e-5*leg.height) {
            return ids,"unreachable neutral quadruped contact";
        }
    }
    if !body::guard_finite(s) { return ids,"quadruped bind exceeds coordinate range"; }
    for &j in s.joints {
        if j.parent >= 0 && j.world.translation == s.joints[j.parent].world.translation {
            return ids,"quadruped offset lost at this scale";
        }
    }
    out.joints.clear();
    out.joints.append(s.joints);
    return ids,"";
}

// Match the measured hierarchy while allowing appended helper bones and
// runtime changes to flexion limits. Reuse the skin writer’s bind checks.
fn matches(s: const rig::Skeleton&, shape: const Shape&) -> bool {
    if s.joints.len < 25 { return false; }
    for p,i in trunk(shape) {
        let j = s.joints[i];
        if j.parent != TRUNK_PARENTS[i] || j.bind.translation != p { return false; }
    }
    let ids = Ids {};
    for limb,i in ids.legs {
        let leg = if i < 2 { shape.fore } else { shape.hind };
        var parent = if i < 2 { ids.chest } else { ids.pelvis };
        for p,k in links(leg,i) {
            let id = limb.root+k;
            let j = s.joints[id];
            if j.parent != parent || j.bind.translation != p { return false; }
            parent = id as i32;
        }
    }
    var world: rig::Pose[>..] = [];
    var inverse: float4x4[>..] = [];
    for &j,i in s.joints {
        if j.parent < -1 || j.parent >= i || rig::append_bind(j,world,inverse) != "" { return false; }
    }
    true
}

// Pin the paw or hoof pivot and its orientation in world space. A root
// translation can slide the shoulder blade or hip. The three links keep
// their bind lengths. The parent supplies a stable lateral hinge axis.
fn plant(s: rig::Skeleton&, ids: Ids, shape: Shape, index: i64, goal: float3,
         rotation: floatq = floatq_identity) -> Result {
    let leg = if index < 2 { shape.fore } else { shape.hind };
    plant_coupled(s,ids,shape,index,goal,rotation,leg.ratio)
}

// The bind ratio stays in [MIN_RATIO,1]. During motion the ankle may bend
// further than the elbow or stifle (up to 2), or extend under load
// (down to MIN_RATIO) on an animal with a negative min_ankle.
fn plant_coupled(s: rig::Skeleton&, ids: Ids, shape: Shape, index: i64, goal: float3,
                 rotation: floatq, ratio: f32) -> Result {
    if index < 0 || index >= 4 || ids != (Ids {}) || s.joints.len < 25 ||
       !valid_shape(shape) || !mesh_finite(goal) || !mesh_positive(length_sq(rotation)) {
        return Result { "invalid quadruped, contact or orientation" };
    }
    let limb = ids.legs[index];
    var leg = if index < 2 { shape.fore } else { shape.hind };
    if !valid_coupling(leg,ratio) {
        return Result { "invalid quadruped ankle coupling" };
    }
    leg.ratio = ratio;
    let parent = if index < 2 { ids.chest } else { ids.pelvis };
    if !matches(s,shape) { return Result { "quadruped bind does not match measurements" }; }
    for id in [limb.bend,limb.ankle,limb.foot] {
        if s.joints[id].delta.translation != float3_0 { return Result { "expected three fixed quadruped links" }; }
    }
    var posed = rig::Skeleton {};
    if !body::guard_pose(posed,s) { return Result { "invalid quadruped pose" }; }
    let delta = goal-posed.joints[limb.root].world.translation;
    if !is_finite(length_sq(delta)) { return Result { "quadruped contact out of range" }; }
    let frame = posed.joints[parent].world.rotation;
    let down = v(0,-1,0);
    let hinge = v(1,0,0);
    let dir = mesh_unit(delta,rotate(frame,down));
    let lateral = cross(dir,cross(rotate(frame,hinge),dir));
    let axis = if length_sq(lateral) < 1e-12 { rig::perpendicular(dir,rotate(frame,down)) }
               else { normalize(lateral) };
    let plane = rig::swing(hinge,axis,dir);
    let reference = rotate(plane,down);
    let turn = trig::atan2(dot(axis,cross(reference,dir)),dot(reference,dir));
    let flex,lead = angles(leg,length_sq(rig::pin_vector(delta)));
    let sign: f32 = if index < 2 { 1 } else { -1 };
    let ankle = clamp(flex*leg.ratio,leg.min_ankle,leg.max_ankle);
    let bend = conjugate(posed.joints[limb.bend].bind.rotation);
    let end = conjugate(posed.joints[limb.ankle].bind.rotation);
    posed.joints[limb.bend].delta.rotation = mul(bend,pitch(-sign*flex));
    posed.joints[limb.ankle].delta.rotation = mul(end,pitch(sign*ankle));
    rig::orient(posed,limb.root,mul(spin(axis,turn+sign*lead),plane));
    rig::orient(posed,limb.foot,rotation);
    let residual = distance(goal,posed.joints[limb.foot].world.translation);
    if !is_finite(residual) || !body::guard_finite(posed) {
        return Result { "quadruped pose out of range" };
    }
    for j,i in posed.joints { s.joints[i] = j; }
    Result { "",residual > 1e-5*leg.height,residual,flex,ankle }
}
