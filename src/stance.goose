// Find the joints of an animal or a person in the pose they stand in.
// Feet, belly, back, head and tail give the measurements for a
// quad::Shape or body::Shape. Nothing here depends on how the model
// was made.
namespace stance;
import .stance_solid;
import .quad;
import .body;

enum Kind { None, Animal, Person }
enum Like { Auto, Dog, Cat, Horse }

// Where an arm leaves the body, the way back to the shoulder and the hand.
struct Pit { at: float3 = float3_0, up: float3 = float3 { 0,1,0 }, tip: float3 = float3_0 }

struct Fit {
    kind: Kind = Kind.None,
    like: Like = Like.Auto,
    animal: quad::Shape = quad::dog(),
    person: body::Shape = body::Shape {},
    person_ids: body::Ids = body::Ids {},
    floor_at: float3 = float3_0, // middle of the feet
    has_tail: bool = false,
    tall: f32 = 1, // height of the whole model
    pits: Pit[2] = [Pit {};2], // of a person's left and right arm
    toe: f32 = 0, heel: f32 = 0, // reach of a person's sole from the ankle
}

// Where the joints of each family sit, as shares of the back height or of
// the height of the shoulder or hip above them. Measured on the standing
// Footfall animals.
struct Family {
    shoulder: f32, hip: f32, elbow: f32, carpus: f32, stifle: f32, hock: f32,
    hip_ahead: f32, arch: f32, skull_down: f32, skull_back: f32,
    breast: f32, neck: f32,
    elbow_back: f32 = 0.18, knee_ahead: f32 = 0.165,
}

fn family(like: Like) -> Family {
    if like == Like.Cat {
        return Family { 0.766,0.787,0.644,0.218,0.65,0.352,0.019,0.065,0.25,0.04,0.229,0.36,0.117,0.115 };
    }
    if like == Like.Horse { return Family { 0.855,0.885,0.748,0.418,0.692,0.403,0.038,-0.019,0.122,0.028,0.13,0.26 }; }
    Family { 0.852,0.835,0.705,0.297,0.654,0.347,0.034,0.038,0.077,0.072,0.13,0.36 }
}

fn mix(a: f32, b: f32, t: f32) -> f32 { a+(b-a)*t }

// Lowest solid run above y in the middle of the body, as bottom and top.
fn trunk_run(s: const Solid&, x: f32, z: f32, y: f32) -> float2 {
    let i = clamp(floor((x-s.lo.x)/s.cell) as i64,1,s.nx-2);
    let k = clamp(floor((z-s.lo.z)/s.cell) as i64,1,s.nz-2);
    var from: i64 = -1;
    for j in layer(s,y)..s.ny {
        var on = false;
        for dx in -1..2 { if s.full[cell_at(s,i+dx,j,k)] == 1 { on = true; } }
        if on && from < 0 { from = j; }
        if !on && from >= 0 { return float2 { layer_y(s,from)-0.5*s.cell,layer_y(s,j)-0.5*s.cell }; }
    }
    float2 { -1,-1 }
}

fn turn_to(degrees: i64) -> const u8[:] {
    if degrees == 180 { "the model faces away, add --turn 180" }
    else { "the model faces sideways, add --turn 90 or --turn 270" }
}

fn fit(out: Fit&, s: Solid&, like: Like = Like.Auto) -> const u8[:] {
    var legs = Legs {};
    trace_legs(legs,s);
    let n = legs.paws.len;
    out = Fit {};
    if n == 2 { return fit_person(out,s,legs); }
    if n == 4 { return fit_animal(out,s,legs,like); }
    if n == 0 { return "nothing stands on the floor"; }
    if n == 1 { return "found one foot on the floor. Stand the legs apart, for two or four separate feet"; }
    if n == 3 { return "found three feet on the floor. Put every foot down, for two or four separate feet"; }
    "found more than four feet on the floor. Only people and four-legged animals can be rigged"
}

// Angle of a link from straight down, positive when it swings back.
fn slope(d: float2) -> f32 { trig::atan2(-d.x,-d.y) }

// Three links through four points in the side view, as (z, height).
fn links(leg: quad::Leg&, root: float2, var bend: float2, ankle: float2, foot: float2, sign: f32) {
    for step in 40 {
        let a = slope(bend-root);
        let b = slope(ankle-bend);
        let c = slope(foot-ankle);
        let flex = -sign*(b-a);
        let fold = sign*(c-b);
        leg.upper = length(bend-root);
        leg.lower = length(ankle-bend);
        leg.distal = length(foot-ankle);
        // A dog can stand with the paw extended past a straight wrist.
        let low = if leg.min_ankle < 0 { max(quad::MIN_RATIO,leg.min_ankle/max(0.35,flex)) } else { 0.05 };
        leg.ratio = clamp(fold/max(0.01,flex),low,1.0);
        // A straight leg can't take a step. Bend it a little more.
        if flex >= 0.35 && flex*leg.ratio < leg.max_ankle { break; }
        bend.x -= sign*0.006*root.y;
    }
}

fn fit_animal(out: Fit&, s: Solid&, legs: Legs&, like: Like) -> const u8[:] {
    // Order the feet front to back, then left to right.
    var id: i64[4] = [0,1,2,3];
    for i in 4 { for j in 3 { if legs.paws[id[j]].z < legs.paws[id[j+1]].z { let t = id[j]; id[j] = id[j+1]; id[j+1] = t; } } }
    for k in [0,2] { if legs.paws[id[k]].x < legs.paws[id[k+1]].x { let t = id[k]; id[k] = id[k+1]; id[k+1] = t; } }
    let paw = legs.paws;
    let long = (paw[id[0]].z+paw[id[1]].z-paw[id[2]].z-paw[id[3]].z)*0.5;
    let broad = (paw[id[0]].x-paw[id[1]].x+paw[id[2]].x-paw[id[3]].x)*0.5;
    let middle = (paw[id[0]].x+paw[id[1]].x+paw[id[2]].x+paw[id[3]].x)*0.25;
    if long < broad { return turn_to(90); }
    for k in 2 {
        let skew = abs(paw[id[2*k]].z-paw[id[2*k+1]].z);
        if skew > 0.14*long { return "one foot is ahead of the other. Stand the left and right legs side by side"; }
        if paw[id[2*k]].x < middle || paw[id[2*k+1]].x > middle { return "the legs cross. Stand the left and right legs apart"; }
    }
    let ground = s.lo.y+2*s.cell;
    var belly: f32 = 1e30;
    for k in 4 { belly = min(belly,layer_y(s,legs.first+legs.sizes[id[k]])); }

    // The back between the shoulders and the hips.
    var tops: f32[>..] = [];
    let rear = (paw[id[2]].z+paw[id[3]].z)*0.5;
    for k in 21 {
        let run = trunk_run(s,middle,rear+long*(0.25+0.025*k),ground+0.5*(belly-ground));
        if run.y > 0 { tops.push(run.y-ground); }
    }
    if tops.len < 12 { return "found four legs without a body between them"; }
    stable_sort(tops[..]) { a,b => a < b }
    let back = tops[tops.len/2];
    let h = 0.83*back; // a leg of any family, near enough to search with

    // More of the body lies ahead of the forelegs than behind the hind
    // legs: a neck and a head outweigh a tail.
    let front_z = (paw[id[0]].z+paw[id[1]].z)*0.5;
    var ahead: f32 = 0;
    var behind: f32 = 0;
    var body_cells: f32 = 0;
    for on,i in s.full {
        if on == 0 || s.label[i] >= 0 { continue; }
        let p = point(s,i);
        body_cells += 1;
        if p.z > front_z+0.12*h { ahead += 1; }
        if p.z < rear-0.12*h { behind += 1; }
    }
    if behind > 1.5*ahead { return turn_to(180); }
    if ahead < 0.03*body_cells || ahead < 1.15*behind {
        return "found four legs but no head ahead of them";
    }

    // The ears are the highest point ahead of the shoulders.
    var crown = v(0,-1e30,0);
    var nose: f32 = -1e30;
    for on,i in s.full {
        if on == 0 || s.label[i] >= 0 { continue; }
        let p = point(s,i);
        if p.z > front_z+0.04*h && p.y > crown.y+0.5*s.cell { crown = p; }
        if p.y > ground+0.6*h { nose = max(nose,p.z); }
    }
    var kind = like;
    if kind == Like.Auto { kind = if nose-crown.z < 0.36*h { Like.Cat } else { Like.Dog }; }
    var part = family(kind);
    let fore_y = part.shoulder*back;
    let hind_y = part.hip*back;

    // Trace each front leg down to the pad. A paw that reaches forward
    // here has a lower wrist and a longer footprint than an upright one.
    var extension: f32 = 0;
    if kind == Like.Dog {
        for k in 2 {
            let wrist = leg_slice(legs,s,id[k],ground+0.21*fore_y).z;
            let ball = leg_slice(legs,s,id[k],ground+0.077*fore_y).z;
            extension += 0.5*(ball-wrist)/fore_y;
        }
    }
    // At roughly half as much forward reach as vertical drop the pad
    // is already well ahead of the wrist, even on a broad paw.
    let flat = clamp((extension-0.04)/0.025,0,1);
    part.carpus = mix(part.carpus,0.21,flat);
    part.elbow = mix(part.elbow,0.69,flat);

    // Joints in the side view, as (z, height above the floor).
    var foot: f32[2] = [0,0];
    var width: f32[2] = [0,0];
    var hock = float2_0;
    var carpus = float2_0;
    var column: f32 = 0;
    let sole = 0.077*h;
    for k in 4 {
        let leg = id[k];
        let pastern = leg_slice(legs,s,leg,ground+0.13*back).z;
        let blend: f32 = if k < 2 { mix(0.8,0.29,flat) } else { 0.6 };
        foot[k/2] += 0.5*mix(paw[leg].z,pastern,blend);
        width[k/2] += 0.5*abs(leg_slice(legs,s,leg,ground+0.25*back).x-middle);
        if k < 2 {
            carpus += 0.5*float2 { leg_slice(legs,s,leg,ground+part.carpus*fore_y).z,part.carpus*fore_y };
            column += 0.5*leg_slice(legs,s,leg,ground+part.elbow*fore_y).z;
            continue;
        }
        // The hock is where the hind leg reaches furthest back.
        var best: f32 = 1e30;
        var at = part.hock*hind_y+0.02*h;
        for j in 41 {
            let y = hind_y*(0.24+0.24*j/40.0);
            if ground+y > layer_y(s,legs.first+legs.sizes[leg]-1) { break; }
            let edge = leg_slice(legs,s,leg,ground+y).z0;
            if edge < best-0.01*s.cell { best = edge; at = y; }
        }
        at = clamp(at-0.02*h,(part.hock-0.07)*hind_y,(part.hock+0.07)*hind_y);
        hock += 0.5*float2 { leg_slice(legs,s,leg,ground+at).z,at };
    }

    // The breastbone reaches a little further forward than the shoulder.
    var breast = front_z;
    for z in s.nz {
        let i = cell_at(s,clamp(floor((middle-s.lo.x)/s.cell) as i64,0,s.nx-1),layer(s,ground+0.7*back),z);
        if s.full[i] == 1 { breast = max(breast,point(s,i).z); }
    }
    let shoulder = clamp(breast-part.breast*back,foot[0]-0.045*back,foot[0]+0.085*back);
    let hip = foot[1]+part.hip_ahead*back;

    var shape = if kind == Like.Cat { quad::cat(h) } else if kind == Like.Horse { quad::horse(h) } else { quad::dog(h) };
    shape.fore.sole = if kind == Like.Cat { 0.060*fore_y } else { mix(sole,0.036*fore_y,flat) };
    shape.hind.sole = sole;
    shape.fore.height = fore_y;
    shape.hind.height = hind_y;
    shape.fore.width = max(width[0],0.03*h);
    shape.hind.width = max(width[1],0.03*h);
    shape.length = shoulder-hip;
    shape.origin = v(middle,ground,0.5*(shoulder+hip));
    shape.fore.advance = foot[0]-shoulder;
    shape.hind.advance = foot[1]-hip;
    shape.arch = part.arch*back;
    let elbow = float2 { mix(shoulder-part.elbow_back*back,column-0.03*back,0.35),part.elbow*fore_y };
    links(shape.fore,float2 { shoulder,fore_y },elbow,carpus,float2 { foot[0],shape.fore.sole },1);
    links(shape.hind,float2 { hip,hind_y },float2 { hip+part.knee_ahead*back,part.stifle*hind_y },hock,
          float2 { foot[1],sole },-1);

    let head = float2 { crown.z-part.skull_back*back-shoulder,crown.y-ground-part.skull_down*back-fore_y };
    if head.x < 0.05*h { return "found four legs but no head ahead of them"; }
    shape.neck = v(0,0.28*head.y,part.neck*head.x);
    shape.head = v(0,0.72*head.y,(1-part.neck)*head.x);
    find_tail(shape,out,s,v(middle,ground+hind_y,hip),h);
    out.kind = Kind.Animal;
    out.like = kind;
    out.animal = shape;
    out.floor_at = shape.origin;
    ""
}

// The tail is the part behind the hips that is furthest away when you
// walk there through the body.
fn find_tail(shape: quad::Shape&, out: Fit&, s: const Solid&, hip: float3, h: f32) {
    let base = v(0,0.06,-0.13)*h;
    shape.tail = [base,v(0,0,-0.03)*h,v(0,0,-0.03)*h,v(0,0,-0.03)*h];
    var allow: u8[>..] = [];
    var open: i32[>..] = [];
    var far: i32[>..] = [];
    for on,i in s.full {
        let p = point(s,i);
        let use = on == 1 && s.label[i] < 0 && p.z <= hip.z;
        allow.push(if use { 1 } else { 0 });
        if use && p.z > hip.z-1.5*s.cell && abs(p.y-hip.y) < 0.25*h && abs(p.x-hip.x) < 0.2*h { open.push(i as i32); }
    }
    flood(far,open,s,allow[..]);
    if open.len == 0 { return; }
    let tip: i64 = open[open.len-1];
    var line: float3[>..] = [];
    centreline(line,s,far,open,tip,0.16*h);
    // From the tip inward, up to the base.
    let root = hip+base;
    var near = 0;
    var best: f32 = 1e30;
    for p,i in line { if distance(p,root) < best { best = distance(p,root); near = i; } }
    var along: f32[>..] = [];
    var total: f32 = 0;
    for i in near+1 {
        if i > 0 { total += distance(line[near-i],line[near-i+1]); }
        along.push(total);
    }
    if total < 0.22*h { return; }
    out.has_tail = true;
    var last = root;
    var k = 0;
    for share,j in [0.235,0.50,0.77] {
        while k+1 < along.len && along[k] < share*total { k++; }
        let p = v(hip.x,line[near-k].y,line[near-k].z);
        if distance(p,last) > 0.01*h { shape.tail[j+1] = p-last; last = p; }
    }
}

// Thighs can touch below the place where they end. Between them the body
// is thin there. Go up until it is about as deep as on either side.
fn joined(s: const Solid&, from: f32, middle: f32) -> f32 {
    let at = clamp(floor((middle-s.lo.x)/s.cell) as i64,1,s.nx-2);
    for y in layer(s,from)..layer(s,from+0.3*s.height)+1 {
        var depth = 0;
        var most = 0;
        for x in s.nx {
            var n = 0;
            for z in s.nz { n += s.full[cell_at(s,x,y,z)]; }
            most = max(most,n);
            if x == at { depth = n; }
        }
        if depth*10 >= most*6 { return layer_y(s,y); }
    }
    from
}

fn fit_person(out: Fit&, s: Solid&, legs: Legs&) -> const u8[:] {
    var l: i64 = 0; // body:: keeps the left side on -X
    var r: i64 = 1;
    if legs.paws[0].x > legs.paws[1].x { l = 1; r = 0; }
    let a = legs.paws[l];
    let b = legs.paws[r];
    let ground = s.lo.y+2*s.cell;
    if abs(a.z-b.z) > b.x-a.x { return turn_to(90); }
    if abs(a.z-b.z) > 0.05*s.height { return "one foot is ahead of the other. Stand with both feet side by side"; }
    let crotch = joined(s,layer_y(s,legs.first+min(legs.sizes[l],legs.sizes[r])),0.5*(a.x+b.x))-ground;
    if crotch < 0.12*s.height { return "the legs are too short or too close together to find a knee"; }
    let ankle_y = 0.085*crotch;
    let hip_y = min(1.12*crotch,crotch+0.08*s.height);
    let la = leg_slice(legs,s,l,ground+0.3*crotch);
    let ra = leg_slice(legs,s,r,ground+0.3*crotch);
    let middle = 0.5*(la.x+ra.x);
    let depth = 0.5*(la.z+ra.z);
    let front = 0.5*(a.z1+b.z1)-depth;
    let heel = depth-0.5*(a.z0+b.z0);
    if heel > 1.6*front && heel > 0.05*s.height { return turn_to(180); }

    // Follow each arm from the hand up to where it joins the body.
    var allow: u8[>..] = [];
    var open: i32[>..] = [];
    var far: i32[>..] = [];
    let chest_y = ground+mix(crotch,s.height,0.42);
    for on,i in s.full {
        let use = on == 1 && s.label[i] < 0;
        allow.push(if use { 1 } else { 0 });
        let p = point(s,i);
        if use && abs(p.y-chest_y) < s.cell && abs(p.x-middle) < 0.04*s.height && abs(p.z-depth) < 0.06*s.height {
            open.push(i as i32);
        }
    }
    flood(far,open,s,allow[..]);
    let half = 0.5*(ra.x-la.x);
    // Hands hang outside the thighs.
    let lt = leg_slice(legs,s,l,ground+0.8*crotch);
    let rt = leg_slice(legs,s,r,ground+0.8*crotch);
    let aside = max(max(1.3*half,0.07*s.height),max(middle-lt.x0,rt.x1-middle)+0.01*s.height);
    var shoulder = float3_0;
    var hand = float3_0;
    for side in 2 {
        let sign: f32 = if side == 0 { -1 } else { 1 };
        var tip: i64 = -1;
        for i in open {
            let p = point(s,i);
            if sign*(p.x-middle) < aside || p.y > ground+0.93*s.height { continue; }
            if tip < 0 || far[i] >= far[tip] { tip = i; }
        }
        if tip < 0 { return "found no arms. Hold them away from the body"; }
        // Walk up from the hand in shells. The arm ends where a shell
        // suddenly grows into the body.
        var steps: i32[>..] = [];
        var order: i32[>..] = [];
        order.push(tip as i32);
        flood(steps,order,s,allow[..]);
        let core = far[tip] as i64;
        var line: float3[>..] = [];
        var size: f32[>..] = [];
        line.resize(core+1,float3_0);
        size.resize(core+1,0);
        for i in order {
            if steps[i] > core { break; }
            line[steps[i]] += point(s,i);
            size[steps[i]] += 1;
        }
        for &p,k in line { p /= size[k]; }
        var usual: f32[>..] = [];
        for n in size[core/5..core/2+1] { usual.push(n); }
        sort(usual[..]);
        let arm = usual[usual.len/2];
        var stop = core/4;
        while stop < core && size[stop] < 1.8*arm { stop++; }
        if core < 12 || stop < core*2/5 { return "the arms touch the body. Hold them away from it"; }
        stop -= 2;
        let armpit = line[stop];
        let below = line[stop/2];
        let up = unit(armpit-below);
        out.pits[side] = Pit { armpit,up,point(s,tip) };
        // Carry on along the upper arm to just below the top of the shoulder.
        var p = armpit;
        for step in 60 {
            let run = trunk_run(s,p.x,p.z,p.y);
            if run.y < 0 || run.y-p.y < 0.034*s.height || sign*(p.x-middle) < (0.105-0.02*up.y)*s.height { break; }
            p += up*(0.004*s.height);
        }
        shoulder += 0.5*v(sign*(p.x-middle),p.y-ground,p.z-depth);
        let t = line[0];
        hand += 0.5*v(sign*(t.x-middle),t.y-ground,t.z-depth);
    }

    // The neck is the narrowest place above the shoulders.
    var narrow: f32 = 1e30;
    var width: f32[>..] = [];
    let low = layer(s,ground+shoulder.y+0.02*s.height);
    let high = layer(s,ground+mix(shoulder.y,s.height,0.62));
    var ids: i32[>..] = [];
    for y in low..high+1 {
        let count = islands(ids,s,y);
        var most = Slice {};
        for k in count { let q = slice_of(s,ids,k); if q.area > most.area { most = q; } }
        width.push(most.x1-most.x0);
        narrow = min(narrow,most.x1-most.x0);
    }
    // It ends where the head widens by more than the size of two cells.
    var neck: f32 = -1;
    var inside = false;
    for w,k in width {
        if w <= narrow+0.1*s.cell { inside = true; }
        if inside && w > narrow+2.1*s.cell { break; }
        if inside { neck = layer_y(s,low+k)-ground; }
    }
    if neck < 0 { return "found no neck above the shoulders"; }
    let head_y = neck-0.012*s.height;

    let reach = hand-shoulder;
    let arm = length(float2 { reach.x,reach.y });
    if arm < 0.1*s.height { return "found no arms. Hold them away from the body"; }
    let torso = shoulder.y-hip_y;
    if torso < 0.05*s.height || head_y <= shoulder.y { return "found no chest between the legs and the arms"; }
    let chest = hip_y+0.54*torso;
    out.person = body::Shape {
        pelvis:v(middle,ground+hip_y,depth),chest:v(0,chest-hip_y,0),head:v(0,head_y-chest,0),
        jaw:v(0,0.012,0.036)*s.height,width:half,thigh:0.51*(hip_y-ankle_y),shin:0.49*(hip_y-ankle_y),
        shoulder:v(shoulder.x,shoulder.y-chest,0.25*clamp(reach.z,-0.08*s.height,0.08*s.height)),upper:0.46*arm,forearm:0.37*arm,
        arm_spread:clamp(trig::atan2(reach.x,-reach.y),0.0,1.57),has_jaw:false,has_tail:false,
    };
    out.kind = Kind.Person;
    out.floor_at = v(middle,ground,depth);
    out.toe = max(front,0.02*s.height);
    out.heel = max(heel,0.01*s.height);
    ""
}
