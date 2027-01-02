// The soft half of an animal, tuned on a cat. Muscles swell with the force they make, the
// chest breathes, the belly and the thighs swing on springs, and the tail
// drags behind the hips. Everything follows from the bones' motion.
namespace feline;
import .feline;

// A mass of flesh on one bone, as an extra joint. Its place and size are
// in the bind pose. The skin inside the ellipsoid follows it.
struct Flesh {
    name: const u8[:],
    parent: i32,
    at: float3,
    size: float3,
    out: float3 = float3_0, // how far full effort pushes it, metres
    breath: float3 = float3_0, // how far a full breath pushes it
    swing: float3 = float3_0, // how far it can swing each way, 0 for none
    hz: f32 = 6, damping: f32 = 0.3,
}

const FLESH: i64 = 12;

fn place_of(actor: const rig::Skeleton&, id: i32) -> float3 { actor.joints[id].world.translation }

// A point on the bone that starts at a joint and ends at the next.
fn partway(actor: const rig::Skeleton&, id: i32, t: f32) -> float3 {
    lerp(place_of(actor,id),place_of(actor,id+1),t)
}

fn flesh(shape: const quad::Shape&, actor: const rig::Skeleton&) -> Flesh[FLESH] {
    let ids = quad::Ids {};
    let h = shape.fore.height;
    let spine = place_of(actor,ids.spine);
    let chest = place_of(actor,ids.chest);
    let pelvis = place_of(actor,ids.pelvis);
    let mid = shape.origin.x;
    let wide = max(shape.fore.width,shape.hind.width);
    let floor_at = shape.origin.y;
    let side_z = lerp(spine,chest,0.45).z;
    let ribs = v(mid,floor_at+0.86*h,side_z);
    let belly = v(mid,floor_at+0.66*h,lerp(spine,chest,0.1).z);
    let pouch = v(mid,floor_at+0.64*h,lerp(pelvis,spine,0.55).z);
    [Flesh { "RibL",ids.spine,ribs+v(0.8*wide,0,0),v(0.40,0.52,0.62)*h,float3_0,v(0.030,0.006,0)*h },
     Flesh { "RibR",ids.spine,ribs-v(0.8*wide,0,0),v(0.40,0.52,0.62)*h,float3_0,v(-0.030,0.006,0)*h },
     Flesh { "Belly",ids.spine,belly,v(0.55,0.34,0.62)*h,float3_0,v(0,-0.016,0)*h,v(0.022,0.036,0.022)*h,4.8,0.32 },
     Flesh { "Pouch",ids.pelvis,pouch,v(0.50,0.36,0.52)*h,float3_0,v(0,-0.010,0)*h,v(0.035,0.055,0.035)*h,3.8,0.32 },
     Flesh { "HaunchL",ids.legs[2].root,partway(actor,ids.legs[2].root,0.42)+v(0.05*h,0,-0.06*h),v(0.30,0.36,0.36)*h,v(0.050,0.012,-0.045)*h,float3_0,v(0.025,0.035,0.030)*h,7.5,0.30 },
     Flesh { "HaunchR",ids.legs[3].root,partway(actor,ids.legs[3].root,0.42)-v(0.05*h,0,0.06*h),v(0.30,0.36,0.36)*h,v(-0.050,0.012,-0.045)*h,float3_0,v(0.025,0.035,0.030)*h,7.5,0.30 },
     Flesh { "CalfL",ids.legs[2].bend,partway(actor,ids.legs[2].bend,0.30)-v(0,0,0.04*h),v(0.20,0.24,0.22)*h,v(0.010,0.010,-0.034)*h },
     Flesh { "CalfR",ids.legs[3].bend,partway(actor,ids.legs[3].bend,0.30)-v(0,0,0.04*h),v(0.20,0.24,0.22)*h,v(-0.010,0.010,-0.034)*h },
     Flesh { "BladeL",ids.chest,place_of(actor,ids.legs[0].root)+v(0,0.16*h,-0.04*h),v(0.26,0.30,0.34)*h,v(0.012,0.010,0)*h },
     Flesh { "BladeR",ids.chest,place_of(actor,ids.legs[1].root)+v(0,0.16*h,-0.04*h),v(0.26,0.30,0.34)*h,v(-0.012,0.010,0)*h },
     Flesh { "ArmL",ids.legs[0].root,partway(actor,ids.legs[0].root,0.45)+v(0.04*h,0,0),v(0.24,0.30,0.28)*h,v(0.032,0.006,-0.016)*h,float3_0,v(0.012,0.018,0.012)*h,9,0.35 },
     Flesh { "ArmR",ids.legs[1].root,partway(actor,ids.legs[1].root,0.45)-v(0.04*h,0,0),v(0.24,0.30,0.28)*h,v(-0.032,0.006,-0.016)*h,float3_0,v(0.012,0.018,0.012)*h,9,0.35 }]
}

// Add the joints of the flesh after the 25 of the bones.
fn build(actor: rig::Skeleton&, shape: const quad::Shape&) -> const u8[:] {
    if actor.joints.len != 25 || !quad::matches(actor,shape) { return "expected the 25 joints of a measured animal"; }
    rig::reset(actor);
    for f in flesh(shape,actor) {
        let p = actor.joints[f.parent].world;
        let back = conjugate(p.rotation);
        rig::joint(actor,f.parent,rotate(back,f.at-p.translation),back);
    }
    ""
}

// Hand the flesh its share of the bones' skin. The model keeps its shape
// as long as the flesh stays put.
fn share(weights: rig::Weights[:], points: const float3[:], shape: const quad::Shape&,
         actor: const rig::Skeleton&) -> const u8[:] {
    if weights.len != points.len || actor.joints.len != 25+FLESH { return "expected weights for every point and an animal with flesh"; }
    let list = flesh(shape,actor);
    for &w,i in weights {
        var row: f32[25+FLESH] = [0;25+FLESH];
        for link in w.links {
            if link.joint < 0 || link.joint >= 25 { return "expected weights for the 25 joints of the bones"; }
            row[link.joint] += link.weight;
        }
        for bone in 25 {
            if row[bone] == 0 { continue; }
            var part: f32[FLESH] = [0;FLESH];
            var sum: f32 = 0;
            for f,k in list {
                if f.parent != bone { continue; }
                let d = length_sq((points[i]-f.at)/f.size);
                if d >= 1 { continue; }
                part[k] = (1-d)*(1-d);
                sum += part[k];
            }
            if sum == 0 { continue; }
            let whole = row[bone];
            let scale = if sum > 1 { 1/sum } else { 1.0 };
            for x,k in part { row[25+k] += whole*x*scale; row[bone] -= whole*x*scale; }
        }
        // The four largest stay.
        var next = rig::Weights {};
        var total: f32 = 0;
        for n in 4 {
            var best = -1;
            for x,j in row { if x > 0.002 && (best < 0 || x > row[best]) { best = j; } }
            if best < 0 { break; }
            next.links.push(rig::Influence { best as i32,row[best] });
            total += row[best];
            row[best] = 0;
        }
        if total <= 0 { return "a point has no weight"; }
        for &link in next.links { link.weight /= total; }
        w = next;
    }
    ""
}

// Heart and lungs. Effort is 1 for a sprint. Rates are per minute.
struct Vitals {
    effort: f32 = 0, // recent work, rises within a second and fades over many
    heart: f32 = 150, breaths: f32 = 28,
    beat: f32 = 0, breath: f32 = 0, // running counts, whole at each beat and each breath in
}

fn live(a: Vitals&, work: f32, dt: f32) {
    let goal = clamp(work,0.0,1.0);
    a.effort += (goal-a.effort)*(1-trig::exp2(-dt/(if goal > a.effort { 0.9 } else { 14.0 })));
    a.heart = 150+110*a.effort;
    a.breaths = 28+150*a.effort*a.effort;
    a.beat += a.heart*dt/60;
    a.breath += a.breaths*dt/60;
}

// How full the chest is, 0 to 1. Breathing in is quicker than out.
fn lungs(a: const Vitals&) -> f32 {
    let x = a.breath-floor(a.breath);
    if x < 0.42 { soft(x/0.42) } else { 1-soft((x-0.42)/0.58) }
}

// A knock of the heart against the ribs, 0 to 1.
fn pulse(a: const Vitals&) -> f32 {
    let x = a.beat-floor(a.beat);
    let first = max(0.0,1-abs(x-0.08)/0.08);
    let second = 0.45*max(0.0,1-abs(x-0.36)/0.08);
    max(first*first,second*second)
}

struct Swing { offset: float3 = float3_0, speed: float3 = float3_0, last: float3 = float3_0, rate: float3 = float3_0 }

root struct Soft {
    parts: Swing[FLESH] = [Swing {};FLESH],
    effort: f32[4] = [0;4], // per leg, what its muscles make now
    tail: float3[4] = [float3_0;4], // ends of the four links
    drift: float3[4] = [float3_0;4],
    root: float3 = float3_0, // where the tail started a step ago
    vitals: Vitals = Vitals {},
    started: bool = false,
}

// Skin gets stiffer the further it goes.
fn give(x: f32, room: f32) -> f32 { if room <= 0 { 0 } else { x/sqrt(1+x*x/(room*room)) } }

// Advance the flesh by one step of dt after set() moved the bones, and
// lay it on the skeleton. Forces are the paws' in body weights.
fn settle(s: Soft&, actor: rig::Skeleton&, shape: const quad::Shape&, list: const Flesh[FLESH]&,
          force: f32[4], dt: f32) {
    let ids = quad::Ids {};
    // A muscle takes some 30 ms to build its force and 50 to let go.
    var most: f32 = 0;
    for &e,i in s.effort {
        let goal = clamp(force[i]*(if i < 2 { 0.75 } else { 0.62 }),0.0,1.0);
        e += (goal-e)*(1-trig::exp2(-dt/(if goal > e { 0.020 } else { 0.036 })));
        most = max(most,e);
    }
    let air = lungs(s.vitals);
    let depth = 0.45+0.75*s.vitals.effort;
    let knock = pulse(s.vitals)*(0.05+0.1*s.vitals.effort);
    for f,k in list {
        let j = 25+k;
        let base = actor.joints[f.parent].world;
        let rest = rig::combine(base,actor.joints[j].bind);
        let p = rest.translation;
        var m = s.parts[k];
        if !s.started { m = Swing { last:p }; }
        let rate = (p-m.last)/dt;
        let push = if s.started && m.rate != float3_0 { (rate-m.rate)/dt } else { float3_0 };
        m.last = p;
        m.rate = rate;
        // The mass keeps going while the bone under it speeds up or stops.
        let a = rotate(conjugate(rest.rotation),-push);
        // Springs are tuned on a cat. Larger masses swing slower.
        let w = 6.2831853*f.hz*sqrt(min(1,0.30/shape.fore.height));
        m.speed += (a-m.offset*(w*w)-m.speed*(2*f.damping*w))*dt;
        m.offset += m.speed*dt;
        s.parts[k] = m;
        let sway = v(give(m.offset.x,f.swing.x),give(m.offset.y,f.swing.y),give(m.offset.z,f.swing.z));
        let limb: i64 = if f.parent == ids.legs[0].root { 0 } else if f.parent == ids.legs[1].root { 1 }
                        else if f.parent == ids.legs[2].root || f.parent == ids.legs[2].bend { 2 }
                        else if f.parent == ids.legs[3].root || f.parent == ids.legs[3].bend { 3 }
                        else if k == 8 { 0 } else if k == 9 { 1 } else { -1 };
        let work = if limb >= 0 { s.effort[limb] } else { 0.0 };
        var d = f.out*work+f.breath*(air*depth+knock)+sway;
        // The blade rides up over the ribs as the leg under it takes the
        // weight, and slides with the shoulder.
        if k == 8 || k == 9 {
            let root = actor.joints[ids.legs[k-8].root];
            let slip = rotate(root.bind.rotation,root.delta.translation);
            d += v(0,0.8*slip.y,0.75*slip.z);
        }
        actor.joints[j].delta = rig::Pose { d };
    }
    drag(s,actor,shape,dt);
    s.started = true;
    rig::evaluate(actor);
}

// The tail as four links on springs towards the pose the trunk gives it.
fn drag(s: Soft&, actor: rig::Skeleton&, shape: const quad::Shape&, dt: f32) {
    let ids = quad::Ids {};
    var goal: float3[5] = [float3_0;5];
    var size: f32[4] = [0;4];
    var held: floatq[4] = [floatq_identity;4];
    for id,i in ids.tail { goal[i] = actor.joints[id].world.translation; }
    let last = actor.joints[ids.tail[3]];
    let tip = rotate(last.world.rotation,shape.tail[3]);
    goal[4] = goal[3]+unit(tip)*0.8*length(shape.tail[3]);
    for i in 4 { size[i] = distance(goal[i+1],goal[i]); }
    if !s.started {
        for i in 4 { s.tail[i] = goal[i+1]; s.drift[i] = float3_0; }
        s.root = goal[0];
        return;
    }
    // Damp against the hips' own speed. A steady walk leaves no lag.
    let carried = (goal[0]-s.root)/dt;
    s.root = goal[0];
    // A cat's tail drags. Others carry theirs stiffer.
    let firm: f32 = if quad::feline(shape) { 1 } else { 2 };
    let hz: f32[4] = [8.5,5.6,4.0,3.0];
    // Leave room for the coat around the tail as it follows a crouch.
    let ground = shape.origin.y+0.08*shape.fore.height;
    var anchor = goal[0];
    for i in 4 {
        let before = s.tail[i];
        let w = 6.2831853*hz[i]*firm;
        s.drift[i] += ((goal[i+1]-before)*(w*w)+(carried-s.drift[i])*(2*0.42*w))*dt;
        var p = anchor+unit(before+s.drift[i]*dt-anchor)*size[i];
        p.y = max(p.y,min(ground,anchor.y));
        p = anchor+unit(p-anchor)*size[i];
        s.drift[i] = (p-before)/dt;
        s.tail[i] = p;
        let world = actor.joints[ids.tail[i]].world.rotation;
        let turn = rig::swing(goal[i+1]-goal[i],p-anchor,rotate(world,v(1,0,0)));
        held[i] = mul(turn,world);
        anchor = p;
    }
    for id,i in ids.tail { rig::orient(actor,id,held[i]); }
}
