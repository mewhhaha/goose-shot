// Steps of a dog. Every table is the mean of six walking, trotting and
// galloping retrievers, computed from the markers that Catavitello,
// Ivanenko and Lacquaniti published in 2015 (CC BY 4.0). See docs/gaits.md.
namespace canine;
import .feline_moves;
import .feline_track;

// Degrees from straight down, forwards positive, spaced evenly around the
// stride from the moment the paw lands: upper, middle and lower bone. The
// last bone of a foreleg is worked out from the wrist and the toe tip.
const WALK_FORE: f32[20][3] = [[-2,-10,-18,-24,-28,-33,-37,-39,-42,-46,-48,-51,-54,-56,-53,-46,-38,-26,-12,-2],
                               [29,23,21,17,11,6,1,-4,-9,-15,-21,-24,-18,-4,14,31,45,51,48,39],
                               [58,63,65,62,58,51,44,37,30,21,13,-4,-36,-65,-71,-52,-16,24,51,57]];
const WALK_HIND: f32[20][3] = [[36,33,29,24,20,15,11,8,4,1,-2,-2,1,6,13,20,27,32,36,37],
                               [0,-7,-12,-15,-19,-24,-29,-34,-38,-41,-44,-47,-50,-54,-55,-51,-41,-24,-6,3],
                               [35,35,33,27,20,14,8,2,-4,-11,-18,-26,-30,-24,-11,5,20,32,37,37]];
const TROT_FORE: f32[20][3] = [[1,-8,-19,-28,-33,-38,-41,-43,-45,-46,-46,-46,-43,-37,-30,-21,-11,-1,5,6],
                               [27,20,16,12,5,-2,-9,-14,-16,-12,-3,9,22,34,46,54,56,53,46,36],
                               [53,56,61,62,59,52,41,21,-9,-41,-62,-69,-66,-52,-29,1,30,51,59,56]];
const TROT_HIND: f32[20][3] = [[25,19,14,10,7,3,-1,-5,-8,-9,-6,-1,6,15,24,30,33,33,32,29],
                               [-6,-16,-25,-32,-37,-41,-42,-43,-45,-48,-53,-59,-64,-64,-59,-46,-29,-12,-1,1],
                               [33,33,31,25,15,4,-7,-16,-24,-28,-28,-24,-15,-3,12,25,35,39,37,35]];
const RUN_FORE: f32[20][3] = [[-12,-27,-39,-48,-53,-54,-53,-51,-47,-41,-34,-25,-16,-8,-1,5,11,13,11,2],
                              [20,8,-2,-12,-17,-18,-13,-2,12,26,40,50,59,65,69,69,65,56,45,32],
                              [67,70,58,28,-10,-40,-61,-71,-68,-56,-39,-16,8,31,50,65,71,70,66,64]];
const RUN_HIND: f32[20][3] = [[29,18,6,-4,-11,-15,-14,-10,-5,2,10,19,28,36,42,45,47,46,44,38],
                              [-9,-26,-40,-48,-52,-54,-57,-61,-66,-70,-71,-68,-62,-49,-32,-13,4,14,15,7],
                              [48,42,29,9,-10,-27,-39,-45,-44,-37,-26,-12,3,19,33,45,51,52,51,49]];

// From the landing of the first hind paw: height of the hips and the
// withers around their mean, over the height of the withers. The bend of
// the back peaks where the distance between the two is shortest. Its size
// is set by eye.
const RUN_HIPS: f32[20] = [-0.091,-0.098,-0.102,-0.091,-0.064,-0.030,0.006,0.038,0.063,0.081,0.094,0.101,0.101,0.091,0.070,0.041,0.003,-0.038,-0.071,-0.086];
const RUN_SHOULDERS: f32[20] = [0.028,0.038,0.048,0.055,0.059,0.058,0.050,0.034,0.012,-0.014,-0.038,-0.054,-0.065,-0.071,-0.068,-0.053,-0.032,-0.012,0.004,0.017];
const RUN_BOW: f32[20] = [14,12,9,6,4,2,0,-1,-2,-2,-1,0,2,5,8,12,16,18,18,16];

// In the air the toes hang 50 degrees under an upright metatarsus.
const TOES: f32 = 0.85;

// Seconds of a stride. The retrievers stood 57 cm at the withers, and
// longer legs swing slower.
fn pace(shape: const quad::Shape&, seconds: f32) -> f32 { seconds*sqrt(shape.fore.height/0.57) }

// The foreleg markers run from the wrist to the toe tip, but the joint of
// a rig sits at the ball with the toes flat ahead of it. Take the toes off
// while they lie on the ground, so the leg comes down to the paw first.
// In a gallop the wrist sinks until the paw carries the full load. The
// ball then rolls to the toe tip over the rest of the short contact.
// On the greyhound, ball to tip measures 0.7 of the wrist to ball.
fn to_ball(var t: f32[20][3], duty: f32, galloping: bool = false) -> f32[20][3] {
    var toes: f32 = 0.50;
    var start: f32 = 0.12;
    var end: f32 = 0.57;
    if galloping { toes = 0.70; start = 0.25; end = 0.90; }
    for &angle,i in t[2] {
        let phase: f32 = i/20.0;
        let flat = max(1-gait::hoof_ease((phase/duty-start)/(end-start)),gait::hoof_ease((phase-0.80)/0.15));
        angle -= flat*trig::asin(toes*trig::cos(angle*PI/180))*180/PI;
    }
    t
}

// Each hind paw lands 14% of a stride before the forepaw on its side.
fn walk(shape: const quad::Shape&) -> feline::Walk {
    let fore = to_ball(WALK_FORE,0.594);
    var b = feline::traced(fore,WALK_HIND,float2 { 0.594,0.576 },0.7);
    b.curl = TOES;
    b.roll.y = -0.15;
    feline::paced(shape,b,pace(shape,0.69),[0.14,0.64,0,0.5],float2 { 0.70,0.70 },0.30)
}

fn trot(shape: const quad::Shape&) -> feline::Walk {
    let fore = to_ball(TROT_FORE,0.455);
    var b = feline::traced(fore,TROT_HIND,float2 { 0.455,0.425 },0.7);
    b.curl = TOES;
    b.roll.y = -0.15;
    feline::paced(shape,b,pace(shape,0.50),[0.45,0.95,0,0.5],float2 { 0.55,0.55 },0)
}

// A rotary gallop: left hind, right hind, right fore, left fore.
fn gallop(shape: const quad::Shape&) -> feline::Walk {
    let fore = to_ball(RUN_FORE,0.243,true);
    var b = feline::traced(fore,RUN_HIND,float2 { 0.243,0.253 },0.7);
    let h = shape.fore.height;
    b.curl = TOES;
    // Bring the elbow under the shoulder as the forefoot takes weight.
    b.lean = -0.08;
    b.roll = float2 { 0.25,0.25 };
    b.back = true;
    b.bow = feline::even(RUN_BOW[..]);
    b.hips = feline::even(RUN_HIPS[..]);
    b.shoulders = feline::even(RUN_SHOULDERS[..]);
    b.rise = [float2 { h,h };2];
    var w = feline::paced(shape,b,pace(shape,0.385),[0.61,0.44,0,0.17],float2 { 0.45,0.50 },0);
    // The tail streams out behind in one line.
    for &x,i in w.tail { x += 0.8*((if i == 3 { -0.16 } else if i == 2 { 0.04 } else { -0.05 })-x); }
    w
}
