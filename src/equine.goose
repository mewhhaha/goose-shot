// Steps of a horse, traced with ./goose-shot footage from photos that
// Eadweard Muybridge published in 1887 (public domain): plates 576, 601
// and 626 of Animal Locomotion. See docs/gaits.md.
namespace equine;
import .feline_moves;
import .feline_track;

// Degrees from straight down, forwards positive, spaced evenly around the
// stride from the moment the hoof lands: upper, middle and lower bone.
const WALK_FORE: f32[20][3] = [[-31,-40,-52,-57,-56,-58,-67,-76,-76,-66,-57,-56,-59,-59,-54,-51,-52,-52,-44,-33],
                               [40,34,32,30,24,18,14,10,2,-11,-22,-22,-12,4,19,32,44,53,54,49],
                               [32,28,18,11,9,8,3,-4,-10,-13,-20,-33,-46,-51,-43,-29,-14,-1,12,25]];
const WALK_HIND: f32[20][3] = [[41,40,35,28,21,17,16,16,13,9,4,0,-1,2,9,18,26,32,36,39],
                               [5,2,-5,-9,-10,-12,-20,-30,-38,-39,-38,-42,-50,-59,-61,-55,-43,-27,-12,1],
                               [34,32,30,29,24,16,7,1,-4,-10,-18,-24,-24,-20,-14,-6,5,19,31,36]];
const TROT_FORE: f32[20][3] = [[-36,-42,-48,-53,-56,-56,-55,-53,-50,-48,-47,-45,-43,-40,-35,-31,-27,-26,-27,-30],
                               [30,22,14,6,0,-4,-6,-3,4,15,28,41,53,61,65,64,60,53,46,38],
                               [30,23,14,4,-7,-20,-34,-48,-60,-67,-68,-60,-46,-26,-5,14,28,37,39,36]];
const TROT_HIND: f32[20][3] = [[24,18,11,5,-1,-5,-8,-9,-7,-4,0,6,13,19,24,28,31,32,31,28],
                               [-6,-13,-24,-36,-45,-51,-55,-56,-57,-60,-63,-66,-67,-64,-55,-43,-31,-19,-9,-5],
                               [39,34,27,18,6,-7,-18,-26,-28,-24,-16,-4,9,21,32,40,46,47,46,43]];
const RUN_FORE: f32[20][3] = [[-34,-43,-53,-59,-60,-59,-58,-56,-55,-56,-58,-59,-58,-54,-47,-39,-32,-26,-25,-28],
                              [57,44,28,12,-3,-13,-17,-15,-7,4,18,33,48,62,74,82,85,83,77,69],
                              [43,31,17,3,-15,-36,-62,-87,-105,-112,-106,-89,-66,-42,-21,-2,16,31,42,47]];
const RUN_HIND: f32[20][3] = [[44,34,22,11,0,-7,-9,-8,-5,-1,3,8,15,23,32,40,47,52,53,51],
                              [0,-4,-25,-47,-55,-58,-66,-78,-88,-97,-101,-96,-90,-82,-68,-50,-32,-16,-8,-4],
                              [50,40,27,11,-7,-26,-41,-52,-54,-48,-35,-16,5,25,42,54,62,66,64,59]];

// From the landing of the first hind hoof: height of the hips and the
// shoulder joints around their mean, over the height of the withers. The
// rider hides the back, so its small bend is set by eye.
const RUN_HIPS: f32[20] = [0.034,0.019,0.002,-0.013,-0.027,-0.037,-0.043,-0.045,-0.043,-0.039,-0.032,-0.023,-0.012,0.002,0.019,0.036,0.048,0.055,0.054,0.046];
const RUN_SHOULDERS: f32[20] = [0.007,-0.005,-0.016,-0.026,-0.032,-0.036,-0.036,-0.033,-0.028,-0.020,-0.011,0.001,0.013,0.024,0.034,0.039,0.040,0.036,0.029,0.019];
const RUN_BOW: f32[20] = [7,6,5,3,2,1,0,-1,-1,-1,0,0,1,2,4,6,8,9,9,8];

// Seconds of a stride. Measured walks and trots are of horses that stand
// 1.42 m at the withers, and longer legs swing slower.
fn pace(shape: const quad::Shape&, seconds: f32) -> f32 { seconds*sqrt(shape.fore.height/1.42) }

// Real legs turn about joints that sit lower than this skeleton's, so the
// same angles would take it too far. Keep the stride of the photos, in
// heights of the withers. A gallop ends up near its 3.75 without help.
fn reach(w: feline::Walk&, shape: const quad::Shape&, heights: f32) {
    w.stride = min(w.stride,heights*shape.fore.height);
}

// The faster a horse goes the more its tail streams out behind.
fn lift_tail(w: feline::Walk&, share: f32) {
    for &x in w.tail { x += share*(-0.1-x); }
}

// Each hind hoof lands a quarter stride before the forehoof on its side.
fn walk(shape: const quad::Shape&) -> feline::Walk {
    var b = feline::traced(WALK_FORE,WALK_HIND,float2 { 0.59,0.62 },0.9);
    b.placed = true;
    b.ahead = -0.15;
    b.roll = float2 { -0.35,-0.35 }; // hooves lie flat until the leg is upright
    var w = feline::paced(shape,b,pace(shape,0.95),[0.26,0.76,0,0.5],float2 { 0.75,0.75 },0.15);
    reach(w,shape,1.38);
    w
}

// Diagonal pairs land together, with a moment in the air between them.
fn trot(shape: const quad::Shape&) -> feline::Walk {
    var b = feline::traced(TROT_FORE,TROT_HIND,float2 { 0.33,0.34 },0.9);
    b.placed = true;
    b.ahead = -0.19;
    b.roll = float2 { -0.35,-0.35 };
    var w = feline::paced(shape,b,pace(shape,0.60),[0.5,0,0,0.5],float2 { 0.65,0.65 },0);
    reach(w,shape,2.2);
    lift_tail(w,0.25);
    w
}

// A gallop with the right legs leading: left hind, right hind, left fore,
// right fore, then all four gathered in the air.
fn gallop(shape: const quad::Shape&) -> feline::Walk {
    var b = feline::traced(RUN_FORE,RUN_HIND,float2 { 0.26,0.25 },0.9);
    b.placed = true;
    b.ahead = -0.13;
    let h = shape.fore.height;
    b.roll = float2 { -0.10,-0.10 };
    b.back = true;
    b.bow = feline::even(RUN_BOW[..]);
    b.hips = feline::even(RUN_HIPS[..]);
    b.shoulders = feline::even(RUN_SHOULDERS[..]);
    b.rise = [float2 { h,h };2];
    var w = feline::paced(shape,b,pace(shape,0.42),[0.267,0.467,0,0.133],float2 { 0.45,0.50 },0);
    lift_tail(w,0.75);
    w
}
