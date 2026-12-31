// Find the angle each drawing really shows. A view between the front
// and the side is easily drawn 20 degrees off, by hand or by an image
// maker. The straight views are hard to get wrong, so they hold still.
namespace carve;
import .carve_image;

const LAYERS: i64 = 64;
const ACROSS: i64 = 96;
const SWING: i64 = 13;     // steps to try on either side of the asked angle
const STEP: f32 = 2;       // degrees
const CERTAIN: f32 = 6;    // smaller corrections are within the error of the search
const SLIDE: i64 = 14;     // cells

root struct Turning {
    half: f32 = 1, cell: f32 = 1,
    masks: u8[>..] = [],  // view, layer, across
    base: u8[>..] = [],   // layer, x, z: what the straight views allow
    hull: u8[>..] = [],
    shift: i64[>..] = [],
}

// Which straight side a view shows: 0 front or back, 1 left or right.
fn straight(yaw: f32) -> i64 {
    let turn = yaw-90*floor(yaw/90+0.5);
    if abs(turn) > 1 { return -1; }
    let side = floor(yaw/90+0.5) as i64;
    ((side%2)+2)%2
}

fn across(t: const Turning&, yaw: f32, x: i64, z: i64) -> i64 {
    let right,toward = axes(yaw);
    let u = (x*t.cell-t.half)*right.x+(z*t.cell-t.half)*right.z;
    floor((u+t.half)/t.cell+0.5) as i64
}

// Position inside a run of covered cells, -1 to 1, and 9 outside.
fn chords(out: f32[>..]&, mask: const u8[:]) {
    out.clear();
    out.resize(mask.len,9);
    for y in LAYERS {
        var from: i64 = -1;
        for x in ACROSS+1 {
            let on = x < ACROSS && mask[y*ACROSS+x] == 1;
            if on && from < 0 { from = x; }
            if on || from < 0 { continue; }
            for i in from..x { out[y*ACROSS+i] = (2*i-from-x+1) as f32/(x-from); }
            from = -1;
        }
    }
}

// Bodies and legs are round. An ellipse between the front and the side
// outline has the right width at every angle, their full product does not.
fn rounds(t: Turning&, d: const Drawings&) {
    var fits: f32[2][>..] = [];
    fits.resize(LAYERS*ACROSS*ACROSS,[9.0,9.0]);
    var chord: f32[>..] = [];
    for view,k in d.views {
        let side = straight(view.yaw);
        if side < 0 { continue; }
        chords(chord,t.masks[k*LAYERS*ACROSS..(k+1)*LAYERS*ACROSS]);
        for x in ACROSS { for z in ACROSS {
            let u = across(t,view.yaw,x,z);
            if u < 0 || u >= ACROSS { continue; }
            for y in LAYERS {
                let at = (y*ACROSS+x)*ACROSS+z;
                fits[at][side] = min(fits[at][side],abs(chord[y*ACROSS+u]));
            }
        } }
    }
    t.base.clear();
    for e in fits { t.base.push(if e[0]*e[0]+e[1]*e[1] <= 1.05 { 1 } else { 0 }); }
}

fn limit(t: Turning&, k: i64, yaw: f32) {
    for x in ACROSS { for z in ACROSS {
        let u = across(t,yaw,x,z)-t.shift[k];
        for y in LAYERS {
            if u < 0 || u >= ACROSS || t.masks[(k*LAYERS+y)*ACROSS+u] == 0 { t.hull[(y*ACROSS+x)*ACROSS+z] = 0; }
        }
    } }
}

// Compare a drawing with the shadow of the hull at one angle.
fn unlike(t: const Turning&, k: i64, yaw: f32, extra: f32) -> f32, i64 {
    var shadow: u8[LAYERS*ACROSS] = [0;LAYERS*ACROSS];
    for x in ACROSS { for z in ACROSS {
        let u = across(t,yaw,x,z);
        if u < 0 || u >= ACROSS { continue; }
        for y in LAYERS { if t.hull[(y*ACROSS+x)*ACROSS+z] == 1 { shadow[y*ACROSS+u] = 1; } }
    } }
    let mask = t.masks[k*LAYERS*ACROSS..(k+1)*LAYERS*ACROSS];
    var best: f32 = 1e9;
    var slide: i64 = 0;
    for s in -SLIDE..SLIDE+1 {
        var cost: f32 = 0;
        for y in LAYERS { for u in ACROSS {
            let from = u-s;
            let drawn = from >= 0 && from < ACROSS && mask[y*ACROSS+from] == 1;
            let there = shadow[y*ACROSS+u] == 1;
            if drawn && !there { cost += 1; } else if there && !drawn { cost += extra; }
        } }
        if cost < best { best = cost; slide = s; }
    }
    return best,slide;
}

// Set the yaw of every view that is clearly drawn at another angle.
// Views need their scale and ground line first.
fn turn(d: Drawings&, height: f32, wide: f32) {
    var asked: f32[>..] = [];
    var sides: i64[2] = [0,0];
    for &view in d.views {
        view.yaw -= view.turned;
        view.turned = 0;
        asked.push(view.yaw);
        let side = straight(view.yaw);
        if side >= 0 { sides[side] += 1; }
    }
    if sides[0] == 0 || sides[1] == 0 || sides[0]+sides[1] == d.views.len { return; }
    var t = Turning { half: 0.62*wide+0.05*height };
    t.cell = 2*t.half/(ACROSS-1);
    for view in d.views {
        t.shift.push(0);
        for y in LAYERS { for x in ACROSS {
            let p = float2 { x*t.cell-t.half,(1-(y+0.5)/LAYERS)*height };
            t.masks.push(if covered(d,view,p) >= 0.5 { 1 } else { 0 });
        } }
    }
    rounds(t,d);
    for round in 3 {
        for k in d.views.len {
            if straight(asked[k]) >= 0 { continue; }
            t.hull.clear();
            t.hull.append(t.base);
            if round > 0 {
                for j in d.views.len { if j != k && straight(asked[j]) < 0 { limit(t,j,d.views[j].yaw); } }
            }
            // Once the others cut the hull, a part they removed says more
            // than a part they left.
            let extra: f32 = if round == 0 { 1 } else { 0.4 };
            var low,slide = unlike(t,k,asked[k],extra);
            var found = asked[k];
            low *= 0.9;
            for i in -SWING..SWING+1 {
                let yaw = asked[k]+i*STEP;
                if abs(i*STEP) < CERTAIN || abs(yaw-90*floor(yaw/90+0.5)) < 8 { continue; }
                let cost,s = unlike(t,k,yaw,extra);
                if cost < low { low = cost; found = yaw; slide = s; }
            }
            d.views[k].yaw = found;
            d.views[k].turned = found-asked[k];
            t.shift[k] = slide;
        }
    }
}
