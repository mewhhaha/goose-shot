// Jump up onto a shelf. The spring in the hind legs sets the speed, and
// from the last push to the first paw on the shelf only gravity acts.
namespace feline;
import .feline_moves;

struct Leap {
    shelf: f32, // height of the shelf over the floor, metres
    gap: f32 = 0, // from the standing shoulders to its edge, 0 for the best distance
    look: f32 = 0.75, // seconds of taking aim before the crouch is deepest
    lean: f32 = 0.30, // forward tilt of the launch, radians from vertical
    paws: PawRoll[4] = [PawRoll {};4],
}

// The course of one leap, for a film to time its sounds and camera by.
struct Flight {
    message: const u8[:] = "",
    edge: float3 = float3_0, // the front edge of the shelf, on its top
    start: f32 = 0, // the forepaws leave the floor
    off: f32 = 0, // the hind paws leave the floor
    fore: f32 = 0, hind: f32 = 0, // paws land on the shelf
    done: f32 = 0,
    speed: float3 = float3_0, // of the body as it leaves the floor
    top: f32 = 0, // highest point of the body's centre
    peak: f32 = 0, // greatest push into the ground, in body weights
}

// A smooth curve through (second, value) pairs that never overshoots.
fn keyed(keys: const float2[:], t: f32) -> f32 {
    let last = keys.len-1;
    if t <= keys[0].x { return keys[0].y; }
    if t >= keys[last].x { return keys[last].y; }
    var i = 0;
    while keys[i+1].x < t { i++; }
    let span = keys[i+1].x-keys[i].x;
    let rise = (keys[i+1].y-keys[i].y)/span;
    var a: f32 = 0;
    var b: f32 = 0;
    if i > 0 { a = even_slope(keys,i); }
    if i+1 < last { b = even_slope(keys,i+1); }
    let u = (t-keys[i].x)/span;
    let w = 1-u;
    keys[i].y+span*(u*u*(3-2*u)*rise+u*w*(w*a-u*b))
}

fn even_slope(keys: const float2[:], i: i64) -> f32 {
    let p = (keys[i].y-keys[i-1].y)/(keys[i].x-keys[i-1].x);
    let q = (keys[i+1].y-keys[i].y)/(keys[i+1].x-keys[i].x);
    if p*q <= 0 { 0 } else { 2*p*q/(p+q) }
}

// Motion with a known place, speed and acceleration at both ends.
struct Arc { p: float3, u: float3, a: float3, q: float3, w: float3, b: float3, from: f32, span: f32,
             hump: f32 = 0 } // extra height halfway, metres

fn arc_at(c: const Arc&, time: f32) -> float3, float3 {
    let t = clamp((time-c.from)/c.span,0.0,1.0);
    let s = c.span;
    let d = c.q-c.p-c.u*s-c.a*(0.5*s*s);
    let e = (c.w-c.u-c.a*s)*s;
    let f = (c.b-c.a)*(s*s);
    let k3 = d*10-e*4+f*0.5;
    let k4 = d*-15+e*7-f;
    let k5 = d*6-e*3+f*0.5;
    let place = c.p+c.u*(s*t)+c.a*(0.5*s*s*t*t)+(k3+(k4+k5*t)*t)*(t*t*t);
    let pull = c.a+(k3*6+(k4*12+k5*(20*t))*t)*(t/(s*s));
    let w = 1-t;
    let hump = c.hump*64*t*t*t*w*w*w;
    let push = c.hump*384*t*w*(w*w-3*t*w+t*t)/(s*s);
    return place+v(0,hump,0),pull+v(0,push,0);
}

struct Plan {
    flight: Flight,
    ready: Arc, drive: Arc, catch: Arc, rise: Arc,
    pitch: float2[..12] = [], bow: float2[..12] = [],
    feet: float2, // z of the standing fore and hind paws
    fore_to: float2, hind_to: float2, // z of the landing paws, left and right
    fore_last: float2, // z of the forepaws after they step on
    held: float3, // from the shoulder to the forepaws as they let go
    drawn: float3, // and how fast that changes, metres a second
    paws: PawRoll[4] = [PawRoll {};4],
}

// From the middle of the back to the hips, for a pitch and a bow.
fn hips_from(shape: const quad::Shape&, pitch: f32, bow: f32) -> float3 {
    let line = back_line(shape,bow);
    rotate(quad::pitch(pitch),v(0,-0.5*line.y,-0.5*line.x))
}

const GRAVITY: float3 = float3 { 0,-9.81,0 };

// Pitch of the trunk from the crouch to take-off.
const OFF_PITCH: f32 = -1.00;
fn rearing(from: f32, span: f32, lift: f32) -> float2[4] {
    [float2 { from,-0.13 },float2 { from+lift*span,-0.72 },float2 { from+0.80*span,-1.10 },float2 { from+span,OFF_PITCH }]
}

fn aim_leap(out: Plan&, shape: const quad::Shape&, leap: const Leap&) -> const u8[:] {
    let h = shape.fore.height;
    if !(leap.shelf >= 0.8*h && leap.shelf <= 4.2*h) { return "a cat jumps onto shelves between 0.8 and 4.2 times its shoulder height"; }
    if !(leap.look >= 0.4 && leap.look <= 10) ||
       !(leap.lean >= 0.1 && leap.lean <= 0.8) || !(leap.gap >= 0) { return "invalid timing or direction for a leap"; }
    let o = shape.origin;
    let half = 0.5*shape.length;
    let leg = shape.hind.upper+shape.hind.lower+shape.hind.distal;
    out.feet = float2 { o.z+half+shape.fore.advance,o.z-half+shape.hind.advance };

    // Standing, crouched and stretched out at take-off.
    let stand = o+v(0,0.5*(shape.fore.height+shape.hind.height),0);
    let deep = v(o.x,o.y+0.68*h,o.z-0.10*h);
    let t1 = leap.look;
    let toe = v(o.x,o.y,out.feet.y+0.085*h);
    // On the highest leaps, keep a little flexion in the stifle until
    // release. Driving it straight while the hips rise snaps the knee.
    let high = soft((leap.shelf/h-2.6)/1.1);
    let reach = leg+0.075*h;
    let hips = toe+v(0,trig::cos(leap.lean),trig::sin(leap.lean))*((0.94-0.03*high)*reach);
    let away = hips-hips_from(shape,OFF_PITCH,-0.13);

    // Speed to carry the body just over the shelf.
    let edge_y = o.y+leap.shelf;
    let over = edge_y+0.77*h-away.y;
    // Onto a low shelf the cat still hops, and comes down on it.
    let vy = max(sqrt(2*9.81*max(0.0,over)),9.81*0.14*sqrt(h/0.24));
    let top = away.y+vy*vy/(2*9.81);
    let drop = sqrt(max(0.0,vy*vy-2*9.81*over))/9.81;
    let fore_air = vy/9.81+drop-0.035*sqrt(h/0.24)*(1-soft(drop/0.08));
    let vz = if leap.gap > 0 {
        (o.z+half+leap.gap-0.26*h-away.z)/fore_air
    } else { 0.36*vy };
    if !(vz >= 0.12*vy && vz <= 1.4*vy) { return "the shelf is too close or too far away for this leap"; }
    let speed = v(0,vy,vz);
    let edge_z = away.z+vz*fore_air+0.26*h;

    // The legs push over the way they have from the crouch. Find the push
    // that asks the least of them, that never pulls on the ground and
    // that keeps the hips off it while the front rears up.
    var least: f32 = 1e30;
    var span: f32 = 0.25;
    var hump: f32 = 0;
    // A high leap has a short drive. Let the hips start rising before
    // tipping the chest up, or the crouch forces a second, sharper push.
    let lift = 0.42+0.10*high;
    let pitch = rearing(0,1,lift);
    for k in 36 { for j in 16 {
        let trial = Arc { deep,float3_0,float3_0,away,speed,GRAVITY,0,0.09+0.006*k,0.03*h*j };
        var most: f32 = 0;
        for n in 1..32 {
            let x: f32 = n/32.0;
            let q,pull = arc_at(trial,trial.span*x);
            let low = q.y+hips_from(shape,keyed(pitch[..],x),0.05).y-o.y;
            most = max(most,1+pull.y/9.81);
            if 1+pull.y/9.81 < -0.01 || low < 0.50*h { most = 1e20; }
        }
        if most < least { least = most; span = trial.span; hump = trial.hump; }
    } }
    if least > 1e10 { return "this body can't push off for such a leap"; }
    let t3 = t1+span;
    let t4 = t3+fore_air;
    out.flight = Flight { "",v(o.x,edge_y,edge_z),t1+0.14*span,t3,t4,t4+0.16*sqrt(h/0.24),0,speed,top };
    let t5 = out.flight.hind;
    out.ready = Arc { stand,float3_0,float3_0,deep,float3_0,float3_0,0.25*t1,0.62*t1 };
    out.drive = Arc { deep,float3_0,float3_0,away,speed,GRAVITY,t1,span,hump };
    let at4 = away+speed*fore_air+GRAVITY*(0.5*fore_air*fore_air);
    let v4 = speed+GRAVITY*fore_air;
    out.fore_to = float2 { edge_z+0.68*h,edge_z+0.57*h };
    out.hind_to = float2 { edge_z+0.13*h,edge_z+0.21*h };
    // Rise out of the landing crouch before stepping with the forepaws.
    let settled = v(o.x,edge_y+0.82*h,edge_z+0.12*h-shape.hind.advance+half);
    let calm = v(o.x,edge_y+0.5*(shape.fore.height+shape.hind.height),settled.z+0.05*h);
    out.catch = Arc { at4,v4,GRAVITY,settled,v(0,0,0.05),v(0,1.5,0),t4,0.40 };
    out.rise = Arc { settled,v(0,0,0.05),v(0,1.5,0),calm,float3_0,float3_0,t4+0.40,0.62 };
    let fore_z = calm.z+half+shape.fore.advance;
    out.fore_last = float2 { fore_z,fore_z };
    out.flight.done = t4+1.35;
    let tip = rearing(t1,span,lift);
    out.pitch = [float2 { 0,0 },float2 { 0.25*t1,0 },float2 { 0.87*t1,-0.08 },float2 { t1,-0.13 },
                 tip[1],tip[2],tip[3],float2 { t4,-0.30 },
                 float2 { t5,-0.04 },float2 { t4+0.36,0.07 },float2 { t4+0.95,0 }];
    out.bow = [float2 { 0,0 },float2 { 0.25*t1,0 },float2 { 0.87*t1,0.24 },float2 { t1,0.26 },
               float2 { t1+0.5*span,0.14 },float2 { t3,-0.13 },float2 { t3+0.07,-0.12 },float2 { t4+0.03,0.22 },
               float2 { t5,0.30 },float2 { t4+0.40,0.20 },float2 { t4+1.0,0 }];
    ""
}

fn body_at(p: const Plan&, shape: const quad::Shape&, t: f32) -> float3, float3 {
    let f = p.flight;
    if t < p.ready.from { return p.ready.p,float3_0; }
    if t < p.drive.from { return arc_at(p.ready,t); }
    if t < f.off { return arc_at(p.drive,t); }
    if t < f.fore {
        let s = t-f.off;
        return p.drive.q+f.speed*s+GRAVITY*(0.5*s*s),GRAVITY;
    }
    if t < p.rise.from { return arc_at(p.catch,t); }
    return arc_at(p.rise,t);
}

// The right forepaw lands this much after the left.
const LEAD: f32 = 0.016;

// A leg in the air folds and reaches as in a run, turned with the trunk.
// It returns the foot joint and the lean of the bone above it.
struct Tuck { at: float3, tilt: f32, pitch: f32 }

fn tuck(actor: const rig::Skeleton&, shape: const quad::Shape&, i: i64, pitch: f32, beat: f32) -> Tuck {
    let fore = i < 2;
    let t = if fore { RUN_FORE } else { RUN_HIND };
    let bones = v(sample(t[0][..],beat),sample(t[1][..],beat),sample(t[2][..],beat))-float3_1*(0.75*pitch);
    let leg = leg_of(shape,i);
    Tuck { place_of(actor,quad::Ids {}.legs[i].root)+swing_of(leg,bones),-bones.z,toes_up(0.7-bones.z) }
}

// A foreleg lets go at the speed its shoulder leaves the paw behind, and
// folds from there. `u` runs from 0 to 1 over `span` seconds.
fn folding(p: const Plan&, free: float3, u: f32, span: f32) -> float3 {
    let w = 1-u;
    p.held*(w*w*(1+2*u))+p.drawn*(span*u*w*w)+free*(u*u*(3-2*u))
}

// Give up the excess smoothly. A small overreach loses almost nothing.
// A large one keeps at most the available slack.
fn soft_excess(excess: f32, slack: f32) -> f32 {
    if excess <= 0 { return 0; }
    excess*excess/(excess+slack)
}

fn leaping(actor: rig::Skeleton&, shape: const quad::Shape&, p: const Plan&, t: f32) -> Stance {
    let f = p.flight;
    let h = shape.fore.height;
    var s = Stance {};
    let centre,pull = body_at(p,shape,t);
    var b = Trunk { centre };
    b.pitch = keyed(p.pitch[..],t);
    b.bow = keyed(p.bow[..],t);
    let t1 = p.drive.from;
    let t2 = t1+0.45*p.drive.span; // reared up, on the hind legs alone
    let t5 = f.hind;
    // Taking aim, the haunches rock from side to side.
    let rock = soft((t-0.45*t1)/(0.2*t1))*soft((t1-t)/(0.12*t1));
    let sway = trig::sin(6.2831853*3.6*(t-0.45*t1));
    b.roll = 0.06*rock*sway;
    b.twist = -0.09*rock*sway;
    b.bend = 0.05*rock*sway;
    b.centre.x += 0.045*h*rock*sway;
    b.neck = keyed([float2 { 0,0.80 },float2 { 0.35*t1,1.02 },float2 { 0.87*t1,0.62 },float2 { t1,0.70 },
                    float2 { t2+0.05,1.25 },float2 { f.off+0.05,1.15 },float2 { f.fore,0.45 },float2 { t5+0.05,0.25 },
                    float2 { f.fore+0.95,0.80 }],t);
    b.gaze = keyed([float2 { 0,0.05 },float2 { 0.28*t1,-0.52 },float2 { 0.87*t1,-0.62 },float2 { t2,-0.80 },
                    float2 { f.off,-0.55 },float2 { f.fore,0.18 },float2 { t5+0.1,0.22 },float2 { f.fore+0.95,0.02 }],t);
    let air = soft((t-t2)/0.10)*soft((t5+0.05-t)/0.12);
    let low = soft((t-0.2*t1)/(0.4*t1))*(1-soft((t-t5)/0.6));
    let twitch = trig::sin(6.2831853*2.6*t)*low*(1-air);
    // The tail counters the rearing trunk, then streams out behind it.
    let level = -0.75*b.pitch;
    b.tail = [mix(mix(0.30,-0.35,low),0.35,air)+level,mix(mix(0.02,-0.45,low),0.15,air)+level,
              mix(mix(0.05,-0.10,low),0.10,air)+level,mix(mix(0.75,0.35,low)+0.45*twitch,0.25,air)+level];
    // Shoulder blades reach with the forelegs and rise over a deep crouch.
    let stretch = soft((t-t2)/0.12)*soft((f.fore+0.10-t)/0.12);
    let bear = soft((t-f.fore)/0.05)*soft((f.fore+0.5-t)/0.3);
    for &g in b.glide { g = v(0,h*(0.03*low+0.07*bear-0.02*stretch),h*0.10*stretch); }
    s.trunk = b;
    carry(actor,shape,b);

    let load = max(0.0,1+pull.y/9.81);
    let off_front = f.start;
    for &paw,i in s.paws {
        let fore = i < 2;
        let k = i%2;
        let side: f32 = if k == 0 { 1 } else { -1 };
        let leg = if fore { shape.fore } else { shape.hind };
        let floor_y = shape.origin.y+leg.sole;
        let shelf_y = f.edge.y+leg.sole;
        let x = shape.origin.x+side*leg.width*0.85;
        if fore {
            let from = v(x,floor_y,p.feet.x);
            let lead = LEAD*k;
            let to = v(x,shelf_y,if k == 0 { p.fore_to.x } else { p.fore_to.y });
            let begin = off_front;
            let touch = f.fore+lead;
            paw.splay = 0.10;
            if t < begin {
                paw.at = from;
                paw.tilt = mix(-0.18,-0.42,soft(t/t1));
                paw.planted = true;
                continue;
            }
            if t >= touch {
                // Two quick steps bring the paws under the shoulders.
                let step = f.fore+(if k == 0 { 0.36 } else { 0.18 });
                let u = clamp((t-step)/(0.24*sqrt(h/0.24)),0.0,1.0);
                let last = v(x,shelf_y,if k == 0 { p.fore_last.x } else { p.fore_last.y });
                paw.at = lerp(to,last,softer(u))+v(0,0.10*h*4*u*(1-u)*soft(4*u*(1-u)),0);
                paw.pitch = 0.8*soft(u/0.5)*soft((1-u)/0.5);
                paw.tilt = -0.42+0.22*soft((t-touch)/0.3)+0.9*soft(u/0.5)*soft((1-u)/0.5);
                paw.planted = u <= 0 || u >= 1;
                continue;
            }
            // Fold against the breast, then reach out for the shelf.
            let way = (t-begin)/(touch-begin);
            let free = tuck(actor,shape,i,b.pitch,0.38+0.57*soft(way));
            let span = 0.14+lead;
            let leave = clamp((t-begin)/span,0.0,1.0);
            let arrive = softer((t-touch+0.20)/0.20);
            let root = place_of(actor,quad::Ids {}.legs[i].root);
            let tucked = (root+folding(p,free.at-root,leave,span))*v(0,1,1)+v(x,0,0);
            paw.at = lerp(tucked,to,arrive);
            // Open the elbow through the last four film frames. On a
            // low hop the body is still falling, so limit the reach to
            // just short of a straight arm even as the tuck releases.
            let line = paw.at-root;
            let arm = length(line);
            let full = leg.upper+leg.lower+leg.distal;
            let folded = soft_excess(arm-0.84*full,0.06*full)*soft((touch-t)/0.065);
            let limit = soft_excess(arm-folded-0.92*full,0.07*full);
            if arm > 0 { paw.at = paw.at-line*((folded+limit)/arm); }
            let fold = softer(leave)*(1-arrive);
            paw.pitch = free.pitch*softer((t-begin)/0.20)*(1-softer((t-touch+0.24)/0.21));
            paw.tilt = mix(-0.42,free.tilt,fold);
            continue;
        }
        let lead: f32 = if k == 0 { 0 } else { 0.030 };
        let from = v(x,floor_y,p.feet.y);
        let touch = f.hind+lead;
        let to = v(x,shelf_y,if k == 0 { p.hind_to.x } else { p.hind_to.y });
        paw.splay = 0.22;
        if t < f.off {
            // Up onto the toes as the leg straightens.
            let roll = 1.10*softer((t-t2+0.02)/(f.off-t2+0.02));
            let swung = rolled(leg.sole,0.085*h,roll,p.paws[i]);
            paw.at = v(x,shape.origin.y+swung.y,from.z+swung.x);
            paw.pitch = roll;
            paw.tilt = keyed([float2 { 0,-0.17 },float2 { 0.2*t1,-0.17 },float2 { 0.87*t1,-0.55 },float2 { t2,-0.42 },float2 { f.off,0.25 }],t);
            paw.planted = roll < 1e-4;
            paw.force = 0.5*load*soft((t-0.3*t1)/(0.5*t1));
            continue;
        }
        if t >= touch {
            paw.at = to;
            paw.tilt = keyed([float2 { touch,-0.75 },float2 { f.fore+0.40,-0.75 },float2 { f.fore+1.0,-0.17 }],t);
            paw.planted = true;
            continue;
        }

        // Trail behind, then come up under the belly and forwards.
        let way = (t-f.off)/(touch-f.off);
        let free = tuck(actor,shape,i,b.pitch,0.42+0.50*soft(way));
        let swung = rolled(leg.sole,0.085*h,1.10,p.paws[i]);
        let left = v(x,shape.origin.y+swung.y,from.z+swung.x)+f.speed*(0.85*(t-f.off));
        let go = softer((t-f.off)/0.13);
        let land = softer((t-touch+0.20)/0.20);
        paw.at = lerp(lerp(left,free.at*v(0,1,1)+v(x,0,0),go),to,land);
        // Lift before the toes reach the edge. A late correction snaps the stifle.
        let over = soft((paw.at.z+0.12*h-f.edge.z+0.40*h)/(0.40*h));
        let short = shelf_y+0.05*h*soft((touch-t)/0.10)-paw.at.y+0.03*h;
        paw.at.y += over*soft_excess(short,0.03*h)*soft((touch-t)/0.03);
        paw.pitch = mix(mix(1.10,free.pitch,go),0,land);
        paw.tilt = mix(mix(0.25,free.tilt,go),-0.75,land);
    }
    // The paws on the ground share the push.
    var feet = 0;
    for paw in s.paws { if paw.planted || (t < f.off && t > off_front && paw.pitch > 0 && paw.force > 0) { feet += 1; } }
    for &paw,i in s.paws {
        if t >= off_front && t < f.off { if i < 2 { paw.force = 0; } else { paw.force = 0.5*load; } }
        else if paw.planted && feet > 0 { paw.force = load/feet; }
        else { paw.force = 0; }
    }
    s
}

// From the shoulder to a forepaw standing on the floor.
fn held_at(actor: rig::Skeleton&, shape: const quad::Shape&, p: const Plan&, t: f32) -> float3 {
    let s = leaping(actor,shape,p,t);
    s.paws[0].at-actor.joints[quad::Ids {}.legs[0].root].world.translation
}

// Work out a leap onto a shelf from a standing start.
fn spring(out: Take&, actor: rig::Skeleton&, shape: const quad::Shape&, leap: Leap) -> Flight {
    if actor.joints.len != 25+FLESH || !quad::matches(actor,shape) { return Flight { "expected a cat with flesh, call feline::build" }; }
    clear(out,false);
    rig::reset(actor);
    let list = flesh(shape,actor);
    let still = shape.origin;
    var plan = Plan { flight:Flight {},ready:NOTHING,drive:NOTHING,catch:NOTHING,rise:NOTHING,
                      feet:float2_0,fore_to:float2_0,hind_to:float2_0,fore_last:float2_0,held:float3_0,drawn:float3_0 };
    plan.paws = leap.paws;
    let issue = aim_leap(plan,shape,leap);
    if issue != "" { return Flight { issue }; }
    // The forepaws push the front up until the forelegs run out of length.
    let rise = plan.drive.from;
    plan.flight.start = rise+0.5*plan.drive.span-0.008;
    for k in 60 {
        let t = rise+0.5*plan.drive.span*k/60;
        let s = leaping(actor,shape,plan,t);
        let miss = stand(actor,shape,s);
        if k > 0 && (miss > 0.0005*shape.fore.height || max(angles(actor,0).y,angles(actor,1).y) > 108) { plan.flight.start = t-0.008; break; }
    }
    let last = plan.flight.start-0.0005;
    plan.held = held_at(actor,shape,plan,last);
    plan.drawn = (plan.held-held_at(actor,shape,plan,last-0.004))/0.004;
    out.rate = 240;
    var soft = Soft {};
    soft.vitals.breath = 0.1;
    let warm = 120;
    let total = floor(plan.flight.done*240+0.5) as i64;
    for k in total+warm+1 {
        let t = max(0.0,(k-warm)/240.0) as f32;
        let s = leaping(actor,shape,plan,t);
        let miss = stand(actor,shape,s);
        var force: f32[4] = [0;4];
        var sum: f32 = 0;
        for p,i in s.paws { force[i] = p.force; sum += p.force; }
        live(soft.vitals,clamp(0.5*(sum-1),0.0,1.0)+(if t > plan.flight.off { 0.35 } else { 0.05 }),1.0/240);
        settle(soft,actor,shape,list,force,1.0/240);
        if k < warm { continue; }
        plan.flight.peak = max(plan.flight.peak,sum);
        out.miss = max(out.miss,miss);
        record(out,actor,s,soft);
    }
    out.travel = float3_0;
    rig::reset(actor);
    plan.flight
}

const NOTHING: Arc = Arc { float3_0,float3_0,float3_0,float3_0,float3_0,float3_0,0,1 };
