// Footfall. Build one connected skin in units of shoulder height. The
// artist works in these coordinates even when the actor is a quarter metre
// tall. The bind mesh and every joint in the scene use metres.
namespace footfall;
import .footfall_motion;
import shot from "../src";

struct Pattern {
    kind: i64, point: float3[25], ids: quad::Ids,
    brush: SweepPoint[17] = [SweepPoint { float3_0,0 };17],
}

fn pattern(actor: const rig::Skeleton&, shape: quad::Shape, ids: quad::Ids, kind: i64) -> Pattern {
    var p = Pattern { kind,[float3_0;25],ids };
    for &joint,i in actor.joints {
        p.point[i] = (joint.world.translation-shape.origin)/shape.fore.height;
    }
    let tail = ids.tail;
    let tip = p.point[tail[3]];
    let curl = if kind == CAT { v(0,0.079,0.15) } else if kind == HORSE {
        v(0,-0.149,-0.073)
    } else { v(0,-0.066,-0.14) };
    let size: f32[5] = if kind == HORSE { [0.038,0.058,0.089,0.065,0.015] } else if kind == CAT {
        [0.077,0.074,0.068,0.064,0.056]
    } else { [0.085,0.104,0.132,0.093,0.017] };
    let path = spline([p.point[tail[0]],p.point[tail[1]],p.point[tail[2]],tip,tip+curl],4,false);
    for pos,i in path {
        let k = min(i/4,3);
        p.brush[i] = SweepPoint { pos,lerp(size[k],size[k+1],((i-k*4) as f32)*0.25) };
    }
    p
}

fn sq(t: f32) -> f32 { t*t }

fn oval(p: float3, r: float3) -> f32 { (length(p/r)-1)*min(r.x,min(r.y,r.z)) }

// Distance to a rounded cone. Project onto its sloping side to meet
// each spherical cap tangentially and avoid a crease at the endpoint.
fn link(p: float3, a: float3, b: float3, r: f32, end: f32) -> f32 {
    let edge = b-a;
    let size = length(edge);
    if size <= abs(r-end) { return min(length(p-a)-r,length(p-b)-end); }
    let u = dot(p-a,edge)/size;
    let h = sqrt(max(0.0,length_sq(p-a)-u*u));
    let c = (r-end)/size;
    let s = sqrt(1-c*c);
    let t = u*s-c*h;
    if t <= 0 { return length(p-a)-r; }
    if t >= size*s { return length(p-b)-end; }
    h*s+u*c-r
}

fn add(a: f32, b: f32, k: f32) -> f32 { sdf::smooth_union(a,b,k) }

fn toes(x: float3, horse: bool, cat: bool) -> f32 {
    if horse {
        // A short pastern ending in a sloped, flat-soled hoof.
        let p = x-v(0,-0.047,0.015-x.y*0.31);
        let rim = length(float2 { p.x,p.z*0.81 })-(0.063-0.18*p.y);
        return sdf::smooth_intersect(rim,abs(p.y)-0.055,0.018);
    }
    let p = x/v(if cat { 0.9 } else { 1.0 },1,if cat { 0.87 } else { 1.0 });
    var d = oval(p-v(0,-0.011,0.036),v(0.091,0.079,0.107));
    for i in [-1,0,1] {
        let q = p-v(i*0.051,-0.03,if i == 0 { 0.124 } else { 0.106 });
        d = add(d,oval(q,v(0.04,0.053,0.054)),0.012);
    }
    d
}

// One mirrored fore or hind quarter. Account for the pre-bent rest pose
// instead of treating the hock as the knee.
fn limb(p: float3, a: const Pattern&, fore: bool) -> f32 {
    let ids = a.ids.legs[if fore { 0 } else { 2 }];
    let top = a.point[ids.root];
    let knee = a.point[ids.bend];
    let ankle = a.point[ids.ankle];
    let foot = a.point[ids.foot];
    let horse = a.kind == HORSE;
    let cat = a.kind == CAT;
    let r: f32 = if horse { 0.043 } else if cat { 0.054 } else { 0.059 };
    let mass: f32 = if horse { 0.156 } else if cat { 0.14 } else { 0.164 };
    let upper = link(p,top,knee,mass,if fore { r*1.52 } else { r*1.82 });
    var d = add(upper,link(p,knee,ankle,if fore { r*1.33 } else { r*1.61 },r),0.042);
    d = add(d,link(p,ankle,foot,r*0.91,r*0.82),0.024);
    if p.y < 0.25 { d = add(d,toes(p-foot,horse,cat),0.031); }
    // Rounded blade at the shoulder and a deeper mass around the haunch.
    let center = lerp(top,knee,0.25)+v(-0.027,0,if fore { -0.011 } else { -0.043 });
    let bulk = if fore { v(mass,0.297,mass*1.20) } else { v(mass*1.17,0.33,mass*1.51) };
    add(d,oval(p-center,bulk),0.07)
}

fn skull(p: float3, kind: i64) -> f32 {
    if kind == HORSE {
        let d = oval(p-v(0,-0.026,0.054),v(0.155,0.197,0.201));
        let bridge = link(p,v(0,0.031,0.148),v(0,-0.249,0.336),0.128,0.086);
        let lip = oval(p-v(0,-0.26,0.343),v(0.117,0.106,0.116));
        let jaw = link(p,v(0,-0.106,0.081),v(0,-0.303,0.285),0.107,0.064);
        return add(add(d,bridge,0.057),add(jaw,lip,0.033),0.038);
    }
    if kind == CAT {
        let head = oval(p-v(0,0.038,0.104),v(0.323,0.295,0.29));
        let cheek = oval(p-v(0.153,-0.038,0.144),v(0.179,0.149,0.191));
        let whisker = oval(p-v(0.056,-0.069,0.325),v(0.094,0.075,0.101));
        let jaw = oval(p-v(0,-0.113,0.261),v(0.124,0.082,0.123));
        return add(add(head,cheek,0.04),add(whisker,jaw,0.046),0.04);
    }
    let head = oval(p-v(0,0.026,0.086),v(0.275,0.287,0.277));
    let cheek = oval(p-v(0.105,-0.054,0.137),v(0.168,0.164,0.206));
    let nose = oval(p-v(0,-0.047,0.343),v(0.137,0.123,0.187));
    let jaw = oval(p-v(0,-0.129,0.277),v(0.135,0.105,0.201));
    return add(add(head,cheek,0.048),add(nose,jaw,0.045),0.066);
}

fn brush(p: float3, a: const Pattern&) -> f32 {
    var d: f32 = 1;
    for i in 16 {
        let hi = a.brush[i+1];
        let lo = a.brush[i];
        d = min(d,link(p,lo.center,hi.center,lo.radius,hi.radius));
    }
    d
}

fn contour(pos: float3, a: const Pattern&) -> f32 {
    let p = v(abs(pos.x),pos.y,pos.z);
    let horse = a.kind == HORSE;
    let cat = a.kind == CAT;
    let chest = a.point[a.ids.chest];
    let base = a.point[a.ids.pelvis];
    let head = a.point[a.ids.head];
    let spine = a.point[a.ids.spine];
    let girth = if horse { v(0.30,0.332,0.507) } else if cat { v(0.224,0.264,0.47) }
                else { v(0.257,0.323,0.46) };
    var d = oval(p-chest+v(0,0.054,0.174),girth);
    d = add(d,oval(p-spine+v(0,0.048,0.091),girth*v(0.86,0.826,1.214)),0.08);
    d = add(d,oval(p-base,girth*v(1,0.83,0.71)),0.081);
    let collar = link(p,chest,head,if horse { 0.244 } else { 0.236 },
                      if horse { 0.131 } else if cat { 0.171 } else { 0.177 });
    d = add(d,collar,0.075);
    if p.z > head.z-0.38 { d = add(d,skull(p-head,a.kind),0.067); }
    if p.z < base.z-0.02 { d = add(d,brush(p,a),0.064); }
    if p.y < 1.39 { d = add(d,limb(p,a,p.z > 0),0.074); }
    // A round-over is confined to the rim of the foot.
    sdf::smooth_intersect(d,-p.y,0.012)
}
const CREAM = float3 { 1,0.875,0.659 };
const COPPER = float3 { 0.665,0.178,0.041 };
const COCOA = float3 { 0.068,0.025,0.024 };
const INK = float3 { 0.018,0.008,0.014 };
const CLOUD = float3 { 0.212,0.349,0.466 };
const BLUE = float3 { 0.041,0.11,0.173 };

fn coat(pos: float3, a: const Pattern&) -> float3 {
    let p = v(abs(pos.x),pos.y,pos.z);
    let q = p-a.point[a.ids.head];
    let base = a.point[a.ids.pelvis];
    let tail = a.point[a.ids.tail[1]];
    let fore = p.z > 0;
    let y = p.y;
    let z = p.z;
    let flutter = 0.022*trig::sin(34*z+16*p.x)+0.011*trig::sin(45*p.x-22*y);
    let sock = y+0.021*trig::sin(25*z+8*pos.x);
    if a.kind == HORSE {
        let umber = v(0.387,0.087,0.032);
        var c = lerp(v(0.654,0.164,0.055),umber,fade(y,0.58,1.26));
        c = lerp(COCOA,c,fade(y,0.25,0.62));
        let height: f32 = if (pos.x > 0) == fore { 0.243 } else { 0.126 };
        c = lerp(c,CREAM,1-fade(sock,height-0.017,height+0.017));
        c = lerp(COCOA,c,fade(y,0.066,0.082));
        c = lerp(c,COCOA,fade(base.z-z,0.259,0.326));
        if q.z > 0.045 {
            let blaze = abs(q.x+0.01*trig::sin(22*q.y));
            let w = 0.026+0.047*fade(q.y,-0.05,0.08);
            c = lerp(c,CREAM,(1-fade(blaze,w,w+0.019))*fade(q.z,0.116,0.161));
            c = lerp(c,COCOA,fade(q.z-q.y*0.67,0.423,0.557));
        }
        return c;
    }
    let cat = a.kind == CAT;
    var c = if cat { CLOUD } else { COPPER };
    let flank = y+0.061*trig::cos(z*6);
    c = lerp(c,if cat { v(0.061,0.175,0.278) } else { v(0.354,0.053,0.028) },
             0.77*fade(flank,0.905,1.278));
    // Pale bib, socks, belly and tail tip.
    let bib = fade(z-y*0.31+flutter,0.254,0.306)*fade(y,0.421,0.59);
    let chest = fade(z,-0.4,-0.02)*(1-fade(p.x,0.101,0.153))*(1-fade(y,0.81,0.927));
    if cat {
        let ridge = 0.97-0.07*trig::cos(10*z);
        let stripes = fade(trig::cos(z*29-y*4.5),0.17,0.67)*fade(y,ridge,1.214);
        c = lerp(c,BLUE,stripes);
    }
    let turn = a.point[a.ids.neck];
    let neck = if cat { 0.0 } else { 1-fade(abs(z+(y-1)*0.43-turn.z-0.075+flutter),0.102,0.153) };
    c = lerp(c,CREAM,max(max(bib,chest),neck*fade(y,0.805,1.15)));
    let height: f32 = if fore { 0.336 } else { 0.222 };
    c = lerp(c,CREAM,1-fade(sock+pos.x*0.2,height-0.023,height+0.014));
    if z < base.z-0.22 {
        let start = fade(base.z-z,0.22,0.34);
        let t = if cat { y-tail.y+0.36*(tail.z-z) } else { tail.z-z+0.33*(tail.y-y) };
        let stripe = if cat { fade(trig::cos(t*27),0.12,0.65) } else { 0.0 };
        let brush_color = lerp(if cat { CLOUD } else { COPPER },BLUE,stripe);
        let edge: f32 = if cat { 0.624 } else { 0.363 };
        c = lerp(c,lerp(brush_color,CREAM,fade(t+flutter,edge,edge+0.045)),start);
    }
    if q.z > -0.159 && q.y > -0.323 {
        let patch = if cat { CLOUD } else { COPPER };
        let shade = fade(q.y,0.043,0.32);
        var skull0 = lerp(patch,if cat { BLUE } else { COCOA },shade*0.56);
        if cat {
            let stripe = fade(trig::cos(56*q.x+0.97*q.y),0.28,0.82);
            skull0 = lerp(skull0,BLUE,stripe*fade(q.y-q.x*0.29,0.117,0.239));
        }
        let snout = fade(q.z,0.119,0.318)*(1-fade(q.y+0.13*q.x,-0.054,0.018));
        let blaze = 1-fade(q.x+0.016*trig::sin(q.y*21),0.033,0.065);
        let edge = if cat { -0.08 } else { -0.099 };
        let chin = 1-fade(q.y+flutter,edge-0.044,edge);
        let mark = if cat { 0.0 } else { blaze*fade(q.z,0.108,0.204)*(1-fade(q.y,0.198,0.241)) };
        let mask = max(chin,max(snout,mark));
        c = lerp(c,lerp(skull0,CREAM,mask),fade(q.z+q.y*0.67,-0.136,0.012));
    }
    // A woven stripe encircles the neck. Paint the trim into the coat so
    // it follows every shoulder pose without a second, intersecting skin.
    if !cat {
        let belt = abs((z+y)*0.707107-1.279);
        let teal = lerp(v(0.007,0.294,0.288),v(0.007,0.112,0.163),fade(belt,0.027,0.051));
        c = lerp(c,teal,1-fade(belt,0.047,0.060));
    }
    c
}

// Relax the irregular edge lengths emitted at tangential cuts. Pin the
// flat footprint in every pass so the ground plane stays at exactly y=0.
fn smooth(m: Mesh&) {
    var sums: float3[>..] = [];
    var counts: i32[>..] = [];
    counts.resize(m.positions.len,0);
    for f in m.faces {
        for i in [f.x,f.y,f.z] { counts[i]++; }
    }
    for pass in 3 {
        sums.clear();
        sums.resize(m.positions.len,float3_0);
        for f in m.faces {
            let p = (m.positions[f.x]+m.positions[f.y]+m.positions[f.z])/3;
            for i in [f.x,f.y,f.z] { sums[i] += p; }
        }
        for &p,i in m.positions {
            let pin = p.y < 0.003;
            p = lerp(p,sums[i]/counts[i],0.51);
            if pin { p.y = 0; }
        }
    }
}

// Raise the folds under the shoulder blade and haunch to expose more
// of the upper limb. Leave the soles, head and brush where they were.
fn tuck(p: float3, kind: i64) -> float3 {
    let up = min((p.y-0.07)/0.55,(1.18-p.y)/0.56);
    let inside = 1-fade(abs(p.x),0.045,0.47);
    let end = if p.z < 0 { 0.68 } else { 0.5 };
    let body = 1-fade(abs(p.z),end,0.98);
    let ribs = if kind == DOG { 0.71 } else { 0.58 };
    let span = if kind == DOG { 0.315 } else { 0.49 };
    let hold = ribs+(1-ribs)*fade(abs(p.z),0,span);
    let rise = if kind == HORSE { 0.16 } else { 0.213 };
    p+v(0,rise*clamp(up,0,1)*inside*body*hold,0)
}

fn sculpt(m: Mesh&, binding: weights::Binding&, actor: const rig::Skeleton&, shape: quad::Shape, ids: quad::Ids, kind: i64) {
    let a = pattern(actor,shape,ids,kind);
    // Keep the tight bend in the cat's tail on distinct grid edges.
    let rows: i32 = if kind == CAT { 113 } else { 111 };
    let grid = sdf::Grid { cells:int3 { 42,rows,148 },lipschitz:1.28 };
    sdf::surface(m,v(-0.45,-0.033,-1.59),v(0.45,2.351,1.59),grid) { p => contour(p,a) };
    smooth(m);
    for &p in m.positions {
        let c = coat(p,a);
        m.colors.push(float4 { c.x,c.y,c.z,1 });
        p = shape.origin+tuck(p,kind)*shape.fore.height;
    }
    recompute_normals(m);
    let problem = weights::quadruped(binding,actor,ids,shape,m,true);
    if problem != "" { fail(problem); }
    assert(binding.unmapped == 0);
}

fn finish(s: Scene&, name: const u8[:], c: float3, rough: f32 = 0.6, metal: f32 = 0) -> i32 {
    let id = add_material(s,Material { albedo:c,roughness:rough,metallic:metal });
    assert(name_material(s,id,name) == "");
    id
}
