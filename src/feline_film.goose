// Steps traced from a film of a real animal, for any four-legged body.
namespace feline;
import .feline_moves;
import .asset_gltf;

const FILMED: i64 = 16; // values per table in a stride file

fn filmed(root: json::Node?, name: const u8[:], index: i64, limit: f32, out: f32[TICKS]&) -> bool {
    var rows: f32[FILMED] = [0;FILMED];
    var n = json::member(root,name);
    if !n { return false; }
    if index >= 0 {
        if asset::array_len(n) != 3 { return false; }
        n .= asset::array_first(n);
        for k in index { if n { n .= n.next; } }
        if !n { return false; }
    }
    if !asset::numbers(n,rows[..]) { return false; }
    for x in rows { if !(abs(x) <= limit) { return false; } }
    out = even(rows[..]);
    true
}

// Read a stride.json from ./goose-shot footage and fit its steps to this
// animal. Pass the result to stroll().
fn read_stride(w: Walk&, shape: const quad::Shape&, path: const u8[:]) -> const u8[:] {
    var bytes: u8[>..] = [];
    if !read_file(path,bytes) { return "unable to read the stride file"; }
    var doc: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let root = asset::gltf_json(bytes,doc,decoded,false);
    if !root || asset::integer(json::member(root,"version")) != 1 { return "expected a version 1 stride file"; }
    let h = shape.fore.height;
    var duty: f32[2] = [0;2];
    var phases: f32[4] = [0;4];
    if !json::member(root,"duty") || !json::member(root,"phases") ||
       !asset::numbers(json::member(root,"duty"),duty[..]) || !asset::numbers(json::member(root,"phases"),phases[..]) {
        return "the stride file has no footfalls";
    }
    for d in duty { if !(d >= 0.12 && d <= 0.88) { return "a foot is on the ground for 12% to 88% of a stride"; } }
    for p in phases { if !(p >= 0 && p < 1) { return "footfalls are fractions of a stride from 0 up to 1"; } }
    // Without a clock, take the time a leg of this length needs to swing.
    let even_gait = duty[0] > 0.5;
    let apart = abs(phases[0]-phases[1]);
    let trots = abs(apart-0.5) < 0.12; // a gallop brings the forelegs closer together
    var period = (if quad::feline(shape) { if even_gait { 1.43 } else { 0.86 } }
                  else if shape.hoof { if even_gait { 0.80 } else if trots { 0.50 } else { 0.36 } }
                  else { if even_gait { 0.91 } else if trots { 0.66 } else { 0.52 } })*sqrt(h) as f32;
    let clock = json::member(root,"seconds");
    if clock {
        let x,ok = json::as_f64(clock);
        if ok { period = x as f32; }
    }
    if !(period >= 0.02 && period <= 20) { return "a stride lasts 0.02 to 20 seconds"; }

    var b = Bones { fore:[[0;TICKS];3],hind:[[0;TICKS];3],down:float2 { duty[0],duty[1] } };
    for i in 3 {
        if !filmed(root,"fore",i,720,b.fore[i]) || !filmed(root,"hind",i,720,b.hind[i]) {
            return "the stride file needs 16 angles for each of the three bones of a foreleg and a hind leg";
        }
    }
    let ahead = json::member(root,"ahead");
    if ahead {
        let x,ok = json::as_f64(ahead);
        if !ok || !(x > -1 && x < 1) { return "ahead is a share of the foreleg's length"; }
        b.placed = true;
        b.ahead = x as f32;
    }
    b.back = filmed(root,"hips",-1,4,b.hips) && filmed(root,"shoulders",-1,4,b.shoulders);
    if b.back {
        let bowed = filmed(root,"back",-1,90,b.bow);
        b.roll = if quad::feline(shape) { float2 { 0.55,0.55 } } else { float2 { 0.25,0.25 } };
        b.blade = if quad::feline(shape) { 0.0 } else if shape.hoof { 0.9 } else { 0.7 };
        b.rise = [float2 { 0,shape.fore.upper+shape.fore.lower+shape.fore.distal },
                  float2 { 0,shape.hind.upper+shape.hind.lower+shape.hind.distal }];
    }
    if !b.back && !quad::feline(shape) { b.roll = if shape.hoof { float2 { -0.35,-0.35 } } else { float2 { 0.10,-0.15 } }; }
    w = Walk {
        stride:h,period:period,duty:b.down,phases:phases,
        track:if even_gait { float2 { 0.62,0.60 } } else { float2 { 0.55,0.62 } },
        toes:float2 { 0.09,0.10 }*h,dip:if even_gait { 0.42 } else { 0.0 },bones:b,
    };
    // Legs may open as far as they do in the film, short of locking.
    for t in [b.fore,b.hind] {
        for x,i in t[0] { w.stiff = max(w.stiff,min(166,183-abs(x-t[1][i]))); }
    }
    if !quad::feline(shape) {
        if !shape.hoof { w.bones.curl = 0.85; }
        manner(shape,w);
        w.stiff = 162;
        if shape.hoof { w.toes = float2 { 0.05,0.05 }*h; }
        if !even_gait { w.track = if trots { float2 { 0.60,0.60 } } else { float2 { 0.45,0.50 } }; }
    }
    suit(shape,w);
    // The measured stride is in lengths of the leg, which is 0.89 of a
    // horse's height. The legs of its skeleton are longer.
    let far = json::member(root,"stride");
    if far {
        let x,ok = json::as_f64(far);
        if !ok || !(x > 0.1 && x < 20) { return "stride is the length of a stride over the length of a leg"; }
        if shape.hoof { w.stride = min(w.stride,0.89*(x as f32)*h); }
    }
    ""
}
