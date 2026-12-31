// Motion on top of the anatomical rig. Each ear pivots about its base.
// The markings and eyes follow the same head as the skinned muzzle.
namespace footfall;
import .footfall;
import .footfall_trail;
import shot from "../src";

struct Palette {
    sphere: i32, fur: i32, rim: i32, eye: i32, iris: i32, glint: i32, rose: i32, lining: i32,
}

fn colors(s: Scene&, kind: i64) -> Palette {
    var m = Mesh {};
    uv_sphere(m,1,24,16);
    let hair = if kind == DOG { COCOA } else if kind == CAT { BLUE } else { v(0.043,0.015,0.019) };
    let iris = if kind == CAT { v(0.193,0.705,0.426) } else { v(0.42,0.132,0.034) };
    Palette { add_mesh(s,m),finish(s,"Tufts",hair),finish(s,"Liner",INK),
              finish(s,"Pupils",v(0.007,0.004,0.009),0.17),finish(s,"Iris",iris,0.24),
              finish(s,"Glints",v(1,0.977,0.841),0.2),finish(s,"Rose",v(0.881,0.207,0.164)),
              finish(s,"Lining",if kind == CAT { v(0.723,0.293,0.24) } else { v(0.247,0.074,0.057) }) }
}

fn mount(s: Scene&, parent: i64, name: const u8[:], mesh: i32, mat: i32,
         offset: float3, q: floatq = floatq_identity, scale: float3 = float3_1) -> i64 {
    instance(s,mesh,Transform {},mat);
    add_node(s,parent,Transform { offset,q,scale },name,s.instances.len-1)
}

fn spot(s: Scene&, c: Palette, parent: i64, label: const u8[:], mat: i32, position: float3,
        size: float3, q: floatq = floatq_identity) {
    mount(s,parent,label,c.sphere,mat,position,q,size);
}

fn muzzle(p: float3, kind: i64) -> f32 { skull(v(abs(p.x),p.y,p.z),kind) }

// A radial projection lets the smile roll around both cheeks. Forward
// projection gives the exact eye height and spacing requested by the artist.
fn trace(kind: i64, origin: float3, axis: float3) -> float3 {
    var lo: f32 = 0;
    var hi: f32 = 0.6;
    for i in 18 {
        let t = (lo+hi)*0.5;
        if muzzle(origin+axis*t,kind) < 0 { lo = t; } else { hi = t; }
    }
    origin+axis*hi
}

fn face_normal(kind: i64, p: float3) -> floatq {
    let a = v(0.001,0,0);
    let b = v(0,0.001,0);
    let d = v(0,0,0.001);
    let n = unit(v(muzzle(p+a,kind)-muzzle(p-a,kind),muzzle(p+b,kind)-muzzle(p-b,kind),
                   muzzle(p+d,kind)-muzzle(p-d,kind)));
    mul(yaw(trig::atan2(n.x,n.z)),pitch(-trig::atan2(n.y,sqrt(n.x*n.x+n.z*n.z))))
}

fn eyes(s: Scene&, head: i64, c: Palette, kind: i64, blink: f32) {
    let cat = kind == CAT;
    let horse = kind == HORSE;
    for i in 2 {
        let side: f32 = 1-2*i;
        let label = if i == 0 { "L" } else { "R" };
        let eye = if horse { trace(kind,v(0,0.015,0.123),v(side,0,0)) }
                  else { trace(kind,v(if cat { 0.175*side } else { 0.159*side },0.044,0.119),v(0,0,1)) };
        let basis = face_normal(kind,eye);
        let location = eye+rotate(basis,v(0,0,0.0004-0.007*blink));
        let socket = add_node(s,head,Transform { location,basis },str("Orbit",label));
        let w: f32 = if horse { 0.043 } else if cat { 0.078 } else { 0.058 };
        let h: f32 = w*(if horse { 0.87 } else if cat { 0.97 } else { 1.12 });
        let open = 1-0.88*blink;
        let scale = v(w,h*open,0.419*w*(1-0.73*blink));
        let pull: f32 = if horse { -0.21 } else { -0.095 };
        spot(s,c,socket,str("Rim",label),c.rim,float3_0,scale);
        spot(s,c,socket,str("Iris",label),c.iris,v(pull*side,-0.063,0.525)*scale,
             scale*v(0.794,0.79,0.627));
        let pupil = v(1.43*pull*side,0.055,0.782);
        spot(s,c,socket,str("Eye",label),c.eye,pupil*scale,
             scale*v(if cat { 0.411 } else { 0.647 },0.686,0.592));
        spot(s,c,socket,str("Catchlight",label),c.glint,(pupil+v(-0.174,0.253,0.477))*scale,
             v(0.183,0.185,0.11)*w*open);
        spot(s,c,socket,str("Gleam",label),c.glint,(pupil+v(0.179,-0.319,0.44))*scale,
             v(0.078,0.083,0.061)*w*open);
        if !horse {
            let px = if cat { 0.184*side } else { 0.163*side };
            let brow = trace(kind,v(px,0.154,0.1),v(0,0,1));
            let ink = if cat { c.fur } else { c.glint };
            spot(s,c,head,str("Brow",label),ink,brow,v(0.042,0.016,0.009),
                 mul(face_normal(kind,brow),roll(-0.213*side)));
        }
    }
}

fn muzzle_details(s: Scene&, head: i64, c: Palette, kind: i64) {
    if kind == HORSE {
        for side in [-1,1] {
            let p = trace(kind,v(0,-0.224,0.362),v(side*0.68,0,0.73));
            spot(s,c,head,if side > 0 { "NostrilL" } else { "NostrilR" },c.rim,p,
                 v(0.018,0.029,0.006),mul(face_normal(kind,p),roll(-0.35*side)));
        }
    } else {
        let cat = kind == CAT;
        let y: f32 = if cat { -0.029 } else { -0.011 };
        let nose = trace(kind,v(0,y,0.196),v(0,0,1));
        var m = Mesh {};
        uv_sphere(m,1,36,22);
        for &p in m.positions { p.x *= 1+0.38*p.y; }
        recompute_normals(m);
        let r = if cat { v(0.044,0.032,0.024) } else { v(0.091,0.065,0.061) };
        mount(s,head,"Nose",add_mesh(s,m),if cat { c.rose } else { c.eye },nose,pitch(-0.27),r);
        for side in [-1,1] {
            for j in 3 {
                let x: f32 = if cat { 0.103+0.012*j } else { 0.098+0.011*j };
                let dot0 = trace(kind,v(side*x,-0.068+0.017*(j%2),0.246),v(0,0,1));
                spot(s,c,head,str("Freckle",side,j),c.fur,dot0,rgb(if cat { 0.006 } else { 0.007 }));
            }
        }
        let points = spline([nose,v(0,y-0.056,nose.z-0.007),v(0,y-0.074,nose.z-0.036)],6,false);
        var stripe = Mesh {};
        sweep(stripe,points,0.006,9,true);
        mount(s,head,"Philtrum",add_mesh(s,stripe),c.rim,float3_0);
    }
    // Roll the upturned corners into the outer cheek.
    var smile: SweepPoint[>..] = [];
    for i in 49 {
        let u: f32 = i/24.0-1;
        let yaw0: f32 = u*(if kind == CAT { 0.94 } else if kind == HORSE { 1.47 } else { 1.42 });
        let axis = v(trig::sin(yaw0),0,trig::cos(yaw0));
        let b = if kind == CAT { v(0,-0.094-0.037*abs(u)+0.048*u*u,0.222) }
                else if kind == DOG { v(0,-0.102-0.084*abs(u)+0.106*u*u,0.248) }
                else { v(0,-0.317+0.02*u*u,0.318) };
        let p = trace(kind,b,axis);
        smile.push(SweepPoint { p,0.009*sqrt(1-0.997*u*u) });
    }
    var curve = Mesh {};
    sweep(curve,smile,9,true);
    mount(s,head,"Smile",add_mesh(s,curve),c.rim,float3_0);
}
// Lipped outer shell and a recessed, warm inner ear on the same ring.
fn ear_section(s: Scene&, profile: const float2[:], cat: bool) -> i32 {
    var m = Mesh {};
    lathe(m,profile,32);
    let k: f32 = if cat { 0.63 } else { 0.25 };
    let bend: f32 = if cat { 0 } else { 0.12 };
    for &p,i in m.positions {
        let n = m.normals[i];
        let w = 1+k*p.z;
        // Apply the inverse transpose of both the taper and the forward bend.
        let y = -n.z+k*p.x*n.x/w+2*bend*p.z*n.y;
        m.normals[i] = normalize(v(n.x/w,y,n.y));
        p = v(p.x*w,-p.z,p.y+bend*p.z*p.z);
    }
    add_mesh(s,m)
}

fn ears(s: Scene&, head: i64, c: Palette, kind: i64, take: const Take&) {
    if kind == DOG {
        // The brown ears are much heavier at the rounded tip. The top
        // folds out from the skull and the bottom flicks on each stride.
        for i in 2 {
            let side: f32 = 1-2*i;
            var m = Mesh {};
            uv_sphere(m,1,32,26);
            for &p in m.positions {
                let x = p.x;
                let down = (1-p.y)*0.5;
                p.x = x*0.058+side*(0.14*fade(down,0.0,0.46)-0.055*down);
                p.z = p.z*(0.115+0.048*down)-0.145*down;
                p.y = 0.083-0.408*down;
            }
            recompute_normals(m);
            let turn = take.ears[i];
            mount(s,head,if i == 0 { "EarL" } else { "EarR" },add_mesh(s,m),c.fur,
                  v(0.207*side,0.156,0.092),turn);
        }
        return;
    }
    let cat = kind == CAT;
    let rim = ear_section(s,[float2 { 0,-0.48 },float2 { 0.6,-0.4 },float2 { 0.84,-0.3 },
        float2 { 0.978,-0.14 },float2 { 1,0.038 },float2 { 0.98,0.163 },float2 { 0.932,0.263 },
        float2 { 0.861,0.302 },float2 { 0.779,0.274 },float2 { 0.725,0.193 }],cat);
    let lining = ear_section(s,[float2 { 0.725,0.193 },float2 { 0.681,0.098 },float2 { 0.54,0.008 },
        float2 { 0.39,-0.038 },float2 { 0,-0.079 }],cat);
    for i in 2 {
        let side: f32 = 1-2*i;
        let label = if i == 0 { "L" } else { "R" };
        let turn = take.ears[i];
        let origin = if cat { v(0.185*side,0.256,0.083) } else { v(0.089*side,0.161,0.027) };
        let size = if cat { v(0.122,0.204,0.119) } else { v(0.049,0.129,0.063) };
        let ear = add_node(s,head,Transform { origin,turn },str("Ear",label));
        mount(s,ear,str("RimEar",label),rim,c.fur,float3_0,floatq_identity,size);
        mount(s,ear,str("Shell",label),lining,c.lining,float3_0,floatq_identity,size);
    }
}

fn whiskers(s: Scene&, head: i64, c: Palette) {
    var hairs = Mesh {};
    for side in [-1,1] {
        for j in 3 {
            var points: SweepPoint[>..] = [];
            for i in 13 {
                let t: f32 = i/12.0;
                let p = v((0.089+t*(0.318+0.041*(j%2)))*side,
                           -0.074+0.011*j+0.049*t*(j-0.7)-0.057*t*t,0.357+t*(0.078+0.019*j));
                points.push(SweepPoint { p,0.005-0.0044*t });
            }
            sweep(hairs,points,6,true);
        }
    }
    mount(s,head,"Whiskers",add_mesh(s,hairs),c.glint,float3_0);
}

fn mane(s: Scene&, head: i64, neck: i32, h: f32, c: Palette, take: const Take&) {
    // Keep an unbroken crest under the swept locks even when the neck
    // reaches forward and the head counter-rotates.
    var hair = Mesh {};
    var crest: SweepPoint[>..] = [];
    for i in 17 {
        let t: f32 = i/16.0;
        let root0 = lerp(v(0,0.489,0.288),v(0,0.05,-0.091),t);
        crest.push(SweepPoint { root0,0.07+0.038*trig::sin(PI*t) });
    }
    sweep(hair,crest,20,true);
    for j in 10 {
        let f: f32 = j/9.0;
        let root0 = lerp(v(0,0.514,0.254),v(0,0.097,-0.134),f);
        let variation = trig::sin(2.35*(j as f32));
        var points: SweepPoint[>..] = [];
        for i in 14 {
            let t: f32 = i/13.0;
            let x = -(0.176+0.011*variation)*sq(t);
            let lift = (0.104+0.009*variation)*trig::sin(t*3.21)-(0.12+0.026*variation)*t*t;
            let p = root0+v(x,lift,-0.217*t+(0.076+0.017*variation)*t*t);
            points.push(SweepPoint { p,(0.069-0.065*t*t)*(1-0.21*f) });
        }
        sweep(hair,points,12,true);
    }
    mount(s,neck,"Mane",add_mesh(s,hair),c.fur,float3_0,floatq_identity,rgb(h));
    var fringe = Mesh {};
    for j in [-1,0,1] {
        var points: SweepPoint[>..] = [];
        for i in 16 {
            let t: f32 = i/15.0;
            let p = v(j*0.029+0.106*t*t,0.158+0.041*trig::sin(t*3.72)-0.118*t*t,0.016+0.227*t);
            points.push(SweepPoint { p,(0.037+0.016*trig::sin(4*t))*(1-0.88*t*t) });
        }
        sweep(fringe,points,10,true);
    }
    mount(s,head,"Forelock",add_mesh(s,fringe),c.fur,float3_0,take.fringe);
}

fn portrait(s: Scene&, kind: i64, ids: quad::Ids, h: f32, t: f32, take: const Take&) {
    let head = add_node(s,ids.head,Transform { scale:rgb(h) },"Portrait");
    let c = colors(s,kind);
    let blink = fade(min(abs(t-0.87),abs(t-3.18)),0.081,0.009);
    eyes(s,head,c,kind,blink);
    muzzle_details(s,head,c,kind);
    ears(s,head,c,kind,take);
    if kind == CAT { whiskers(s,head,c); }
    if kind == HORSE { mane(s,head,ids.neck,h,c,take); }
}

fn show(s: Scene&, m: const Mesh&, binding: const weights::Binding&, actor: const rig::Skeleton&, shape: quad::Shape) {
    let names = quad::labels(shape);
    for &joint,i in actor.joints {
        let pose0 = rig::combine(joint.bind,joint.delta);
        assert(add_node(s,joint.parent,Transform { pose0.translation,pose0.rotation },names[i]) == i);
    }
    let fur = finish(s,"Markings",float3_1);
    let issue = rig::attach(s,actor,m,binding.weights,fur,"Coat");
    if issue != "" { fail(issue); }
}
