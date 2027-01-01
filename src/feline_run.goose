// The back of a running cat. It arches while the hind legs come under,
// opens as they push and stays long while all paws reach.
namespace feline;
import .feline_track;

// Both hind paws land almost together, the forepaws one after the other.
fn run(shape: const quad::Shape&) -> Walk {
    let h = shape.fore.height;
    Walk {
        stride:3.75*h,period:0.36*sqrt(h/0.24),
        duty:float2 { 0.33,0.35 },phases:[0.60,0.76,0,0.055],
        track:float2 { 0.55,0.62 },toes:float2 { 0.09,0.10 }*h,dip:0,
        bones:Bones {
            fore:[even(RUN_FORE[0][..]),even(RUN_FORE[1][..]),even(RUN_FORE[2][..])],hind:[even(RUN_HIND[0][..]),even(RUN_HIND[1][..]),even(RUN_HIND[2][..])],
            down:float2 { 0.35,0.42 },roll:float2 { 0.55,0.55 },blade:1,back:true,
            bow:even(RUN_BOW[..]),hips:even(RUN_HIPS[..]),shoulders:even(RUN_SHOULDERS[..]),
            rise:[float2 { 0.251*h,0.80*h },float2 { 0,1.01*h }],
        },
        tail:[0.08,0.02,0.02,0.10],
    }
}

// Traced from the same photos as the legs, from the moment the first hind
// paw lands. Half the bend of the back in degrees, and the height of the
// hips and the shoulders against the standing withers.
const RUN_BOW: f32[14] = [25,22,16,8,1,-2,-2,0,3,7,11,15,20,24];
const RUN_HIPS: f32[14] = [0.81,0.79,0.77,0.745,0.73,0.73,0.735,0.73,0.755,0.80,0.855,0.895,0.90,0.86];
const RUN_SHOULDERS: f32[14] = [0.60,0.58,0.595,0.64,0.69,0.73,0.75,0.76,0.75,0.72,0.70,0.69,0.67,0.63];

fn running(shape: const quad::Shape&, w: const Walk&, cycle: f32) -> Trunk {
    let h = shape.fore.height;
    let theta = 6.2831853*(cycle-floor(cycle));
    var t = Trunk {};
    t.bow = sample(w.bones.bow[..],cycle);
    hang(shape,t,shape.origin.y+w.bones.rise[1].x+w.bones.rise[1].y*wave(w.bones.hips[..],cycle)-w.sink.y,
         shape.origin.y+w.bones.rise[0].x+w.bones.rise[0].y*wave(w.bones.shoulders[..],cycle)-w.sink.x);
    t.centre.x = shape.origin.x;
    t.centre.z = shape.origin.z+cycle*w.stride;
    // The leading paws pull their side of each girdle forwards a little.
    let hips = 0.04*w.supple*trig::cos(theta-0.9);
    let ribs = -0.05*w.supple*trig::cos(theta-3.1);
    t.bend = (ribs-hips)/2.4;
    t.yaw = hips+t.bend;
    t.roll = 0.02*w.supple*trig::sin(theta-1.0);
    for i in 2 { t.glide[i] = v(0,0,1.2*h*blade_slide(w,cycle-w.phases[i])); }
    // The tail swings up as the hind legs push.
    for lag,i in [2.2,2.4,2.8,3.2] { t.tail[i] = w.tail[i]+w.supple*(0.40-0.03*i)*trig::cos(theta-lag as f32); }
    t
}
