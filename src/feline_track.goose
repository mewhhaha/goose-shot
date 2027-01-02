// Legs that bend as a real cat's do. Each bone's angle comes from a
// measured or photographed cat, over one stride of that leg from the
// moment its paw lands. Only the paw on the ground is corrected, so it
// stays on its print.
namespace feline;
import .feline;

// Degrees from straight down, forwards positive, spaced evenly around the
// stride. The last bone ends at the joint above the toes.
// Seven to ten walking cats. See docs/feline.md.
const WALK_FORE: f32[10][3] = [[-16,-30,-43,-53,-61,-65,-66,-79,-55,-23],
                               [52,41,28,15,0,-16,-27,6,49,61],
                               [45,43,33,22,11,-2,-24,-41,6,41]];
const WALK_HIND: f32[10][3] = [[49,43,33,22,10,-1,-4,9,31,47],
                               [-20,-30,-43,-53,-62,-67,-75,-84,-70,-37],
                               [44,39,30,18,4,-10,-24,-16,16,40]];

// A running cat, traced from Muybridge's plate 720, photos 8 to 21. The
// two forelegs are averaged where both show.
const RUN_FORE: f32[14][3] = [[-27,-38,-48,-56,-64,-71,-60,-42,-27,-18,-13,-9,-11,-18],
                              [50,39,24,-4,-32,-6,48,84,98,105,103,90,76,62],
                              [58,56,56,50,26,-22,-45,-42,-30,-18,-4,28,56,63]];
const RUN_HIND: f32[14][3] = [[42,35,24,6,-18,-37,-41,-31,-19,-6,12,28,40,46],
                              [-36,-52,-70,-86,-84,-70,-70,-77,-82,-94,-102,-86,-56,-34],
                              [74,71,61,32,-4,-44,-62,-54,-42,-32,-12,20,56,77]];

// Turn of the shoulder blade in the same walking cats.
const BLADE: f32[10] = [39,33,25,19,14,7,4,11,24,35];

// Values spaced evenly around one stride, any number of them, as a table.
const TICKS: i64 = 40;

fn even(values: const f32[:]) -> f32[TICKS] {
    var out: f32[TICKS] = [0;TICKS];
    for &x,i in out { x = wave(values,(i as f32)/TICKS); }
    out
}

// What the bones of one stride do. Fill it from your own measurements,
// or trace a film of an animal with ./goose-shot footage.
struct Bones {
    fore: f32[TICKS][3], hind: f32[TICKS][3], // degrees from straight down, upper, middle and lower bone
    down: float2, // share of the tables spent on the ground, fore and hind
    roll: float2 = float2 { 0.10,0.10 }, // lean of the last bone at which the toes peel off, fore and hind, radians
    fold: float2 = float2_0, // extra bend of elbows and stifles for other proportions, radians
    lean: f32 = 0, // turns the upper arm forwards, and the forearm most of the way, radians
    placed: bool = false, // lean until the forepaws stand this far
    ahead: f32 = 0, // in front of the shoulder on average, over its leg's length
    blade: f32 = 1, // glide of the shoulder blades, against a cat's
    back: bool = false, // take the trunk from the next three tables, which start at the first hind touchdown
    bow: f32[TICKS] = [0;TICKS], // half the bend of the back in degrees
    hips: f32[TICKS] = [0;TICKS], shoulders: f32[TICKS] = [0;TICKS], // height of each girdle
    curl: f32 = 0, // drop of slack toes under an upright last bone in the air, radians. 0 holds them up
    rise: float2[2] = [float2 { 0,1 };2], // offset and scale that turn hips and shoulders into metres
}

// How far that carries the shoulder along the ribs, over shoulder height.
fn blade_slide(w: const Walk&, phase: f32) -> f32 {
    let own = phase-floor(phase);
    let beat = if own < w.duty.x { own*0.6/w.duty.x } else { 0.6+(own-w.duty.x)*0.4/(1-w.duty.x) };
    w.bones.blade*0.29*trig::sin(sample(BLADE[..],beat)-0.366)
}

fn sample(t: const f32[:], phase: f32) -> f32 { 0.01745329*wave(t,phase) }

// The foot joint against the shoulder or hip, as (0, y, z), for bones of
// this length.
fn swing_of(leg: const quad::Leg&, a: float3) -> float3 {
    v(0,-leg.upper*trig::cos(a.x)-leg.lower*trig::cos(a.y)-leg.distal*trig::cos(a.z),
      leg.upper*trig::sin(a.x)+leg.lower*trig::sin(a.y)+leg.distal*trig::sin(a.z))
}

// A place and speed to another place and speed, as u goes from 0 to 1.
fn glide_to(a: f32, da: f32, b: f32, db: f32, u: f32) -> f32 {
    let w = 1-u;
    a*w*w*(1+2*u)+da*u*w*w+b*u*u*(3-2*u)-db*u*u*w
}

// On a rounded paw the contact moves from the ball to the tip as the
// foot turns. At each quarter radian store how far the joint has rolled
// forward and how high it must be to keep the lowest point on the floor.
const ROLL_STEP: f32 = 0.25;
struct PawRoll { points: float2[9] = [float2_0;9] }

// Forward distance is the integral of the height as the joint turns
// about a fixed corner. tan(angle/2) is stable even for tiny steps.
fn roll_distance(a: f32, b: f32, angle: f32) -> f32 {
    (a+b)*trig::sin(angle)/(1+trig::cos(angle))
}

fn paw_rolls(shape: const quad::Shape&, skin: const rig::BindVertex[:]) -> PawRoll[4] {
    var rolls = [PawRoll {};4];
    let ids = quad::Ids {};
    var directions: float2[9] = [float2_0;9];
    for &d,k in directions {
        let a: f32 = ROLL_STEP*k;
        d = float2 { trig::sin(a),-trig::cos(a) };
    }
    for limb,i in ids.legs {
        let foot = quad::neutral(shape,i);
        for vertex in skin {
            let p = vertex.position-foot;
            if p.z <= 0 || p.y > 0.16*shape.fore.height { continue; }
            for link in vertex.weights.links {
                if link.joint != limb.foot || link.weight < 0.5 { continue; }
                for d,k in directions {
                    let y = p.z*d.x+p.y*d.y;
                    rolls[i].points[k].y = max(rolls[i].points[k].y,y);
                }
            }
        }
        if rolls[i].points[0].y <= 0 { continue; }
        rolls[i].points[0].y = foot.y-shape.origin.y;
        for k in 1..directions.len {
            let last = rolls[i].points[k-1];
            rolls[i].points[k].x = last.x+roll_distance(last.y,rolls[i].points[k].y,ROLL_STEP);
        }
    }
    rolls
}

fn rolled(sole: f32, toe: f32, pitch: f32, roll: PawRoll = PawRoll {}) -> float2 {
    // A hand-authored foot without a measured outline pivots about
    // the end of its flat sole.
    if roll.points[0].y <= 0 || pitch <= 0 || pitch > 2 {
        let r = rotate(quad::pitch(pitch),v(0,sole,-toe));
        return float2 { r.z+toe,r.y };
    }
    let k = min(roll.points.len-2,floor(pitch/ROLL_STEP) as i64);
    let a = roll.points[k];
    let b = roll.points[k+1];
    let x: f32 = pitch-ROLL_STEP*k;
    // The lines tangent to the paw at these two angles meet outside
    // the skin. Roll about that corner, including its forward travel.
    let y = (a.y*trig::sin(ROLL_STEP-x)+b.y*trig::sin(x))/trig::sin(ROLL_STEP);
    float2 { a.x+roll_distance(a.y,y,x),y }
}

// Steps of a walk, a trot or a run. Touchdowns count from the first hind
// paw. Everything can be changed before stroll().
struct Walk {
    stride: f32, period: f32, // metres, seconds
    duty: float2 = float2 { 0.64,0.62 }, // share of the stride on the ground, fore and hind
    phases: f32[4] = [0.20,0.70,0,0.5], // touchdowns, ForeL ForeR HindL HindR
    sink: float2 = float2_0, // shoulders and hips below their standing height
    track: float2 = float2 { 0.62,0.60 }, // paws' distance from the middle, against standing
    toes: float2 = float2_0, // foot joint to the edge a paw rolls over
    dip: f32 = 0.42, // how much a leg gives between landing and push-off
    bones: Bones,
    supple: f32 = 1, // sway and twist of the trunk, against a cat's
    head: f32 = 0.60, // how steeply the neck rises, 0 level and 1 upright
    tail: f32[4] = [0.30,0.02,0.05,0.75], // rise of each tail link over the line of the back, radians
    stiff: f32 = 158, // degrees an elbow or stifle may open before the steps get shorter
    natural: f32 = 0, // stride the bones would make, 0 to leave them be. A shorter one swings the legs less
    middle: float2 = float2_0, // where a foot swings about, ahead of the shoulder and the hip
    paws: PawRoll[4] = [PawRoll {};4],
}

// Angles of the three bones and the paw's pitch, at a phase of the leg's
// own stride. Longer or shorter support stretches the same motion.
struct Bend { bones: float3, pitch: f32 }

fn bend_at(w: const Walk&, fore: bool, phase: f32) -> Bend {
    let duty = if fore { w.duty.x } else { w.duty.y };
    let down = if fore { w.bones.down.x } else { w.bones.down.y };
    let own = phase-floor(phase);
    // The tables keep their own share of support. Run through them faster
    // or slower without a jolt where the paw lands and leaves.
    let rate = min(0.5*(down/duty+(1-down)/(1-duty)),2.5*min(down/duty,(1-down)/(1-duty)));
    let beat = if own < duty { glide_to(0,rate*duty,down,rate*duty,own/duty) }
               else { glide_to(down,rate*(1-duty),1,rate*(1-duty),(own-duty)/(1-duty)) };
    let t = if fore { w.bones.fore } else { w.bones.hind };
    var a = v(sample(t[0][..],beat),sample(t[1][..],beat),sample(t[2][..],beat));
    // An elbow folds backwards and a stifle forwards.
    let fold = if fore { -w.bones.fold.x } else { w.bones.fold.y };
    let lean = if fore { w.bones.lean } else { 0.0 };
    a.x += fold+lean;
    a.y += 0.7*lean-fold;
    var pitch = toes_up((if fore { w.bones.roll.x } else { w.bones.roll.y })-a.z);
    if w.bones.curl > 0 && own > duty {
        // Toes that carry nothing go slack and trail the last bone. They
        // level out again just before they land.
        let u = (own-duty)/(1-duty);
        let slack = soft(u/0.30)*(1-soft((u-0.72)/0.24));
        pitch = lerp(pitch,max(pitch,min(w.bones.curl-a.z,1.65)),slack);
    }
    Bend { a,pitch }
}

// The toes trail the last bone. They lie flat until it passes upright.
fn toes_up(x: f32) -> f32 {
    min(2.0,if x <= -0.4 { 0.0 } else if x >= 0.4 { x } else { (x+0.4)*(x+0.4)/1.6 })
}

fn leg_of(shape: const quad::Shape&, i: i64) -> quad::Leg { if i < 2 { shape.fore } else { shape.hind } }

// What the tables leave to correct for one leg: where its prints fall and
// how far the paw is off when it leaves and when it lands.
struct Mark { print: f32 = 0, off: float3 = float3_0, off_rate: float3 = float3_0, on: float3 = float3_0, on_rate: float3 = float3_0 }

// The foot joint on the ground, for a print at z.
fn grounded(shape: const quad::Shape&, w: const Walk&, i: i64, pitch: f32, print: f32) -> float3 {
    let r = rolled(leg_of(shape,i).sole,if i < 2 { w.toes.x } else { w.toes.y },pitch,w.paws[i]);
    v(0,shape.origin.y+r.y,print+r.x)
}
