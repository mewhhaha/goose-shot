// Sighthound. Shape the coat over the measured, pre-bent skeleton in
// shoulder heights. Front is +Z. The top line and the sternum have
// different profiles, with a much shallower abdomen behind the ribs.
namespace footfall;
import .footfall;
import shot from "../src";

fn dog_ribs(pos: float3) -> f32 {
    let factor = 1+0.992*(1-fade(pos.y,0.675,1.001));
    let p = v(pos.x*factor,pos.y,pos.z);
    let croup = oval(p-v(0,0.997,-0.525),v(0.167,0.157,0.228));
    let back = oval(p-v(0,1.016,-0.154),v(0.128,0.153,0.537));
    let deep = oval(p-v(0,0.905,0.317),v(0.156,0.263,0.367));
    let taper = oval(p-v(0,0.968,0.139),v(0.146,0.194,0.381));
    let chest = oval(p-v(0,0.929,0.506),v(0.127,0.217,0.203));
    let flank = add(add(croup,back,0.052),taper,0.058);
    add(flank,add(deep,chest,0.05),0.045)
}

// An oval muscle aligned with its two attachment points.
fn dog_muscle(p: float3, a: float3, b: float3, width: f32, depth: f32) -> f32 {
    let n = unit(b-a);
    let rel = p-(a+b)*0.5;
    let x = unit(cross(n,v(0,0,1)));
    let q = v(dot(rel,x),dot(rel,n),dot(rel,cross(x,n)));
    oval(q,v(width,length(b-a)*0.5,depth))
}

// Four long, low toes with their own nails ahead of one pad, like a hare's
// foot. The inner pair reaches farther. The outer pair sits back and turns out.
const dog_toes = [v(-0.050,0,0.116),v(-0.0190,0,0.152),v(0.0190,0,0.152),v(0.050,0,0.116)];

// The foot narrows at the joint, clears the ground behind the pad and
// flattens towards the tips, so the leg rests on toes and not on a stump.
fn dog_paw(p: float3, web: f32) -> f32 {
    let heel = oval(p-v(0,-0.018,0.002),v(0.043,0.036,0.041));
    var d = add(heel,link(p,v(0,0.022,-0.004),v(0,-0.026,0.066),0.040,0.032),0.020);
    d = add(d,oval(p-v(0,-0.054,0.044),v(0.043,0.022,0.046)),0.016);
    if web > 0 { return add(d,oval(p-v(0,-0.040,0.084),v(0.068,0.034,0.108)),web); }
    for tip in dog_toes {
        let base = v(tip.x*0.55,-0.018,tip.z*0.26);
        // A low knuckle in front of the pad and a round tip below it.
        let knuckle = v(tip.x*0.98,-0.027,tip.z*0.70);
        let end = v(tip.x*1.07,-0.051,tip.z+0.006);
        let toe = add(link(p,base,knuckle,0.025,0.0235),link(p,knuckle,end,0.0235,0.0215),0.006);
        let nail = link(p,end+v(0,0.005,0.012),end+v(tip.x*0.06,-0.013,0.040),0.0085,0.0036);
        d = add(d,add(toe,nail,0.002),0.004);
    }
    d
}

// From the wrist to the toes a greyhound's front foot is one slim piece that
// lies along the ground. Sculpt it in that position. Compact toes carry on
// its line and taper to the nails.
const dog_fingers = [v(-0.036,0,0.092),v(-0.0135,0,0.118),v(0.0135,0,0.118),v(0.036,0,0.092)];

fn dog_forepaw(p: float3, web: f32) -> f32 {
    var d = link(p,v(0,0.002,-0.024),v(0,-0.005,0.046),0.034,0.030);
    // A broad central pad and four slightly staggered toe pads share
    // the floor. Keep the webs and nail tips clear of the contact patches.
    let palm_pad = oval(p-v(0,-0.024,0.006),v(0.049,0.023,0.061));
    d = add(d,palm_pad,0.010);
    if web > 0 { return add(d,oval(p-v(0,-0.014,0.074),v(0.052,0.030,0.065)),0.4*web); }
    for tip in dog_fingers {
        let base = v(tip.x*0.55,-0.002,tip.z*0.20);
        let knuckle = v(tip.x*0.98,-0.005,tip.z*0.64);
        let end = v(tip.x*1.05,-0.019,tip.z+0.002);
        var toe = add(link(p,base,knuckle,0.024,0.0215),link(p,knuckle,end,0.0215,0.0160),0.006);
        let cushion = oval(p-v(tip.x*1.035,-0.026,tip.z-0.013),v(0.018,0.018,0.023));
        toe = add(toe,cushion,0.006);
        let nail = link(p,end+v(0,0.004,0.010),end+v(tip.x*0.05,-0.006,0.031),0.0082,0.0045);
        d = add(d,add(toe,nail,0.004),0.007);
    }
    d
}

// Join two muscles with a shallow groove between them.
fn dog_seam(a: f32, b: f32) -> f32 { add(a,b,0.010) }

// The blade, the triceps behind it and the biceps in front.
fn dog_arm(p: float3, top: float3, knee: float3) -> float3 {
    let blade = dog_muscle(p,top+v(0.006,0.170,-0.040),top+v(0.016,-0.065,0.070),0.066,0.066);
    let triceps = dog_muscle(p,top+v(0.008,0.100,-0.135),knee+v(0.004,-0.022,-0.020),0.084,0.098);
    let biceps = dog_muscle(p,top+v(0.012,0.020,0.092),knee+v(0,-0.060,0.030),0.066,0.064);
    v(blade,triceps,biceps)
}

// The rump over the hip, and the front and back of the thigh.
fn dog_thigh(p: float3, top: float3, knee: float3) -> float3 {
    let rump = dog_muscle(p,top+v(-0.040,0.165,-0.020),top+v(0.020,-0.090,-0.070),0.094,0.130);
    let front_thigh = dog_muscle(p,top+v(0.000,0.090,0.040),knee+v(0.002,0.020,-0.004),0.088,0.096);
    let back_thigh = dog_muscle(p,top+v(-0.004,0.070,-0.130),knee+v(0.004,-0.075,-0.085),0.088,0.104);
    v(rump,front_thigh,back_thigh)
}

// Where two of those muscles meet under the skin, 0 to 1.
fn dog_groove(m: float3) -> f32 {
    var out: f32 = 0;
    for pair in [float2 { m.x,m.y },float2 { m.y,m.z },float2 { m.x,m.z }] {
        let near = 1-fade(max(pair.x,pair.y),0.012,0.045);
        out = max(out,near*(1-fade(abs(pair.x-pair.y),0.002,0.020)));
    }
    out
}

// Blade, arm and thigh carry separate muscles that taper into tendons
// above the carpus and the hock. The shafts below keep the thickness of
// bone, tendon and skin down to the toes.
fn dog_leg(p: float3, a: const Pattern&, front: bool, web: f32) -> f32 {
    let limb = a.ids.legs[if front { 0 } else { 2 }];
    let hip = a.point[limb.root];
    let knee = a.point[limb.bend];
    let ankle = a.point[limb.ankle];
    let foot = a.point[limb.foot];
    let top = hip-v(0.023,0,0);
    var d = link(p,top,knee,0.091,if front { 0.060 } else { 0.066 });
    if front {
        let m = dog_arm(p,top,knee);
        d = add(d,dog_seam(dog_seam(m.x,m.y),m.z),0.020);
    } else {
        let m = dog_thigh(p,top,knee);
        d = add(d,dog_seam(dog_seam(m.x,m.y),m.z),0.020);
    }
    // Forearm or shank: a belly of muscle high up, tendons lower down.
    let shaft = link(p,knee,ankle,if front { 0.055 } else { 0.062 },if front { 0.041 } else { 0.038 });
    if front {
        let extensor = dog_muscle(p,knee+v(0.006,0.035,0.020),lerp(knee,ankle,0.80)+v(0.004,0,0.012),0.052,0.054);
        let flexor = dog_muscle(p,knee+v(0.000,0.030,-0.016),lerp(knee,ankle,0.84)+v(0,0,0.002),0.049,0.046);
        d = add(d,add(shaft,dog_seam(extensor,flexor),0.016),0.022);
    } else {
        let calf = dog_muscle(p,knee+v(0.002,0.050,-0.085),lerp(knee,ankle,0.72)+v(0,0.030,-0.030),0.060,0.078);
        let shin = dog_muscle(p,knee+v(0.004,-0.020,-0.012),lerp(knee,ankle,0.74)+v(0.002,0,0.010),0.050,0.052);
        let cord = link(p,lerp(knee,ankle,0.50)+v(0,0.022,-0.038),ankle+v(0,0.026,-0.036),0.028,0.025);
        d = add(d,add(add(shaft,dog_seam(calf,shin),0.016),cord,0.020),0.022);
    }
    let spur = if front { 0.012 } else { 0.040 };
    let heel = oval(p-ankle+v(0,-0.006,spur*0.5),if front { v(0.044,0.050,0.046) } else { v(0.047,0.058,0.066) });
    let joint = add(heel,link(p,ankle,foot,if front { 0.043 } else { 0.041 },0.040),0.030);
    if front {
        let palm = link(p,ankle+v(0,-0.004,-0.006),foot+v(0,0.005,-0.060),0.031,0.035);
        d = add(d,palm,0.010);
    }
    d = add(d,joint,0.034);
    if p.y < 0.26 {
        let paw = if front { dog_forepaw(p-foot,web) } else { dog_paw(p-foot,web) };
        d = add(d,paw,0.020);
    }
    d
}

// Long, tapered face with a shallow stop, a cheekbone behind each eye
// and a narrower lower jaw. Coordinates are local to the head joint.
fn dog_skull(p: float3) -> f32 {
    let cranium = oval(p-v(0,-0.007,0.118),v(0.094,0.105,0.145));
    let cheek = oval(p-v(0.048,-0.045,0.155),v(0.052,0.073,0.092));
    let brow = oval(p-v(0.057,0.011,0.211),v(0.036,0.035,0.058));
    let brain = add(add(cranium,cheek,0.019),brow,0.013);
    let bridge = link(p,v(0,-0.03,0.214),v(0,-0.091,0.431),0.074,0.042);
    let muzzle = oval(p-v(0.021,-0.111,0.383),v(0.038,0.042,0.092));
    let chin = link(p,v(0,-0.081,0.171),v(0,-0.155,0.4),0.059,0.032);
    add(brain,add(add(bridge,muzzle,0.016),chin,0.014),0.03)
}

fn dog_shape(pos: float3, a: const Pattern&, web: f32 = 0) -> f32 {
    let p = v(abs(pos.x),pos.y,pos.z);
    let head = a.point[a.ids.head];
    var d = dog_ribs(p);
    if p.z > 0.18 {
        let nape = link(p,v(0,1.018,0.485),head+v(0,-0.006,0.094),0.154,0.085);
        let neck = link(p,v(0,0.939,0.533),head+v(0,-0.062,0.085),0.148,0.082);
        d = add(d,add(nape,neck,0.042),0.051);
        if p.z > head.z-0.166 { d = add(d,dog_skull(p-head),0.032); }
    }
    if p.z < -0.5 { d = add(d,brush(p,a),0.036); }
    if p.y < 1.28 { d = add(d,dog_leg(p,a,p.z > 0,web),0.034); }
    sdf::smooth_intersect(d,-p.y,0.008)
}

const dog_fawn = float3 { 0.474,0.222,0.093 };
const dog_pale = float3 { 0.852,0.769,0.666 };
const dog_seal = float3 { 0.04,0.022,0.017 };

fn dog_coat(pos: float3, a: const Pattern&) -> float3 {
    let p = v(abs(pos.x),pos.y,pos.z);
    let q = p-a.point[a.ids.head];
    let grain = 0.013*trig::sin(35*p.z+19*pos.x)+0.01*trig::sin(47*pos.x-22*p.y);
    let ridge = fade(p.y+grain-0.078*trig::cos(5*p.z),0.859,1.244);
    var c = lerp(dog_fawn,v(0.202,0.079,0.039),ridge);
    let saddle = fade(p.y-0.091*p.x+grain,0.955,1.128);
    let fleck = trig::sin(83*p.z+19*p.y+97*grain)*0.023+0.034*trig::sin(63*p.y+21*p.z);
    c *= 1+fleck*saddle;
    let blade = 1-fade(abs(p.z-0.665*p.y+0.086+grain*0.33),0.033,0.092);
    c = lerp(c,dog_seal,0.236*blade*fade(p.x,0.114,0.223)*fade(p.y,0.53,0.912));
    let rump = 1-fade(abs(p.z-0.467+1.105*p.y+grain*0.43),0.029,0.119);
    let flank = fade(p.x,0.15,0.233)*fade(-p.z,0.285,0.386);
    c *= 1+flank*(0.262*rump-0.225);
    let ankle = 1-fade(abs(p.y-0.31+grain),0.04,0.098);
    c = lerp(c,dog_seal,0.194*ankle);
    let belly = fade(0.865-p.y-0.103*trig::sin(p.z*4)-p.x*0.82,0.002,0.077);
    c = lerp(c,v(0.68,0.414,0.216),belly*fade(p.z,-0.55,-0.33)*fade(p.y,0.23,0.48));
    // Short hair shows the seams between the muscles.
    if p.y > 0.5 && p.x > 0.12 {
        let limb = a.ids.legs[if p.z > 0 { 0 } else { 2 }];
        let top = a.point[limb.root]-v(0.023,0,0);
        let m = if p.z > 0 { dog_arm(p,top,a.point[limb.bend]) } else { dog_thigh(p,top,a.point[limb.bend]) };
        c *= 1-0.42*dog_groove(m);
    }
    let bib = fade(p.z-1.16*(p.y-0.84)+grain,0.467,0.508)*(1-fade(p.x,0.061,0.124));
    c = lerp(c,dog_pale,bib*fade(p.y,0.59,0.73));
    // Paler towards the toes, without a hard edge.
    c = lerp(c,v(0.62,0.40,0.235),0.75*(1-fade(p.y+grain,0.05,0.30)));
    if p.y < 0.1 {
        let foot = a.ids.legs[if p.z > 0 { 0 } else { 2 }].foot;
        let toe = p-a.point[foot];
        let rise: f32 = if p.z > 0 { 0.034 } else { 0 };
        var claw: f32 = 0;
        for tip in (if p.z > 0 { dog_fingers } else { dog_toes }) {
            let nail = link(toe,v(tip.x*1.07,rise-0.048,tip.z+0.025),v(tip.x*1.13,rise-0.065,tip.z+0.048),0.0095,0.0065);
            claw = max(claw,1-fade(nail,0,0.003));
        }
        let split = 1-fade(min(abs(toe.x),abs(abs(toe.x)-0.036)),0.001,0.007);
        let paw_pad = 1-fade(p.y,0.003,0.013);
        let toe_shade = max(0.9*claw,0.42*split*fade(toe.z,0.070,0.125));
        c = lerp(c,dog_seal,max(toe_shade,0.67*paw_pad));
    }
    if p.z < -0.72 {
        let tail = lerp(v(0.245,0.098,0.052),dog_seal,fade(p.y-p.z*0.66,1.419,1.52));
        c = lerp(c,lerp(tail,dog_pale,fade(-p.z+grain,1.313,1.341)),fade(-p.z,0.723,0.865));
    }
    if q.z > -0.071 {
        let mask = fade(q.z+0.032*trig::sin(q.y*13)+grain,0.104,0.301);
        let blaze = (1-fade(abs(pos.x+grain*0.28),0.007,0.023))*fade(q.y+0.45*q.z,0.084,0.121);
        let brow = 1-fade(length((q-v(0.078,0.002,0.241))/v(0.046,0.049,0.069)),0.47,1.45);
        let shade = lerp(dog_fawn,dog_seal,max(mask,brow));
        let white = max(blaze,1-fade(q.y+0.161*q.z,-0.102,-0.081));
        c = lerp(c,lerp(shade,dog_pale,white),fade(q.z,-0.061,0.155));
    }
    c
}

// Follow the bent stifle closely through the airborne extension. Bias
// the blend without changing joint rankings inside each chain, leaving
// fully rigid ends and the centreline of the belly untouched.
fn dog_follow(w: rig::Weights&, ids: quad::Ids, bias: f32) {
    var limb: f32 = 0;
    for influence in w.links {
        if influence.joint >= ids.legs[0].root { limb += influence.weight; }
    }
    for &influence in w.links {
        let target: f32 = if influence.joint >= ids.legs[0].root { 1 } else { 0 };
        influence.weight *= 1+bias*(target-limb);
    }
}

const dog_flat: f32 = -1.35; // wrist bend that lays the front foot down

// Undo the blend that lays the feet down, point by point, so that the
// skinned foot comes back exactly as it was modelled.
fn dog_stand(m: Mesh&, binding: const weights::Binding&, model: const rig::Skeleton&, actor: const rig::Skeleton&,
             floor: f32, height: f32) {
    var lay: float4x4[>..] = [];
    for &j,i in actor.joints {
        let turn = mul(model.joints[i].world.rotation,conjugate(j.world.rotation));
        let shift = model.joints[i].world.translation-rotate(turn,j.world.translation);
        lay.push(asset::matrix(Transform { shift,turn }));
    }
    for &p,i in m.positions {
        // The joint that holds a sole does not move between the two.
        var free: f32 = 0;
        for link in binding.weights[i].links {
            if length_sq(xyz(lay[link.joint][3])) > 1e-10 { free += link.weight; }
        }
        if free == 0 { continue; }
        // The pad stays flat. Give the skin behind it progressively
        // more room to turn down as the wrist takes weight.
        p.y = max(p.y,floor+max(0.0001,free*(0.014+0.081*free))*height);
        let mix,ok = rig::blended(binding.weights[i],lay);
        assert(ok);
        let t = to3x3(mix);
        let q = p-xyz(mix[3]);
        let n = cross(t[1],t[2]);
        let volume = dot(t[0],n);
        assert(volume > 0.01);
        p = v(dot(n,q),dot(cross(t[2],t[0]),q),dot(cross(t[0],t[1]),q))/volume;
    }
}

fn dog_sculpt(m: Mesh&, binding: weights::Binding&, actor: const rig::Skeleton&, shape: quad::Shape,
              ids: quad::Ids) {
    // Model the front feet lying flat, as they do under load, and bind that
    // skin. The standing mesh follows from it at the end.
    var flat = shape;
    flat.fore.ratio = dog_flat;
    var model = rig::Skeleton {};
    let _,issue = quad::build(model,flat);
    if issue != "" { fail(issue); }
    var a = pattern(model,shape,ids,v(0,-0.068,-0.217));
    for &p,i in a.brush {
        let t = (i as f32)/16;
        p.radius = 0.055-0.045*t+0.006*t*t;
    }
    let grid = sdf::Grid { cells:int3 { 50,104,197 },lipschitz:1.75 };
    sdf::surface(m,v(-0.354,-0.032,-1.571),v(0.354,1.532,1.394),grid) { p => dog_shape(p,a,mitten) };
    smooth(m);
    carve_paws(m,a,0.12,0.32) { p => dog_shape(p,a) };
    for &p in m.positions {
        let c = dog_coat(p,a);
        m.colors.push(float4 { c.x,c.y,c.z,1 });
        p = shape.origin+p*shape.fore.height;
    }
    recompute_normals(m);
    // The sighthound's deep breastbone hangs below the elbows. Fit its
    // envelope against the ribcage while the outside legs keep their own
    // bind positions. The rendered coat retains the full depth.
    var fit = Mesh {};
    fit.faces.append(m.faces);
    for pos in m.positions {
        let q = (pos-shape.origin)/shape.fore.height;
        let breast = (1-fade(abs(q.x),0.0,0.125))*fade(q.z,0.03,0.18)*fade(q.y,0.3,0.62);
        fit.positions.push(pos+v(0,max(0.0,0.868-q.y)*shape.fore.height*breast,0));
    }
    let skin = weights::StrideFit { bend_width:0.38,fore_ankle:0.18,fore_ball:0.088,taper_offset:-0.07,taper_scale:1.04 };
    let problem = weights::quadruped(binding,model,ids,flat,fit,weights::Settings {},[],[],0.36,45,true,skin);
    if problem != "" { fail(problem); }
    assert(binding.unmapped == 0);
    // Ease a little length into the forearm between the foot and elbow.
    for &p,i in m.positions {
        let q = (p-shape.origin)/shape.fore.height;
        // Behind, hold the whole leg. In front, only the forearm, so that
        // the armpit can still fold.
        dog_follow(binding.weights[i],ids,if q.z <= 0 { 0.82 } else { 0.37*(1-fade(q.y,0.50,0.70)) });
        let foreleg = fade(q.z,0.04,0.24)*(1-fade(q.z,0.586,0.76));
        let arm = fade(q.y,0.093,0.358)*(1-fade(q.y,0.81,1.14));
        p.y += 0.032*(2*fade(q.y,0.307,0.90)-1)*foreleg*arm*shape.fore.height;
    }
    dog_stand(m,binding,model,actor,shape.origin.y,shape.fore.height);
    recompute_normals(m);
}

// Follow the cheek behind the orbital ridge and around the tapering jaw.
fn dog_width(y: f32, z: f32) -> f32 {
    var lo: f32 = 0;
    var hi: f32 = 0.121;
    for i in 16 {
        let x = (lo+hi)*0.5;
        if dog_skull(v(x,y,z)) < 0 { lo = x; } else { hi = x; }
    }
    hi
}

fn dog_eyes(s: Scene&, head: i64, c: Palette, blink: f32) {
    let light = finish(s,"Amber",v(0.095,0.036,0.013),0.351);
    let dark = finish(s,"Lash",v(0.012,0.006,0.005),0.52);
    var lid = Mesh {};
    uv_sphere(lid,1,32,20);
    for &p in lid.positions { p.y *= 1-0.64*sq(p.x); }
    recompute_normals(lid);
    let lid_mesh = add_mesh(s,lid);
    for i in 2 {
        let side: f32 = 1-2*i;
        let label = if i == 0 { "L" } else { "R" };
        let y: f32 = -0.003;
        let z: f32 = 0.243;
        let q = mul(yaw(0.885*side),roll(0.237*side));
        let p = v((dog_width(y,z)-0.0097)*side,y,z);
        let socket = add_node(s,head,Transform { p,q },str("Orbit",label));
        let size = v(1,1-0.892*blink,1-0.622*blink);
        mount(s,socket,str("Rim",label),lid_mesh,dark,float3_0,floatq_identity,v(0.029,0.017,0.009)*size);
        let center = v(-0.0026*side,-0.0004,0.0048)*size;
        spot(s,c,socket,str("Iris",label),light,center,v(0.016,0.013,0.0062)*size);
        spot(s,c,socket,str("Eye",label),c.eye,center+v(-0.0016*side,0.0015,0.0042)*size,
             v(0.0112,0.0105,0.0031)*size);
        spot(s,c,socket,str("Catchlight",label),c.glint,center+v(-0.004,0.006,0.0069)*size,
             v(0.0019,0.0016,0.0012)*(1-0.92*blink));
    }
}

// Rose ears. The outer edge rolls down around a narrow crease, then
// the two layers meet at the swept-back point.
fn dog_ears(s: Scene&, head: i64, take: const Take&) {
    let leather = finish(s,"EarLeather",float3_1);
    for i in 2 {
        let side: f32 = 1-2*i;
        var ear = Mesh {};
        uv_sphere(ear,1,40,28);
        for &p in ear.positions {
            let t = (1-p.z)*0.5;
            let u = p.x*side;
            let crest = trig::sin(PI*t);
            let bend = 1.92*u+0.524;
            let crease = (1-fade(abs(u-0.246),0.012,0.368))*crest;
            let r = (0.034*(1-0.42*t)+0.008*p.y)*(1-0.48*crease);
            let x = side*(0.03*crest+0.022*t+r*trig::sin(bend));
            let y = 0.021*crest-0.013*t+r*trig::cos(bend)-0.019-0.003*u;
            let z = 0.022-0.17*t;
            let inside = fade(-p.y,-0.11,0.54);
            let skin = lerp(v(0.121,0.054,0.023),dog_seal,fade(t,0.034,0.608));
            let rim = fade(abs(u),0.59,0.93);
            let warm = lerp(skin,v(0.143,0.035,0.018),inside);
            let tone = lerp(warm,v(0.348,0.209,0.134),0.47*rim)*(1-0.684*crease);
            ear.colors.push(float4 { tone.x,tone.y,tone.z,1 });
            p = v(x,y,z);
        }
        recompute_normals(ear);
        mount(s,head,if i == 0 { "EarL" } else { "EarR" },add_mesh(s,ear),leather,
              v(0.056*side,0.041,0.132),take.ears[i]);
    }
}

fn dog_nose(s: Scene&, head: i64, c: Palette) {
    let nose = finish(s,"Leather",v(0.015,0.012,0.011),0.323);
    let mouth = finish(s,"Lip",v(0.024,0.009,0.007),0.56);
    let dark = finish(s,"Nares",v(0.002,0.001,0.001),0.66);
    var m = Mesh {};
    uv_sphere(m,1,48,36);
    for &p in m.positions {
        let d = length(float2 { (abs(p.x)-0.55)/0.341,(p.y-0.01)/0.298 });
        let pit = (1-fade(d,0.11,1))*fade(p.z,0.38,0.729);
        p.x *= 1+0.217*p.y;
        p.z *= 1-0.135*p.z-0.079*p.y;
        p.z -= 0.151*pit;
    }
    recompute_normals(m);
    let tip = v(0,-0.091,0.459);
    mount(s,head,"Nose",add_mesh(s,m),nose,tip,pitch(-0.268),v(0.042,0.029,0.033));
    for i in 2 {
        let side: f32 = 1-2*i;
        let label = if i == 0 { "L" } else { "R" };
        let q = mul(yaw(0.57*side),roll(0.256*side));
        spot(s,c,head,str("Nostril",label),dark,tip+v(0.0225*side,0.0056,0.0206),
             v(0.011,0.0071,0.0032),q);
        var edge: SweepPoint[>..] = [];
        for j in 35 {
            let t: f32 = j/34.0;
            let z = 0.199+0.243*t;
            let y = -0.103-0.048*t-0.004*trig::sin(PI*t)+0.003*trig::sin(2.5*PI*t);
            let x = dog_width(y,z)-0.0009;
            edge.push(SweepPoint { v(x*side,y,z),0.0052-0.003*sq(2*t-1) });
        }
        var curve = Mesh {};
        sweep(curve,edge,8,true);
        mount(s,head,str("Lip",label),add_mesh(s,curve),mouth,float3_0);
        for j in 4 {
            let z: f32 = 0.356+0.016*j;
            let y: f32 = -0.111-0.012*(j%2)-0.002*j;
            let x = dog_width(y,z)-0.0012;
            spot(s,c,head,str("Follicle",label,j),mouth,v(x*side,y,z),rgb(0.00204));
        }
    }
}

fn dog_portrait(s: Scene&, head: i64, blink: f32, take: const Take&) {
    var m = Mesh {};
    uv_sphere(m,1,24,16);
    let c = Palette { sphere:add_mesh(s,m),
        eye:finish(s,"Pupils",v(0.007,0.004,0.009),0.17),
        glint:finish(s,"Glints",v(1,0.977,0.841),0.2) };
    dog_eyes(s,head,c,blink);
    dog_nose(s,head,c);
    dog_ears(s,head,take);
}
