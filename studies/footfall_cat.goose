// Domestic shorthair. The coat is one continuous surface, from the end
// of the nose to the pads and the last dark ring of the tail.
namespace footfall;
import .footfall;
import dictionary;
import shot from "../src";

// Lay the long axis of a muscle along an oblique line in the side view.
fn cat_belly(p: float3, a: float3, b: float3, width: f32, depth: f32, reach: f32) -> f32 {
    let n = unit(b-a);
    let q = p-lerp(a,b,0.5);
    oval(v(q.x,q.y*n.z-q.z*n.y,dot(q,n)),v(width,depth,reach))
}

fn cat_paw(q: float3, fore: bool) -> f32 {
    let x = if fore { q } else { q/v(0.94,1,1.04) };
    // A broad metacarpal pad behind four toes. The inner pair projects
    // slightly farther forward and stands higher than the outside pair.
    let heel = oval(x-v(0,-0.009,0.007),v(0.067,0.083,0.079));
    var foot = add(heel,oval(x-v(0,-0.008,0.054),v(0.073,0.060,0.075)),0.028);
    for j in [-3,-1,1,3] {
        let middle = abs(j) == 1;
        let c = v(j*0.019,if middle { -0.035 } else { -0.043 },if middle { 0.111 } else { 0.088 });
        let toe = oval(x-c,v(0.024,if middle { 0.054 } else { 0.046 },0.048));
        foot = add(foot,toe,0.009);
    }
    foot
}

fn cat_leg(p: float3, a: const Pattern&, fore: bool) -> f32 {
    let ids = a.ids.legs[if fore { 0 } else { 2 }];
    let top = a.point[ids.root];
    let bend = a.point[ids.bend];
    let heel = a.point[ids.ankle];
    let foot = a.point[ids.foot];
    var d = link(p,heel,foot,if fore { 0.061 } else { 0.066 },0.054);
    let palm = lerp(heel,foot,0.53);
    d = add(d,oval(p-palm,v(0.055,0.081,0.055)),0.014);
    if p.y < 0.26 { d = add(d,cat_paw(p-foot,fore),0.042); }
    // A curved forearm and a prominent calcaneus give different wrists
    // and hocks even when a leg is nearly straight.
    let radius = if fore { 0.076 } else { 0.105 };
    d = add(d,link(p,bend,heel,radius,if fore { 0.077 } else { 0.066 }),0.025);
    if fore {
        let flexor = cat_belly(p,bend,lerp(bend,heel,0.66),0.062,0.081,0.193);
        d = add(d,flexor,0.021);
        let shoulder = top+v(-0.027,-0.023,0.015);
        d = add(d,link(p,shoulder,bend,0.124,0.073),0.042);
        let blade = cat_belly(p,v(0.138,1.125,0.498),v(0.138,0.746,0.558),0.115,0.166,0.283);
        d = add(d,blade,0.062);
        let triceps = cat_belly(p,v(0.156,0.963,0.447),v(0.156,0.662,0.344),0.095,0.099,0.222);
        d = add(d,triceps,0.046);
    } else {
        d = add(d,oval(p-heel-v(0,0.014,-0.024),v(0.052,0.066,0.054)),0.029);
        let calf = cat_belly(p,bend+v(0,0.046,0),heel+v(0,0.106,-0.015),0.084,0.099,0.211);
        d = add(d,calf,0.043);
        let haunch = top+v(-0.051,-0.015,-0.039);
        d = add(d,link(p,haunch,bend,0.145,0.108),0.052);
        // Keep a full hamstring behind the stifle and carry the front
        // of the thigh forward towards the kneecap.
        let high = v(0.14,1.038,-0.625);
        let low = v(0.14,0.673,-0.475);
        d = add(d,cat_belly(p,high,low,0.138,0.206,0.337),0.072);
        let thigh = cat_belly(p,v(0.176,0.994,-0.484),bend,0.107,0.134,0.226);
        d = add(d,thigh,0.043);
    }
    d
}

// Head coordinates start at the upper neck. Keep the muzzle broad
// through the whisker pads, then step back to a small, rounded chin.
fn cat_skull(x: float3) -> f32 {
    let p = v(abs(x.x),x.y,x.z);
    let crown = oval(p-v(0,0.021,0.098),v(0.191,0.169,0.185));
    let cheek = oval(p-v(0.104,-0.018,0.118),v(0.099,0.111,0.141));
    var d = add(crown,cheek,0.036);
    let brow = oval(p-v(0.071,0.061,0.209),v(0.086,0.066,0.069));
    d = add(d,brow,0.024);
    let jaw = link(p/v(1.3,1,1),v(0,-0.063,0.09),v(0,-0.121,0.249),0.086,0.052);
    d = add(d,jaw,0.037);
    let pads = oval(p-v(0.047,-0.079,0.247),v(0.072,0.056,0.080));
    d = add(d,pads,0.018);
    let nasal = link(p,v(0,0.05,0.234),v(0,-0.047,0.298),0.048,0.037);
    d = add(d,nasal,0.029);
    let orbit = oval(p-v(0.084,0.018,0.292),v(0.063,0.056,0.049));
    sdf::smooth_intersect(d,-orbit,0.011)
}

fn cat_contour(pos: float3, a: const Pattern&) -> f32 {
    let p = v(abs(pos.x),pos.y,pos.z);
    let head = a.point[a.ids.head];
    let chest = a.point[a.ids.chest];
    let rump = a.point[a.ids.pelvis];
    let rib = oval(p-chest+v(0,0.055,0.235),v(0.207,0.28,0.45));
    let flank = oval(p-v(0,1.034,-0.089),v(0.179,0.228,0.528));
    var d = add(rib,flank,0.097);
    let hip = oval(p-rump+v(0,0.022,-0.048),v(0.203,0.237,0.336));
    d = add(d,hip,0.079);
    let nape = link(p,chest+v(0,-0.024,-0.035),head+v(0,-0.008,0.028),0.227,0.149);
    d = add(d,nape,0.091);
    if p.z > head.z-0.21 { d = add(d,cat_skull(p-head),0.064); }
    if p.z < rump.z-0.018 { d = add(d,brush(p,a),0.054); }
    if p.y < 1.32 { d = add(d,cat_leg(p,a,p.z > 0),0.071); }
    sdf::smooth_intersect(d,-p.y,0.011)
}

// Split the head region once to put samples around the eyelids, pads
// and markings. Split edges whenever both ends are inside the region.
// A triangle at its boundary gets either one split or none.
fn cat_detail(m: Mesh&, at: float3) {
    var mids = dictionary<i64,i32> {};
    let count = m.faces.len;
    for i in count {
        let f = m.faces[i];
        let ids = [f.x,f.y,f.z];
        var keep: bool[3] = [false;3];
        for id,k in ids {
            let p = m.positions[id]-at;
            keep[k] = p.z > 0.001 && p.y > -0.216;
        }
        if keep[0] && keep[1] && keep[2] {
            let u = mesh_midpoint(m,mids,f.x,f.y);
            let v0 = mesh_midpoint(m,mids,f.y,f.z);
            let w = mesh_midpoint(m,mids,f.z,f.x);
            m.faces[i] = int3 { u,v0,w };
            mesh_face(m,f.x,u,w);
            mesh_face(m,f.y,v0,u);
            mesh_face(m,f.z,w,v0);
        } else {
            for j in 3 {
                let k = (j+1)%3;
                if !keep[j] || !keep[k] { continue; }
                let c = ids[(k+1)%3];
                let mid = mesh_midpoint(m,mids,ids[j],ids[k]);
                m.faces[i] = int3 { ids[j],mid,c };
                mesh_face(m,mid,ids[k],c);
            }
        }
    }
}

fn cat_mask(q: float3, fleck: f32, fur: float3) -> float3 {
    let x = q.x;
    let y = q.y;
    let z = q.z;
    let dark = v(0.026,0.016,0.012);
    let sandy = v(0.406,0.269,0.147);
    let blaze = abs(x-0.007*trig::sin(35*y))+0.25*y+fleck;
    let cream = lerp(v(0.614,0.510,0.369),cat_ivory,fade(z,0.1,0.292));
    var c = lerp(cat_soot,sandy,fade(z,0.055,0.25));
    // Paired stripes run up the brow from the inner and outer canthus.
    let crown = max(0.0,0.258-z)*0.46;
    let temple_hook = 0.008*trig::sin(51*y+0.19);
    let centre = abs(x-0.012-max(0.0,y-0.061)*0.36-crown-temple_hook);
    let temple = abs(x-0.065-(y-0.071)*0.34-crown*0.42);
    let top = fade(y+fleck,0.051,0.089);
    let lines = fade(min(centre,temple)+fleck*0.64,0.019,0.001);
    let base = 0.42*top*fade(x,0.149,0.011);
    c = lerp(c,cat_soot,base);
    c = lerp(c,dark,lines*top*(0.62+0.23*trig::sin(y*96+z*28)));
    c = lerp(c,cat_soot,0.73*top*fade(x,0.085,0.146));
    let eye = sqrt(sq((x-0.083)/0.051)+sq((y-0.022-(x-0.083)*0.29)/0.028));
    c = lerp(c,cream,fade(eye,1.859,0.874)*fade(z,0.202,0.226));
    let liner = fade(eye,1.153,0.817)*fade(z,0.21,0.239);
    c = lerp(c,cat_ink,liner);
    let cheek = fade(x,0.106,0.164)*fade(z,0.074,0.146);
    let stripe = min(abs(y-0.027-0.248*(0.266-z)),abs(y+0.023+0.073*(0.266-z)+0.011*trig::sin(z*36)));
    c = lerp(c,dark,cheek*fade(stripe+fleck*0.883,0.022,0.006));
    let bib = fade(y+0.262*x+fleck,-0.002,-0.046);
    let cream_band = fade(blaze,0.032,0.007)*fade(y,0.132,0.027);
    c = lerp(c,cat_ivory,max(bib,cream_band));
    let edge = fade(z,0.26,0.295)*fade(y,-0.083,-0.037);
    c = lerp(c,sandy,edge*0.47);
    let face = fade(z+0.324*y,-0.033,0.139);
    lerp(fur,c,face)
}

fn cat_coat(pos: float3, a: const Pattern&) -> float3 {
    let p = v(abs(pos.x),pos.y,pos.z);
    let warm = v(0.164,0.121,0.089);
    let dark = v(0.012,0.009,0.008);
    let grain = texture::noise(pos*v(97,94,58),1427)-0.5;
    let tuft = texture::cloud(pos*v(22,17,11),159)-0.5;
    let fleck = 0.073*tuft+0.021*grain;
    let z = p.z;
    let y = p.y;
    let under = y+0.29*p.x+fleck;
    let tick = 0.821+0.186*texture::noise(pos*24,51)+0.501*grain;
    // The saddle breaks into staggered, curved bars on the flanks.
    let ridge = 1.21-0.136*z*z-y;
    let arc = z-0.25*ridge-0.21*ridge*ridge+fleck*0.782;
    let wave = 48*arc+0.73*trig::sin(18*z+6*y);
    let bar = fade(trig::cos(wave)+4.96*fleck,-0.307,0.772);
    let band = max(fade(y,1.041,1.24),fade(p.x,0.156,0.021)*fade(y,0.921,1.151));
    var c = lerp(warm,dark,0.257+0.712*max(bar,band));
    let chest = fade(z,0.281,0.659);
    let bib = 0.969+0.095*z+0.062*chest+0.163*fade(z,0.635,0.793);
    let cream = v(0.781,0.741,0.675);
    let edge = min(under-bib,y-0.489-fleck+0.133*p.x);
    c = lerp(c,cream,fade(edge,0.026,-0.013));
    let hind = fade(z,-0.187,-0.387)*fade(p.x,0.119,0.223);
    let blaze = 0.929+0.092*trig::cos(5.62*(z+0.541));
    c = lerp(c,cream,hind*fade(y+fleck,blaze+0.032,blaze-0.021));
    if y < 0.25 {
        let pad_tint = fade(y,0.054,0.005);
        c = lerp(c,v(0.332,0.204,0.153),pad_tint);
    }
    if z < -0.667 {
        let dist = brush_station(pos,a)*0.303;
        let ring = fade(trig::cos(42.87*dist+2.01*fleck),0.17,0.761);
        let tip = fade(dist,1.003,1.082);
        let tail = lerp(warm,cat_ink,max(ring,tip));
        c = lerp(c,tail,fade(-z+0.46*(y-1.11),0.739,0.886));
    }
    let head = p-a.point[a.ids.head];
    if head.z > -0.16 { c = cat_mask(head,fleck*0.29,c); }
    c*tick
}

// Raise the folds under the shoulder blade and haunch, preserving
// the flat feet and keeping the skull and tail in their bind positions.
fn cat_tuck(p: float3) -> float3 {
    let up = min((p.y-0.07)/0.55,(1.18-p.y)/0.56);
    let inside = 1-fade(abs(p.x),0.045,0.47);
    let end = if p.z < 0 { 0.68 } else { 0.5 };
    let body = 1-fade(abs(p.z),end,0.98);
    let ribs: f32 = 0.58;
    let hold = ribs+(1-ribs)*fade(abs(p.z),0,0.49);
    p+v(0,0.213*clamp(up,0,1)*inside*body*hold,0)
}

fn cat_sculpt(m: Mesh&, binding: weights::Binding&, actor: const rig::Skeleton&, shape: quad::Shape, ids: quad::Ids) {
    var a = pattern(actor,shape,ids,v(0,0.079,0.15));
    for &p,i in a.brush { p.radius = 0.066-0.021*(i as f32)/16; }
    let grid = sdf::Grid { cells:int3 { 50,148,174 },lipschitz:1.28 };
    sdf::surface(m,v(-0.394,-0.031,-1.401),v(0.394,2.294,1.338),grid) { p => cat_contour(p,a) };
    cat_detail(m,a.point[ids.head]);
    smooth(m);
    for &p in m.positions {
        p = cat_tuck(p);
        p = shape.origin+p*shape.fore.height;
    }
    recompute_normals(m);
    // Blend over more of the paw than the preset. The metatarsus lies
    // almost flat at a landing and would crease the skin above the heel.
    let fit = weights::StrideFit { crease_height:0.868,foot_band:double2 { 0.02,0.38 } };
    let problem = weights::quadruped(binding,actor,ids,shape,m,weights::Settings {},[],[],0.336,64,true,fit);
    if problem != "" { fail(problem); }
    assert(binding.unmapped == 0);
    follow_brush(binding,m,shape,a);
    for &pos in m.positions {
        var p = (pos-shape.origin)/shape.fore.height;
        let mid = 1-fade(abs(p.z+0.036),0.041,0.391);
        let rib = fade(p.z,0.16,0.503)*fade(p.z,0.801,0.525);
        let under = fade(p.y,0.478,0.671)*fade(p.y,1.14,0.848);
        p.y -= (0.107*mid+0.034*rib)*under*fade(abs(p.x),0.231,0.035);
        // Add volume to the lower arm and leg around each bind axis.
        // Leave the load-bearing surfaces and gaps at the pads alone.
        let fore = p.z > 0;
        let limb = a.ids.legs[if fore { 0 } else { 2 }];
        let elbow = cat_tuck(a.point[limb.bend]);
        let heel = cat_tuck(a.point[limb.ankle]);
        let midleg = lerp(heel,elbow,clamp((p.y-heel.y)/(elbow.y-heel.y),0,1));
        let offset = v(p.x-sign(p.x)*midleg.x,0,p.z-midleg.z);
        let fullness = fade(p.y,0.135,0.328)*fade(p.y,0.769,0.566)*fade(length(offset),0.212,0.113);
        p += offset*(0.133*fullness);
        // Slightly fuller ribcage behind the blade and a continuous
        // line from the deepest point of the chest into the flank.
        let barrel = fade(p.z,-0.87,-0.598)*fade(p.z,0.79,0.48);
        p.y += 0.027*barrel*fade(p.y,0.96,1.22);
        p.x *= 1+0.076*barrel*fade(p.y,0.64,0.992);
        let c = cat_coat(p,a);
        m.colors.push(float4 { c.x,c.y,c.z,1 });
        pos = shape.origin+p*shape.fore.height;
    }
    recompute_normals(m);
}

const cat_ink = float3 { 0.012,0.008,0.007 };
const cat_ivory = float3 { 0.805,0.761,0.676 };
const cat_soot = float3 { 0.051,0.043,0.039 };
const cat_sand = float3 { 0.325,0.242,0.152 };

fn cat_paint(c: float3) -> float4 { float4 { c.x,c.y,c.z,1 } }

// Build a curved cornea within an almond-shaped opening. The black
// corners narrow the visible iris. A node scales just this surface
// during a blink so the mobile eyelids meet under the brow.
fn cat_eye(s: Scene&, side: f32) -> i32 {
    var m = Mesh {};
    let w = 40;
    let h = 24;
    for j in h+1 {
        let v0: f32 = 2.0*j/h-1;
        for i in w+1 {
            let u: f32 = 1.998*i/w-0.999;
            let peak = 1-u*u;
            let lid = v0*sqrt(peak)*(0.938+0.062*peak);
            let x = 0.043*u;
            let y = 0.0230*lid+0.0113*u*side-0.002*lid*lid;
            let d = sq(x/0.042)+sq((y-0.006*u*side)/0.032);
            let z = 0.022*(1-d)+0.0065*u*u-0.0058*u*side;
            m.positions.push(v(x,y,z));
            m.normals.push(v(0,0,1));
            let dx = x+side*0.0025;
            let r = sqrt(dx*dx+y*y);
            let a = trig::atan2(y,dx);
            let furrow = 0.15*trig::sin(28*a)+0.049*trig::sin(a*39+0.55);
            let outer = v(0.52,0.328,0.085)*(0.912+furrow);
            let inner = v(0.177,0.234,0.093)*(0.85+furrow*0.741);
            var col = lerp(inner,outer,fade(r,0.005,0.026));
            let limbus = max(fade(r,0.025,0.031),fade(abs(v0),0.794,0.932));
            col = lerp(col,cat_ink,limbus);
            let pupil = fade(sq(dx/0.0068)+sq((y-0.0012)/0.023),0.76,1.14);
            col = lerp(v(0.003,0.005,0.004),col,pupil);
            let light = sq((dx+0.009)/0.0039)+sq((y-0.009)/0.0034);
            let glaze = 0.063*fade(y,0.002,0.018)*(1-limbus);
            col = lerp(col+v(0.62,0.8,1)*glaze,v(0.998,0.974,0.881),fade(light,1.54,0.40));
            m.colors.push(cat_paint(col));
        }
        if j != 0 { mesh_strip(m,(w+1)*(j-1),(w+1)*j,w); }
    }
    recompute_normals(m);
    add_mesh(s,m)
}

// The pinna has a hollow front and a thick outer fold. Shape the two
// sides of a single closed surface together so its rim has no gap.
fn cat_pinna(s: Scene&, side: f32) -> i32 {
    var m = Mesh {};
    uv_sphere(m,1,44,28);
    for &p in m.positions {
        let t = (1+p.y)*0.5;
        let x = p.x;
        let z = p.z;
        let edge = (0.117-0.088*t)*x;
        let y = -0.082+0.265*t+0.018*side*x;
        let cup = 0.047*x*x-0.029*z*z;
        p = v(edge+0.014*side*t,y,(0.046-0.019*t)*z+cup-0.063*t*t+0.035);
        let rim = lerp(cat_soot,cat_sand,0.17+0.56*fade(z,-0.072,0.285));
        let lining = lerp(v(0.114,0.033,0.025),v(0.439,0.167,0.128),fade(t,0.41,0.83));
        let front = fade(z,0.195,0.419)*fade(t,0.257,0.503)*fade(t,0.962,0.844);
        let rim_light = fade(z,-0.159,0.163)*fade(z,0.281,0.089);
        m.colors.push(cat_paint(lerp(rim,lining,front)+v(0.156,0.128,0.094)*rim_light));
    }
    recompute_normals(m);
    add_mesh(s,m)
}

fn cat_nose(s: Scene&) -> i32 {
    var m = Mesh {};
    uv_sphere(m,1,34,22);
    for &p in m.positions {
        let w = 0.032+0.019*p.y;
        let x = p.x*w;
        let y = p.y*0.019+0.002*abs(p.x)-0.003*p.x*p.x;
        let z = p.z*0.014-0.013*p.x*p.x;
        let dark = max(fade(abs(p.x),0.45,0.942),fade(p.y,-0.23,-0.806));
        let pink = lerp(v(0.315,0.096,0.066),v(0.145,0.037,0.027),dark);
        m.colors.push(cat_paint(pink));
        p = v(x,y,z);
    }
    recompute_normals(m);
    add_mesh(s,m)
}

fn cat_chin(s: Scene&, head: i64, mat: i32) {
    var line = Mesh {};
    let cleft = [SweepPoint { v(0,-0.059,0.332),0.0034 },SweepPoint { v(0,-0.081,0.324),0.0019 },
                 SweepPoint { v(0,-0.102,0.314),0.0016 },SweepPoint { v(0,-0.116,0.305),0.002 }];
    sweep(line,cleft,6,true);
    for side in [-1,1] {
        let edge = [SweepPoint { v(0,-0.113,0.305),0.0023 },SweepPoint { v(0.014*side,-0.118,0.303),0.0027 },
                    SweepPoint { v(0.039*side,-0.123,0.301),0.0026 },SweepPoint { v(0.068*side,-0.121,0.287),0.0018 },
                    SweepPoint { v(0.084*side,-0.107,0.276),0.0009 }];
        sweep(line,edge,6,true);
    }
    mount(s,head,"Chin",add_mesh(s,line),mat,float3_0);
}

fn cat_whiskers(s: Scene&, head: i64, mat: i32) {
    var hairs = Mesh {};
    for side in [-1,1] {
        for j in 7 {
            let row = j%3;
            let dx: f32 = 0.012*(j/3);
            var path: SweepPoint[>..] = [];
            for i in 12 {
                let t: f32 = i/11.0;
                let extent = 0.192+0.027*trig::sin(3.43*(j as f32));
                let x = 0.053+dx+t*extent;
                let y = -0.067-0.013*row+0.03*t*(1.09-row)-0.046*t*t+dx*0.3*t;
                let z = 0.309-dx*0.6+t*(0.11+0.011*row)-t*t*(0.123+dx*4.06);
                path.push(SweepPoint { v(side*x,y,z),0.00194-0.00158*t });
            }
            sweep(hairs,path,5,true);
        }
    }
    mount(s,head,"Whiskers",add_mesh(s,hairs),mat,float3_0);
}

fn cat_portrait(s: Scene&, head: i64, blink: f32, take: const Take&) {
    let fur = finish(s,"Pinna",float3_1,0.75);
    let eye = finish(s,"Cornea",float3_1,0.225);
    let skin = finish(s,"Nose leather",float3_1,0.482);
    let ink = finish(s,"Lips",v(0.027,0.012,0.011),0.745);
    let silk = finish(s,"Vibrissae",v(0.856,0.806,0.728),0.41);
    var nostril = Mesh {};
    uv_sphere(nostril,1,18,12);
    let dot = add_mesh(s,nostril);
    for i in 2 {
        let sign: f32 = 1-2*i;
        let side = if i == 0 { "L" } else { "R" };
        let open = 1-0.939*blink;
        let scale = v(1,open,1-0.87*blink);
        mount(s,head,str("Orbit",side),cat_eye(s,sign),eye,v(sign*0.086,0.022,0.256),
              floatq_identity,scale);
        mount(s,head,str("Ear",side),cat_pinna(s,sign),fur,v(0.132*sign,0.104,0.069),take.ears[i]);
        mount(s,head,str("Nostril",side),dot,ink,v(0.019*sign,-0.046,0.336),
              mul(yaw(0.68*sign),roll(-0.49*sign)),v(0.009,0.0041,0.0032));
    }
    mount(s,head,"Nose",cat_nose(s),skin,v(0,-0.045,0.331));
    cat_chin(s,head,ink);
    cat_whiskers(s,head,silk);
}
