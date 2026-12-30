// A replayable half-paw cage. The same two front faces drive each build.
namespace paw;
import shot from "../src";

struct Settings {
    length: f32 = 0.51,
    radius: f32 = 0.92,
}

fn panel(m: cage::Model&, ids: const i64[:], slot: i64) -> i64 {
    let offsets = [float2 { 0,0 },float2 { 1,0 },float2 { 1,1 },float2 { 0,1 }];
    var corners: cage::Corner[4] = [cage::Corner { 0 };4];
    for uv,i in offsets {
        let light = (uv+float2 { m.faces.len%5,m.faces.len/5 })*0.2;
        corners[i] = cage::Corner { ids[i],uv,float3_0,light };
    }
    return cage::face(m,corners,slot);
}

fn palm(m: cage::Model&, toes: i64[>..]&) {
    for x,i in [0.0 as f32,0.055,0.69,0.78,1.36] {
        let z = 0.13-0.085*x*x;
        cage::point(m,v(x,-0.23,z));
        cage::point(m,v(x,0.32-0.047*x*x,z));
        cage::point(m,v(x*0.67,0.52-0.125*x*x,-1.08+0.18*x*x));
        cage::point(m,v(x*0.72,-0.2,-1.12+0.16*x*x));
        if i == 0 { continue; }
        let a = (i-1)*4;
        let b = i*4;
        for side in 4 {
            let digit = side == 0 && (i == 2 || i == 4);
            let j = (side+1)%4;
            let f = panel(m,[a+side,b+side,b+j,a+j],if digit { 1 } else { 0 });
            if digit { toes.push(f); }
        }
    }
    panel(m,[19,18,17,16],0);
    assert(cage::seal(m) == "");
}

fn digit(m: cage::Model&, id: i64, inner: bool, p: Settings) {
    var selection: i64[>..] = [];
    assert(cage::region(selection,m,id,12) == "" && selection.len == 1);
    let angle: f32 = if inner { 0.04 } else { 0.18 };
    let axis = v(angle,0,1);
    let span = p.length*(if inner { 1 } else { 0.71 });
    var root = cage::Extrusion {};
    var tip = cage::Extrusion {};
    var nail = cage::Extrusion {};
    assert(cage::extrude(m,root,selection,cage::Pull { span,axis,0.025,0 }) == "");
    assert(cage::extrude(m,tip,root.caps,cage::Pull { 0.23,axis,0.069,1 }) == "");
    assert(cage::extrude(m,nail,tip.caps,cage::Pull { 0.08,axis,0.076,1 }) == "");
    m.faces[id].material = 2;
    var claw = cage::Extrusion {};
    assert(cage::extrude(m,claw,nail.caps,cage::Pull { 0.19,v(angle,-0.37,1),0.042,2 }) == "");
}

fn build(m: cage::Model&, p: Settings = Settings {}) {
    var form = cage::Model { has_uv1: true };
    var toes: i64[>..] = [];
    palm(form,toes);
    digit(form,toes[0],true,p);
    digit(form,toes[1],false,p);
    let brush = cage::Brush { radius: p.radius,move: v(0,0.185,0) };
    assert(cage::proportional(form,[5,9,13,17],brush) == "");
    var reflected = cage::Remap {};
    assert(cage::mirror(form,reflected) == "");
    cage::copy(m,form);
}
