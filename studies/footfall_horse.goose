// Bay racehorse. Work in bind-space shoulder heights, with +Z forward.
namespace footfall;
import .footfall;
import shot from "../src";

// Rotate a mass about the lateral axis. A positive angle tips the upper
// end of a long muscle forward in the sagittal plane.
fn horse_mass(p: float3, center: float3, radii: float3, angle: f32) -> f32 {
    let q = p-center;
    let c = trig::cos(angle);
    let s = trig::sin(angle);
    oval(v(q.x,c*q.y+s*q.z,c*q.z-s*q.y),radii)
}

fn horse_barrel(p: float3) -> f32 {
    // The sternum hangs well below the tucked flank. Keep a shallow dip
    // in the topline between the high withers and the rounded croup.
    var d = horse_mass(p,v(0,0.927,0.169),v(0.204,0.254,0.442),0.092);
    d = add(d,horse_mass(p,v(0,0.931,-0.149),v(0.182,0.210,0.454),0.181),0.075);
    d = add(d,horse_mass(p,v(0,0.984,-0.467),v(0.195,0.233,0.251),-0.144),0.067);
    let loin = horse_mass(p,v(0,1.053,-0.197),v(0.153,0.105,0.406),0.079);
    let ridge = horse_mass(p,v(0,1.119,0.254),v(0.129,0.113,0.309),-0.240);
    d = add(d,add(loin,ridge,0.04),0.062);
    let breast = horse_mass(p,v(0.074,0.932,0.481),v(0.119,0.193,0.186),0.46);
    add(d,breast,0.075)
}

fn horse_neck(p: float3) -> f32 {
    // The nuchal crest curves away from the straight line joining the
    // withers to the poll. The underside is cut back at the throatlatch.
    let q = p-v(0,0.974,0.492);
    let along = q.y*0.834+q.z*0.552;
    let t = clamp(along/0.690,0,1);
    let hollow = sq(2*t-1);
    let front = q.z*0.834-q.y*0.552+0.062*(1-hollow);
    let side = 0.157-0.087*t+0.011*(1-hollow);
    let depth = 0.228-0.141*t+0.039*(1-hollow);
    let cap = along-clamp(along,0,0.689);
    let column = oval(v(q.x,cap,front),v(side,0.095,depth));
    let tendon = link(p,v(0.111,0.919,0.527),v(0.054,1.458,0.838),0.085,0.039);
    add(column,tendon,0.042)
}

// In this local frame +Y follows the facial ridge towards the nostrils,
// +Z points out of the flat of the forehead. The transform is its inverse.
fn horse_face(p: float3) -> float3 {
    v(p.x,-0.737931*p.y+0.674876*p.z,0.674876*p.y+0.737931*p.z)
}

fn horse_skull(p: float3) -> f32 {
    let q = horse_face(v(abs(p.x),p.y,p.z));
    let poll = oval(q-v(0,0.046,0.004),v(0.079,0.120,0.093));
    let cheek = horse_mass(q,v(0.022,0.119,-0.036),v(0.065,0.109,0.106),0.105);
    var d = add(poll,cheek,0.025);
    let t = clamp((q.y-0.086)/0.247,0,1);
    let bridge = oval(v(q.x,q.y-clamp(q.y,0.086,0.333),q.z-0.034+0.014*t),
                      v(0.071-0.025*t,0.071,0.070-0.019*t));
    let jaw = link(q,v(0.019,0.132,-0.062),v(0.017,0.363,-0.035),0.041,0.027);
    d = add(d,add(bridge,jaw,0.042),0.026);
    let arch = horse_mass(q,v(0.059,0.102,0.050),v(0.025,0.043,0.033),-0.38);
    let ridge = link(q,v(0.062,0.143,0.013),v(0.038,0.263,0.022),0.017,0.011);
    d = add(add(d,arch,0.015),ridge,0.017);
    let muzzle = horse_mass(q,v(0,0.365,0.014),v(0.063,0.064,0.062),-0.16);
    let nostril = oval(q-v(0.040,0.367,0.039),v(0.028,0.040,0.035));
    let chin = horse_mass(q,v(0,0.378,-0.041),v(0.049,0.042,0.033),0.27);
    add(d,add(add(muzzle,nostril,0.017),chin,0.012),0.021)
}

fn horse_hoof(p: float3) -> f32 {
    // Hoof wall slopes forward to the toe. Keep the heel shorter than
    // the front wall, leaving a broad, flat patch for the contact solver.
    let y = p.y+0.085;
    let z = p.z-0.019+0.428*y;
    let width = 0.048-0.099*y;
    let sole = length(float2 { p.x,z*0.865 })-width;
    sdf::smooth_intersect(sole,y-0.063-0.098*z,0.012)
}

fn horse_leg(p: float3, a: const Anatomy&, fore: bool) -> f32 {
    // Match the positive half of the bind to the mirrored surface,
    // independently of the rig's anatomical left/right convention.
    let pair: i64 = if fore { 0 } else { 2 };
    let first = a.ids.legs[pair];
    let chain = if a.point[first.root].x > 0 { first } else { a.ids.legs[pair+1] };
    let knee = a.point[chain.bend];
    let hock = a.point[chain.ankle];
    let foot = a.point[chain.foot];
    let fetlock = foot+v(0,0.071,if fore { -0.037 } else { -0.044 });
    // The flat cannon and the much narrower flexor tendon run in
    // parallel from the carpus / hock to the rounded fetlock.
    let cannon = link(p,hock,fetlock,0.031,0.025);
    let tendon = link(p,hock-v(0,-0.014,0.034),fetlock-v(0,0,0.024),0.015,0.013);
    var d = add(cannon,tendon,0.010);
    d = add(d,oval(p-fetlock,v(0.036,0.044,0.043)),0.012);
    d = add(d,link(p,fetlock,foot-v(0,0.029,0),0.028,0.034),0.010);
    if p.y < 0.16 { d = add(d,horse_hoof(p-foot),0.010); }
    if p.y < 0.28 { return d; }
    if fore {
        let carpus = oval(p-hock-v(0,-0.009,0.004),v(0.047,0.074,0.058));
        let arm = link(p,knee+v(-0.005,-0.016,0.057),hock,0.083,0.046);
        let muscle = horse_mass(p,knee+v(-0.004,-0.102,0.103),v(0.070,0.161,0.094),-0.326);
        let extensor = link(p,knee+v(0.027,-0.114,0.142),hock+v(0.021,0.005,0.033),0.046,0.019);
        let forearm = add(add(arm,muscle,0.022),extensor,0.019);
        d = add(add(d,carpus,0.017),forearm,0.024);
        let blade = horse_mass(p,v(0.128,0.992,0.405),v(0.084,0.241,0.135),-0.537);
        let shoulder = horse_mass(p,v(0.136,0.891,0.479),v(0.074,0.175,0.115),0.302);
        let triceps = horse_mass(p,v(0.134,0.855,0.372),v(0.085,0.165,0.118),0.123);
        d = add(d,add(add(blade,shoulder,0.028),triceps,0.042),0.045);
    } else {
        let joint = horse_mass(p,hock-v(0,-0.012,0.019),v(0.041,0.067,0.048),-0.225);
        let shin = link(p,knee,hock,0.092,0.036);
        let muscle = horse_mass(p,v(0.138,0.623,-0.455),v(0.068,0.166,0.075),0.676);
        let heel = link(p,v(0.147,0.657,-0.538),hock-v(0,-0.043,0.049),0.034,0.016);
        d = add(add(d,joint,0.015),add(add(shin,muscle,0.026),heel,0.024),0.025);
        let thigh = horse_mass(p,v(0.124,0.915,-0.452),v(0.095,0.271,0.176),-0.311);
        let ham = horse_mass(p,v(0.113,0.909,-0.568),v(0.098,0.226,0.133),-0.134);
        let stifle = horse_mass(p,v(0.135,0.770,-0.372),v(0.076,0.162,0.113),-0.409);
        d = add(d,add(add(thigh,ham,0.043),stifle,0.044),0.053);
    }
    d
}

fn horse_tail(p: float3, a: const Anatomy&) -> f32 {
    // Fan out below the short dock and finish in a fine, swept point.
    let widths: f32[5] = [0.048,0.051,0.069,0.070,0.013];
    var d: f32 = 1;
    let q = v(1.19*p.x,p.y,p.z);
    for i in 16 {
        let k = i/4;
        let t = ((i-k*4) as f32)*0.25;
        let r = lerp(widths[k],widths[k+1],t);
        let end = lerp(widths[k],widths[k+1],t+0.25);
        d = min(d,link(q,a.brush[i].center,a.brush[i+1].center,r,end));
    }
    d
}

fn horse_surface(x: float3, a: const Anatomy&) -> f32 {
    let p = v(abs(x.x),x.y,x.z);
    var d: f32 = 1;
    if p.y > 0.435 {
        d = horse_barrel(p);
        if p.z > 0.034 { d = add(d,horse_neck(p),0.079); }
        if p.z > 0.636 { d = add(d,horse_skull(p-a.point[a.ids.head]),0.034); }
    }
    if p.z < -0.548 { d = add(d,horse_tail(p,a),0.041); }
    if p.y < 1.316 { d = add(d,horse_leg(p,a,p.z > 0),0.046); }
    sdf::smooth_intersect(d,-p.y,0.007)
}

// A few irregular flutes run the length of the tail. Vary their phase
// with height to keep the dyed hair lines on the moving, skinned brush.
fn horse_flow(p: float3, a: const Anatomy&) -> float3, f32 {
    if p.z > -0.705 || p.y > 1.03 { return p,0; }
    var z: f32 = a.brush[16].center.z;
    for i in 16 {
        let start = a.brush[i].center;
        let end = a.brush[i+1].center;
        if p.y >= end.y {
            z = lerp(start.z,end.z,clamp((start.y-p.y)/(start.y-end.y),0,1));
            break;
        }
    }
    let angle = trig::atan2(1.19*p.x,p.z-z)+0.40*p.y+0.14*trig::sin(12*p.y);
    let hair = 0.71*trig::sin(6*angle)+0.29*trig::sin(11*angle+3*p.y);
    let strength = fade(-p.z,0.735,0.828)*fade(p.y,0.174,0.292);
    let sway = 0.009*trig::sin(12*p.y)+0.003*trig::cos(24*p.y);
    let offset = v(0.116*p.x*hair+sway,0,0.118*(p.z-z)*hair+0.51*sway);
    return p+strength*offset,strength*hair;
}

const horse_black = float3 { 0.016,0.009,0.009 };
const horse_umber = float3 { 0.084,0.029,0.018 };

fn horse_paint(p: float3, a: const Anatomy&, line: f32) -> float3 {
    let y = p.y;
    let z = p.z;
    let x = abs(p.x);
    let wave = 0.015*trig::sin(34*z+11*p.x)+0.011*trig::sin(55*p.x-22*y);
    let back = fade(y+0.16*x+wave,0.796,1.365);
    var c = lerp(v(0.262,0.081,0.035),v(0.131,0.042,0.018),back);
    let belly = fade(0.773-y-0.037*z-x,0,0.178);
    c = lerp(c,v(0.374,0.156,0.076),belly*0.52);
    c = lerp(c,horse_umber,0.30*fade(y+0.076-x,1.16,1.305));
    // Dark guard hair along the crest meets the longer locks. The root
    // colour stays on the skin when the wind separates the strands.
    let along = clamp(((y-0.974)*0.834+(z-0.492)*0.552)/0.69,0,1);
    let deep = (y-0.974)*0.552-(z-0.492)*0.834;
    let edge = 0.228-0.141*along+0.101*4*along*(1-along);
    let width = 0.044+0.42*wave+0.013*trig::sin(51*along);
    let dark = fade(deep-edge,-0.078,-0.019)*fade(z,0.225,0.302);
    c = lerp(c,horse_black,0.94*dark*(1-fade(x,width*0.41,width)));
    // Marbled dapples belong mostly to the shoulder and the haunch.
    // The finer hair stays dark in the furrow under each muscle.
    let dapple = texture::noise(p*16+v(0,0.37,0),377);
    let coat = texture::noise(p*v(29,43,33),61);
    let gild = fade(x,0.11,0.19)*fade(abs(z),0.108,0.39)*fade(y,0.435,0.83);
    c *= 1+0.128*(coat-0.5)+gild*(0.39*fade(dapple,0.54,0.84)-0.073);
    let vein = abs(z+0.521*(y-0.895)-0.412+0.41*wave);
    let blade = fade(vein,0.047,0.002)*horse_pad((y-0.917)/0.174,(x-0.168)/0.114);
    let track = z-0.54*(y-1.10);
    let line0 = horse_pad((track-0.612)/0.064,(y-1.201)/0.212);
    c *= 1-0.217*blade-0.29*line0*fade(x,0.044,0.091);
    // Dark points and a single uneven hind stocking.
    let sock = y+wave;
    c = lerp(horse_black,c,fade(sock,0.340,if z > 0 { 0.652 } else { 0.561 }));
    if z < 0 && p.x < 0 {
        c = lerp(c,v(0.798,0.717,0.590),1-fade(sock,0.197,0.217));
    }
    let wall = if z < 0 && p.x < 0 { v(0.211,0.143,0.096) } else { v(0.052,0.038,0.031) };
    c = lerp(wall,c,fade(y,0.051,0.064));
    let hair = fade(-z-0.117*y,0.593,0.646);
    c = lerp(c,v(0.023,0.012,0.010)*(0.93+0.49*line),hair);
    if p.z > 0.839 && p.y > 1.069 {
        let q = horse_face(p-a.point[a.ids.head]);
        let middle = abs(q.x+0.006*trig::sin(61*q.y)+0.003*trig::cos(137*q.y));
        let star = middle+0.58*abs(q.y-0.142);
        let line = 1-fade(middle+0.13*abs(q.y-0.178),0.005,0.016);
        let flash = fade(q.z,0.060,0.077)*max(line,1-fade(star,0.023,0.036));
        c = lerp(c,v(0.796,0.721,0.605),flash);
        let orbit = horse_pad((q.y-0.123)/0.055,(q.z-0.052)/0.046);
        c = lerp(c,v(0.040,0.018,0.013),0.87*orbit*fade(x,0.041,0.066));
        let eye_ring = sq((q.y-0.123)/0.024)+sq((q.z-0.052)/0.032);
        c *= 1-0.519*fade(eye_ring,1.3,0.45)*fade(x,0.040,0.073);
        let nose = fade(q.y+0.29*x-0.15*q.z+coat*0.018,0.257,0.37);
        c = lerp(c,v(0.048,0.038,0.038),nose);
    }
    c
}

// Relief across each muscle group. Keep the medial folds intact when
// the scapula slides and the thighs sweep close to the abdomen.
fn horse_pad(u: f32, t: f32) -> f32 { sq(max(0.0,1-sq(u)-sq(t))) }

fn horse_relief(p: float3, a: const Anatomy&) -> float3 {
    let x = abs(p.x);
    let z = p.z;
    let y = p.y;
    var push: f32 = 0;
    if z > 0.16 && z < 0.685 {
        let blade = z+0.56*(y-0.895);
        let point = z-0.47*(y-0.894);
        push += 0.021*horse_pad((blade-0.491)/0.101,(y-0.938)/0.254);
        push -= 0.008*horse_pad((blade-0.411)/0.051,(y-0.969)/0.194);
        push += 0.016*horse_pad((point-0.416)/0.104,(y-0.820)/0.218);
        push += 0.012*horse_pad((point-0.524)/0.051,(y-0.737)/0.155);
        push *= 0.825*fade(x,0.106,0.181);
    } else if z < -0.170 && z > -0.717 {
        let ham = z+0.34*(y-0.937);
        let leg = z-0.62*(y-0.747);
        push += 0.014*horse_pad((ham+0.557)/0.080,(y-0.939)/0.232);
        push -= 0.009*horse_pad((ham+0.492)/0.054,(y-0.911)/0.190);
        push += 0.020*horse_pad((ham+0.414)/0.115,(y-0.908)/0.270);
        push += 0.012*horse_pad((leg+0.369)/0.071,(y-0.646)/0.161);
        push *= 0.879*fade(x,0.115,0.199);
    }
    if z > 0.25 && z < 0.624 && y < 0.801 {
        let tendon = z+0.30*(y-0.540);
        push += 0.008*horse_pad((tendon-0.443)/0.043,(y-0.582)/0.177)*fade(x,0.130,0.186);
    }
    if z > 0.420 && y > 0.89 {
        let turn = z-0.54*(y-1.10);
        let cheek = horse_face(p-a.point[a.ids.head]);
        let arch = cheek.y+0.65*cheek.z;
        let band = 0.012*horse_pad((turn-0.663)/0.054,(y-1.203)/0.273)
                   -0.009*horse_pad((turn-0.610)/0.053,(y-1.245)/0.247);
        push += 0.935*band*fade(x,0.054,0.116);
        let plane = 0.008*horse_pad((arch-0.108)/0.029,(cheek.z-0.042)/0.080)
                    +0.011*horse_pad((cheek.y-0.105)/0.084,(cheek.z+0.057)/0.068)
                    -0.004*horse_pad((cheek.y-0.198)/0.047,(cheek.z+0.018)/0.088)
                    +0.003*horse_pad((cheek.y-0.188)/0.098,(cheek.z-0.017)/0.020);
        let orbit = horse_pad((cheek.y-0.123)/0.044,(cheek.z-0.052)/0.036);
        let hollow = horse_pad((cheek.y-0.371)/0.032,(cheek.z-0.047)/0.023);
        push += (plane-0.007*orbit-0.009*hollow)*fade(x,0.041,0.069);
    }
    p+v(if p.x < 0 { -push } else { push },0,0)
}

// Refine the lattice near the face without raising the vertex count on
// the trunk and legs. Map sample positions and extracted cells alike.
fn horse_lattice(p: float3) -> float3 {
    let z = p.z-0.343*max(0.0,p.z-0.767);
    let y = p.y-0.352*max(0.0,p.y-1.205);
    let x = p.x*(1-0.361*fade(z,0.665,0.921));
    v(x,y,z)
}

fn horse_sculpt(m: Mesh&, binding: weights::Binding&, actor: const rig::Skeleton&,
                shape: quad::Shape, ids: quad::Ids) {
    let a = pattern(actor,shape,ids,v(0,-0.149,-0.073));
    let grid = sdf::Grid { cells:int3 { 50,158,218 },lipschitz:1.76 };
    sdf::surface(m,v(-0.325,-0.032,-1.167),v(0.325,2.022,1.667),grid) { p => horse_surface(horse_lattice(p),a) };
    for &p in m.positions { p = horse_lattice(p); }
    smooth(m);
    for &p in m.positions {
        let flow,line = horse_flow(horse_relief(p,a),a);
        p = flow;
        let c = horse_paint(p,a,line);
        m.colors.push(float4 { c.x,c.y,c.z,1 });
        p = shape.origin+p*shape.fore.height;
    }
    recompute_normals(m);
    // Keep the inner elbow separate from the deep barrel as the
    // foreleg folds. The weight transition follows the high stifle.
    let fit = weights::StrideFit {
        bend_width:0.17,ankle_width:0.20,foot_band:double2 { 0.016,0.14 },
        crease_height:0.774,crease_gain:1.70,inner_width:0.078,inner_band:double2 { 0.27,0.58 },
        taper_offset:-0.029,taper_scale:0.821,trunk_band:double2 { 0.042,0.426 },
    };
    let problem = weights::quadruped(binding,actor,ids,shape,m,weights::Settings {},[],[],0.35,53,true,fit);
    if problem != "" { fail(problem); }
    assert(binding.unmapped == 0);
    follow_brush(binding,m,shape,a);
}

// Place small rigid features directly on the same implicit surface that
// supplies the skin. A lateral trace locates each orbit and nostril.
fn horse_trace(origin: float3, axis: float3) -> float3 {
    var lo: f32 = 0;
    var hi: f32 = 0.195;
    for i in 16 {
        let t = (lo+hi)*0.5;
        if horse_skull(horse_face(origin+axis*t)) < 0 { lo = t; } else { hi = t; }
    }
    horse_face(origin+axis*hi)
}

fn horse_normal(p: float3) -> floatq {
    let a = v(0.001,0,0);
    let b = v(0,0.001,0);
    let d = v(0,0,0.001);
    let n = unit(v(horse_skull(p+a)-horse_skull(p-a),horse_skull(p+b)-horse_skull(p-b),
                   horse_skull(p+d)-horse_skull(p-d)));
    mul(yaw(trig::atan2(n.x,n.z)),pitch(-trig::atan2(n.y,sqrt(n.x*n.x+n.z*n.z))))
}

fn horse_eyes(s: Scene&, head: i64, c: Palette, blink: f32) {
    // Horses have a wide pupil and very little visible sclera. The dark
    // limbus and upper lid give each eye a low almond-shaped aperture.
    for i in 2 {
        let side: f32 = 1-2*i;
        let label = if i == 0 { "L" } else { "R" };
        let eye = horse_trace(v(0,0.123,0.052),v(side,0,0));
        let turn = mul(horse_normal(eye),roll(0.137*side));
        let open = 1-0.925*blink;
        // Flatten the aperture while retaining enough depth to keep
        // the eye rim seated in the orbit at complete closure.
        let center = eye-v(0.005*side,0,0);
        let pivot = add_node(s,head,Transform { center,turn,v(1,open,1-0.39*blink) },str("Orbit",label));
        spot(s,c,pivot,str("Rim",label),c.rim,v(0,0,-0.002),v(0.023,0.013,0.006));
        spot(s,c,pivot,str("Iris",label),c.iris,v(0,-0.001,0.001),v(0.017,0.011,0.0056));
        spot(s,c,pivot,str("Eye",label),c.eye,v(-0.002*side,0.001,0.003),v(0.013,0.006,0.0043));
        spot(s,c,pivot,str("Catchlight",label),c.glint,v(-0.005,0.004,0.0065),v(0.0018,0.0011,0.0007));
        var lid = Mesh {};
        var edge: SweepPoint[>..] = [];
        for j in 17 {
            let t: f32 = j/16.0;
            let rise = 4*t*(1-t);
            let q = v(0.043*(t-0.5),0.012*rise-0.001,0.005*rise-0.003);
            edge.push(SweepPoint { q,0.001+0.002*rise });
        }
        sweep(lid,edge,8,true);
        mount(s,pivot,str("Lid",label),add_mesh(s,lid),c.rim,float3_0);
    }
}

fn horse_muzzle(s: Scene&, head: i64, c: Palette) {
    for side in [-1,1] {
        let p = horse_trace(v(0,0.371,0.047),v(side,0,0));
        let turn = mul(horse_normal(p),roll(0.624*side));
        let label = if side > 0 { "L" } else { "R" };
        let pos = p-v(0.003*side,0,0);
        spot(s,c,head,str("Nostril",label),c.rim,pos,v(0.017,0.030,0.006),turn);
        var rim = Mesh {};
        var edge: SweepPoint[>..] = [];
        for i in 22 {
            let t: f32 = i/21.0;
            let angle = 4.68*t-0.330;
            let y = 0.371+0.024*trig::cos(angle)-0.004*trig::sin(angle);
            let z = 0.047+0.015*trig::sin(angle)+0.006*trig::cos(angle);
            let skin = horse_trace(v(0,y,z),v(side,0,0));
            let fold = horse_pad((y-0.371)/0.032,(z-0.047)/0.023);
            let point = skin-v(side*(0.002+0.008*fold),0,0);
            edge.push(SweepPoint { point,0.001+0.004*trig::sin(PI*t) });
        }
        sweep(rim,edge,7,true);
        mount(s,head,str("Wing",label),add_mesh(s,rim),c.rose,float3_0);
    }
    // Trace an even seam across the lip and end it behind the nasal wing.
    var lip: SweepPoint[>..] = [];
    for i in 53 {
        let u: f32 = i/26.0-1;
        let angle = u*1.78;
        let center = v(0,0.364-0.028*sq(u),-0.021-0.005*sq(u));
        let axis = v(trig::sin(angle),trig::cos(angle),0);
        let point = horse_trace(center,axis);
        lip.push(SweepPoint { point,0.0025-0.0018*sq(sq(u)) });
    }
    var crease = Mesh {};
    sweep(crease,lip,8,true);
    mount(s,head,"Lip",add_mesh(s,crease),c.rim,float3_0);
}

// A small forward-facing cup at each side of the poll. Turn the circular
// section upright, then taper both lips of the shell to a leaf-shaped tip.
fn horse_cup(s: Scene&, profile: const float2[:]) -> i32 {
    var m = Mesh {};
    lathe(m,profile,32);
    for &p,i in m.positions {
        let n = m.normals[i];
        let width = 0.93+0.47*p.z;
        let ny = -n.z+0.47*p.x*n.x/width+(0.26*p.z-0.21)*n.y;
        m.normals[i] = unit(v(n.x/width,ny,n.y));
        p = v(p.x*width,-p.z,p.y+0.13*p.z*p.z-0.21*p.z);
    }
    add_mesh(s,m)
}

fn horse_ears(s: Scene&, head: i64, c: Palette, take: const Take&) {
    let shell = horse_cup(s,[float2 { 0,-0.530 },float2 { 0.611,-0.371 },float2 { 0.904,-0.217 },
        float2 { 1,0.062 },float2 { 0.955,0.217 },float2 { 0.862,0.257 },float2 { 0.775,0.201 }]);
    let lining = horse_cup(s,[float2 { 0.775,0.201 },float2 { 0.674,0.028 },float2 { 0.457,-0.166 },
        float2 { 0,-0.225 }]);
    for i in 2 {
        let side: f32 = 1-2*i;
        let label = if i == 0 { "L" } else { "R" };
        let pivot = add_node(s,head,Transform { v(0.044*side,0.042,0.016),take.ears[i] },str("Ear",label));
        let size = v(0.031,0.068,0.043);
        let center = v(0,0.046,0.004);
        mount(s,pivot,str("RimEar",label),shell,c.fur,center,floatq_identity,size);
        mount(s,pivot,str("Shell",label),lining,c.lining,center,floatq_identity,size);
    }
}

// Flatten each lock across the neck and taper the cross section towards
// the tips. The long axis follows the direction of the combed hair.
fn horse_lock(m: Mesh&, path: const SweepPoint[:], ratio: f32, tone: f32) {
    let ring = mesh_circle(5);
    let start = m.positions.len;
    for point,i in path {
        let prev = path[max(i-1,0)];
        let next = path[min(i+1,path.len-1)];
        let tangent = unit(next.center-prev.center);
        let width = unit(cross(v(1,0,0),tangent));
        let across = cross(tangent,width);
        let slope = (next.radius-prev.radius)/distance(prev.center,next.center);
        let t = (i as f32)/(path.len-1);
        let color = lerp(v(0.006,0.005,0.006),v(0.039,0.021,0.016),tone)*(0.78+0.21*t);
        for d,k in ring {
            let p = point.center+(width*d.x+across*(d.y*ratio))*point.radius;
            let n = unit(width*d.x+across*(d.y/ratio)-tangent*slope);
            mesh_vertex(m,p,n,float2 { k/5.0,t });
            tint(m,color);
        }
        if i > 0 { mesh_strip(m,start+(i-1)*6,start+i*6,5); }
    }
    let count = m.positions.len;
    mesh_cap(m,start,5,true);
    mesh_cap(m,start+(path.len-1)*6,5,false);
    for i in count..m.positions.len { m.colors[i] = m.colors[start]; }
}

// The root line follows the nuchal crest in the same frame as horse_neck.
// Sink the roots into the coat where it rolls under the poll in extension.
fn horse_crest(t: f32, recess: f32) -> float3 {
    let arc = 4*t*(1-t);
    let depth = 0.228-0.141*t+0.099*arc-recess;
    v(0,0.689*t*0.834+depth*0.552-0.166,0.689*t*0.552-depth*0.834-0.088)
}

fn horse_hair(s: Scene&, head: i64, ids: quad::Ids, h: f32, take: const Take&) {
    let hair = finish(s,"Bay mane",float3_1,0.62);
    // Each group swings around its roots. Overlapping the comb at the
    // boundaries keeps the silhouette intact when the groups separate.
    for section in 3 {
        var mane = Mesh {};
        let mid: f32 = 0.887-0.255*section;
        let pivot = horse_crest(if section == 0 { 0.991 } else if section == 1 { 0.925 } else { mid },0.027);
        for j in 68 {
            let strand = (section*68+j) as f32;
            let v0 = trig::sin(5.129*strand);
            let v1 = trig::cos(2.396*strand);
            let v2 = trig::cos(0.713*strand);
            let t = mid+0.280*(j/67.0-0.5)+0.006*v0;
            let nape = fade(t,0.47,0.72)*(1-fade(t,0.87,1.04));
            let part = 0.37+0.36*v2+0.22*v0;
            let length = (0.187+0.056*v0+0.032*v1)*(1-0.27*fade(t,0.88,1.0));
            let lay = if j%9 == 3 { -0.42 } else { 0.892+0.23*v2 };
            let fall = (0.118+0.037*v0+0.034*part)*lay;
            var path: SweepPoint[>..] = [];
            for k in 13 {
                let u: f32 = k/12.0;
                let wave = trig::sin(PI*u);
                let root = (0.038+0.053*nape)*(1-fade(u,0.0,0.43));
                let depth = root-0.014+0.037*nape;
                let x = -fall*u*(1+0.37*wave)-0.011*v1-0.007*wave*trig::sin(1.7*u+v2);
                let lift = (0.021+0.018*v1+0.013*v2)*wave-length*(0.40*u+0.45*u*u);
                let trail = -length*u*0.84-0.024*wave*v1;
                let radius = (0.0062+0.0038*part)*(1-0.983*u*u);
                path.push(SweepPoint { horse_crest(t,depth)+v(x,lift,trail)-pivot,radius });
            }
            horse_lock(mane,path,0.54,0.27+0.259*v0-0.081*v1);
        }
        let name = if section == 0 { "ManePoll" } else if section == 1 { "Mane" } else { "ManeWithers" };
        mount(s,ids.neck,name,add_mesh(s,mane),hair,pivot*h,take.mane[section],rgb(h));
    }
    var fringe = Mesh {};
    for j in 13 {
        let v0 = trig::sin(2.731*(j as f32));
        let v1 = trig::cos(4.321*(j as f32));
        let offset: f32 = (j-6)*0.0046;
        var path: SweepPoint[>..] = [];
        for i in 13 {
            let t: f32 = i/12.0;
            let fall = (0.121+0.027*v0)*t*t;
            let lift = 0.029*trig::sin(PI*t);
            let p = v(offset+(0.028+0.016*v1)*t*t,0.058+lift-fall,0.031+0.129*t+0.011*v0*t);
            path.push(SweepPoint { p,(0.012+0.002*v1)*(1-0.97*t*t) });
        }
        horse_lock(fringe,path,0.54,0.47+0.37*v1);
    }
    mount(s,head,"Forelock",add_mesh(s,fringe),hair,float3_0,take.fringe);
    // Two staggered layers catch the light as the tail unfolds. Each
    // starts inside the weighted brush and follows its local joint.
    for layer in 2 {
        let tip = layer == 1;
        var fall = Mesh {};
        for j in 23 {
            let angle: f32 = 2.393*j+0.621*layer;
            let x = trig::cos(angle);
            let z = trig::sin(angle);
            let phase = trig::sin(5.184*(j as f32));
            let split = trig::cos((j as f32)*1.76);
            var path: SweepPoint[>..] = [];
            for i in 11 {
                let t: f32 = i/10.0;
                let wave = trig::sin(PI*t);
                let width = 0.013+0.004*split+0.002*phase;
                let spread = 0.031+0.029*wave+0.010*t;
                let u = (spread-0.011*t)*x+0.008*phase*wave;
                let fan = if tip { (0.046+0.031*wave-0.031*t)*z-0.077*t*t }
                          else { (spread+0.021*t)*z-0.038*t };
                let v0 = fan+0.009*phase*wave;
                let drop = if tip { 0.106-(0.251+0.036*phase+0.015*z)*t }
                           else { 0.027-(0.301+0.032*phase)*t };
                path.push(SweepPoint { v(u,drop,v0),width*(1-0.976*t*t) });
            }
            horse_lock(fall,path,0.57,0.31+0.26*phase);
        }
        let name = if tip { "Switch" } else { "Tail fall" };
        mount(s,ids.tail[layer+2],name,add_mesh(s,fall),hair,float3_0,floatq_identity,rgb(h));
    }
}

fn horse_portrait(s: Scene&, head: i64, ids: quad::Ids, h: f32, blink: f32, take: const Take&) {
    var m = Mesh {};
    uv_sphere(m,1,24,16);
    let dark = finish(s,"Bay points",v(0.065,0.021,0.013));
    let black = finish(s,"Kohl",v(0.009,0.004,0.004));
    let c = Palette { add_mesh(s,m),dark,black,finish(s,"Pupils",v(0.003,0.002,0.002),0.23),
        finish(s,"Iris",v(0.062,0.026,0.012),0.24),finish(s,"Glints",v(0.952,0.929,0.840),0.16),
        finish(s,"Muzzle",v(0.052,0.031,0.024)),finish(s,"Ear lining",v(0.104,0.051,0.038)) };
    horse_eyes(s,head,c,blink);
    horse_muzzle(s,head,c);
    horse_ears(s,head,c,take);
    horse_hair(s,head,ids,h,take);
}
