// Domestic shorthair. The coat is one continuous surface, from the end
// of the nose to the pads and the last dark ring of the tail.
namespace footfall;
import .footfall;
import shot from "../src";

// Lay the long axis of a muscle along an oblique line in the side view.
fn cat_belly(p: float3, a: float3, b: float3, width: f32, depth: f32, reach: f32) -> f32 {
    let n = unit(b-a);
    let q = p-lerp(a,b,0.5);
    oval(v(q.x,q.y*n.z-q.z*n.y,dot(q,n)),v(width,depth,reach))
}

const cat_face_scale: f32 = 1.182;

// One soft, rounded paw. The creases and pad markings are in the coat.
fn cat_paw(q: float3, fore: bool) -> f32 {
    var p = if fore { q } else { q/v(0.93,1,1.05) };
    // Round the top over the toes without changing the base of support.
    p.y /= 1+0.30*fade(p.z,-0.040,0.160);
    let heel = oval(p-v(0,0.055,0.006),v(0.062,0.052,0.057));
    let ball = oval(p-v(0,0.034,0.074),v(0.091,0.057,0.102));
    add(heel,ball,0.032)
}

fn cat_leg(p: float3, a: const Anatomy&, fore: bool) -> f32 {
    let ids = a.ids.legs[if fore { 0 } else { 2 }];
    let top = a.point[ids.root];
    let bend = a.point[ids.bend];
    let heel = a.point[ids.ankle];
    let foot = a.point[ids.foot];
    var d = link(p,heel,foot,if fore { 0.066 } else { 0.065 },if fore { 0.053 } else { 0.057 });
    let palm = lerp(heel,foot,0.54)+v(0,0,-0.008);
    d = add(d,oval(p-palm,v(0.060,0.088,0.058)),0.018);
    if p.y < 0.26 { d = add(d,cat_paw(p-v(foot.x,0,foot.z),fore),0.016); }
    // A curved forearm and a prominent calcaneus give different wrists
    // and hocks even when a leg is nearly straight.
    let radius = if fore { 0.095 } else { 0.105 };
    d = add(d,link(p,bend,heel,radius,if fore { 0.067 } else { 0.068 }),0.025);
    if fore {
        let flexor = cat_belly(p,bend,lerp(bend,heel,0.66),0.083,0.096,0.190);
        d = add(d,flexor,0.021);
        let shoulder = top+v(-0.027,-0.023,0.015);
        d = add(d,link(p,shoulder,bend,0.130,0.098),0.048);
        let blade = cat_belly(p,v(0.149,1.097,0.477),v(0.162,0.759,0.551),0.104,0.179,0.337);
        d = add(d,blade,0.062);
        let triceps = cat_belly(p,v(0.155,0.962,0.453),bend+v(-0.02,0.025,-0.016),0.099,0.119,0.204);
        d = add(d,triceps,0.046);
    } else {
        d = add(d,oval(p-heel-v(0,0.014,-0.024),v(0.052,0.066,0.054)),0.029);
        let calf = cat_belly(p,bend+v(0,0.046,0),heel+v(0,0.106,-0.015),0.098,0.125,0.247);
        d = add(d,calf,0.043);
        let haunch = top+v(-0.051,-0.015,-0.039);
        d = add(d,link(p,haunch,bend,0.146,0.101),0.064);
        // Keep a full hamstring behind the stifle and carry the front
        // of the thigh forward towards the kneecap.
        let high = v(0.136,1.007,-0.62);
        let low = v(0.155,0.638,-0.536);
        d = add(d,cat_belly(p,high,low,0.137,0.227,0.324),0.072);
        let thigh = cat_belly(p,v(0.154,0.974,-0.428),bend,0.114,0.129,0.266);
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

fn cat_contour(pos: float3, a: const Anatomy&) -> f32 {
    let p = v(abs(pos.x),pos.y,pos.z);
    let head = a.point[a.ids.head];
    let chest = a.point[a.ids.chest];
    let rump = a.point[a.ids.pelvis];
    let rib = oval(p-chest+v(0,0.058,0.220),v(0.224,0.323,0.461));
    let flank = oval(p-v(0,1.005,-0.094),v(0.192,0.273,0.532));
    var d = add(rib,flank,0.097);
    let hip = oval(p-rump+v(0,0.009,-0.021),v(0.211,0.25,0.265));
    d = add(d,hip,0.079);
    let breast = oval(p-chest+v(0,0.066,0.083),v(0.196,0.261,0.28));
    d = add(d,breast,0.081);
    let nape = link(p,chest+v(0,-0.028,-0.038),head+v(0,-0.013,0.035),0.258,0.178);
    d = add(d,nape,0.091);
    if p.z > head.z-0.21 { d = add(d,cat_skull(p-head),0.064); }
    if p.z < rump.z-0.018 { d = add(d,brush(p,a),0.084); }
    if p.y < 1.32 { d = add(d,cat_leg(p,a,p.z > 0),0.073); }
    sdf::smooth_intersect(d,-p.y,0.011)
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

fn cat_coat(pos: float3, a: const Anatomy&) -> float3 {
    let p = v(abs(pos.x),pos.y,pos.z);
    let grain = texture::noise(pos*v(97,94,58),1427)-0.5;
    let tuft = texture::cloud(pos*v(19,24,13),159)-0.5;
    let fleck = 0.076*tuft+0.024*grain;
    let z = p.z;
    let y = p.y;
    let tick = 0.851+0.216*texture::noise(pos*24,51)+0.508*grain;
    // The darkest guard hairs meet along the spine. Narrow stripes
    // branch and break into spots down the flanks, over a tawny base.
    let ridge = 1.228-0.125*z*z-y;
    let arc = z-0.224*ridge-0.144*ridge*ridge+fleck*0.52;
    let wave = 48*arc+1.24*trig::sin(12*z+9*y)+0.82*trig::sin(21*z-5*y)+1.62*tuft;
    let stripe = trig::cos(wave)+5.42*fleck;
    let spine = fade(y,1.052,1.229)*fade(p.x,0.171,0.028);
    let island = texture::cloud(pos*v(7,11,26),54);
    let bar = fade(stripe+0.39*trig::sin(2.42*wave+21*ridge),0.042,0.874);
    let warm = lerp(v(0.347,0.193,0.094),v(0.187,0.137,0.097),fade(y+0.17*tuft,0.57,1.01));
    let dark = v(0.011,0.008,0.007);
    let pattern = max(spine,bar*fade(island+0.43*spine,0.223,0.556));
    var c = lerp(warm,dark,clamp(0.147+0.787*pattern+0.231*tuft,0,1));
    let cream = v(0.789,0.758,0.687);
    let leg = fade(p.x,0.084,0.131);
    let belly = y+0.37*p.x+fleck-0.758-0.142*z;
    let bib = z-0.476-0.031*trig::sin(15*y)+0.291*(0.817-y)+fleck;
    let white = max(fade(belly,0.074,-0.022),fade(bib,-0.046,0.033));
    c = lerp(c,cream,white);
    // Fainter bracelets behind the elbows and above the hocks. Vary the
    // edge of the white stockings from one side to the other.
    let bands = fade(y,0.171,0.443)*fade(y,0.895,0.573);
    let ring = fade(trig::cos(53*y+8*z+17*fleck+0.724*trig::sin(25*z)),-0.15,0.882);
    let bars = lerp(warm,dark,ring*0.78);
    let fore = fade(z,0.106,0.358);
    c = lerp(c,bars,leg*bands*(1-0.58*fore));
    let cuff = 0.201+fore*0.132+0.068*pos.x+0.068*tuft+0.069*trig::sin(8*z+1.17);
    c = lerp(c,cream,fade(y,cuff+0.093,cuff-0.029));
    if z < -0.667 {
        let dist = brush_station(pos,a)*0.303;
        let ring = fade(trig::cos(39.2*dist+8.35*fleck+3.46*p.x+0.55*trig::sin(dist*16)),-0.21,0.731);
        let tip = fade(dist,0.979,1.062);
        let tail = lerp(warm,cat_ink,max(0.847*ring,tip));
        c = lerp(c,tail,fade(-z+0.46*(y-1.11),0.739,0.886));
    }
    let head = p-a.point[a.ids.head];
    if head.z > -0.16 { c = cat_mask(head,fleck*0.29,c); }
    c*min(tick,1.24)
}

// Raise the folds under the shoulder blade and haunch, preserving
// the flat feet and keeping the skull and tail in their bind positions.
fn cat_tuck(p: float3) -> float3 {
    let up = min((p.y-0.115)/0.533,(1.21-p.y)/0.562);
    let inside = 1-fade(abs(p.x),0.04,0.345);
    let end = if p.z < 0 { 0.68 } else { 0.5 };
    let body = 1-fade(abs(p.z),end,0.98);
    let ribs: f32 = 0.51;
    let hold = ribs+(1-ribs)*fade(abs(p.z),0,0.49);
    p+v(0,0.216*clamp(up,0,1)*inside*body*hold,0)
}

fn cat_sculpt(m: Mesh&, binding: weights::Binding&, actor: const rig::Skeleton&, shape: quad::Shape, ids: quad::Ids) {
    var a = pattern(actor,shape,ids,v(0,0.079,0.15));
    for &p,i in a.brush { p.radius = 0.085-0.033*(i as f32)/16; }
    let grid = sdf::Grid { cells:int3 { 50,148,174 },lipschitz:1.28 };
    sdf::surface(m,v(-0.394,-0.031,-1.401),v(0.394,2.294,1.338),grid) { p => cat_contour(p,a) };
    // Put samples around the eyelids, whisker pads and markings.
    let face = a.point[ids.head]+v(0,-0.216,0.001);
    split(m) { p => p.z > face.z && p.y > face.y };
    finish_paws(m);
    for &p in m.positions {
        p = cat_tuck(p);
        p = shape.origin+p*shape.fore.height;
    }
    recompute_normals(m);
    // Spread the bend over the hock, but leave the front wrist and
    // the ball of the forepaw free to move independently.
    let fit = weights::StrideFit {
        bend_width:0.271,ankle_width:0.181,foot_band:double2 { 0.038,0.236 },
        inner_width:0.064,taper_offset:-0.036,taper_scale:1.026,fore_ankle:0.159,fore_ball:0.085,
    };
    let problem = weights::quadruped(binding,actor,ids,shape,m,weights::Settings {},[],[],0.352,64,true,fit);
    if problem != "" { fail(problem); }
    assert(binding.unmapped == 0);
    follow_brush(binding,m,shape,a);
    for &pos,i in m.positions {
        var p = (pos-shape.origin)/shape.fore.height;
        let mid = 1-fade(abs(p.z+0.102),0.105,0.525);
        let rib = fade(p.z,0.007,0.37)*fade(p.z,0.885,0.58);
        let under = fade(p.y,0.21,0.84)*fade(p.y,1.14,0.848);
        p.y -= (0.107*mid+0.077*rib)*under*fade(abs(p.x),0.252,0.04);
        // The forearm slopes forward from the elbow. Carry the skin
        // along that shaft while the crease stays with the chest.
        let shaft = abs(p.z-0.502+0.383*(p.y-0.4));
        let follow = if p.z < 0 { 0.187+0.717*fade(p.y,0.532,0.292) }
                     else { 0.729*fade(shaft,0.154,0)*fade(abs(p.y-0.362),0.277,0.043) };
        follow_limb(binding.weights[i],ids,follow*fade(abs(p.x),0.038,0.131));
        // Slightly fuller ribcage behind the blade and a continuous
        // line from the deepest point of the chest into the flank.
        let barrel = fade(p.z,-0.87,-0.598)*fade(p.z,0.79,0.48);
        p.y += 0.027*barrel*fade(p.y,0.96,1.22);
        p.x *= 1+0.076*barrel*fade(p.y,0.64,0.992);
        let c = cat_coat(p,a);
        let head = a.point[ids.head];
        p += (p-head)*((cat_face_scale-1)*fade(p.z,head.z-0.18,head.z+0.02)*fade(p.y,head.y-0.32,head.y-0.16));
        m.colors.push(float4 { c.x,c.y,c.z,1 });
        pos = shape.origin+p*shape.fore.height;
    }
    paw_relief(m,actor,shape,ids);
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
            let y = 0.0258*lid+0.0071*u*side-0.002*lid*lid;
            let d = sq(x/0.042)+sq((y-0.006*u*side)/0.032);
            let z = 0.023*(1-d)+0.0065*u*u-0.0058*u*side;
            m.positions.push(v(x,y,z));
            m.normals.push(v(0,0,1));
            let dx = x+side*0.0025;
            let r = sqrt(dx*dx+y*y);
            let a = trig::atan2(y,dx);
            let furrow = 0.212*trig::sin(28*a)+0.049*trig::sin(a*39+0.55);
            let outer = v(0.379,0.318,0.11)*(0.912+furrow);
            let inner = v(0.158,0.206,0.087)*(0.85+furrow*0.741);
            var col = lerp(inner,outer,fade(r,0.005,0.026));
            let limbus = max(fade(r,0.025,0.031),fade(abs(v0),0.794,0.932));
            col = lerp(col,cat_ink,limbus);
            let pupil = fade(sq(dx/0.0082)+sq((y-0.0012)/0.023),0.76,1.14);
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
    uv_sphere(m,1,72,48);
    for &p in m.positions {
        let t = (1+p.y)*0.5;
        let x = p.x;
        let z = p.z;
        let edge = (0.115-0.091*t)*x;
        let y = -0.073+0.267*t+0.018*side*x;
        let cup = 0.047*x*x-0.028*z*z;
        p = v(edge+0.014*side*t,y,(0.046-0.019*t)*z+cup-0.036*t*t+0.035);
        let rim = lerp(cat_soot,cat_sand,0.17+0.56*fade(z,-0.072,0.285));
        let lining = lerp(v(0.114,0.033,0.025),v(0.439,0.167,0.128),fade(t,0.41,0.83));
        let strand = texture::noise(v(37*x-7*t,5*t,9*z),374);
        let front = fade(z,0.195,0.419)*fade(t+0.28*strand,0.43,0.671)*fade(t,0.962,0.844);
        let tuft = fade(strand+t,0.81,1.34)*fade(t,0.811,0.594)*fade(z,0.378,0.62);
        let rim_light = fade(z,-0.159,0.163)*fade(z,0.281,0.089);
        m.colors.push(cat_paint(lerp(lerp(rim,lining,front),cat_ivory,tuft*0.43)+v(0.156,0.128,0.094)*rim_light));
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
                let extent = 0.241+0.039*trig::sin(3.43*(j as f32));
                let x = 0.053+dx+t*extent;
                let y = -0.067-0.013*row+0.043*t*(1.13-row)-0.028*t*t+dx*0.3*t;
                let z = 0.309-dx*0.6+t*(0.11+0.011*row)-t*t*(0.129+dx*5.73);
                path.push(SweepPoint { v(side*x,y,z),0.00168-0.00142*t });
            }
            sweep(hairs,path,5,true);
        }
    }
    mount(s,head,"Whiskers",add_mesh(s,hairs),mat,float3_0);
}

fn cat_portrait(s: Scene&, head: i64, blink: f32, take: const Take&) {
    let fur = finish(s,"Pinna",float3_1,0.75);
    s.materials[fur].emission = v(0.024,0.012,0.009);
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
        mount(s,head,str("Orbit",side),cat_eye(s,sign),eye,v(sign*0.089,0.022,0.255),
              yaw(0.258*sign),scale);
        mount(s,head,str("Ear",side),cat_pinna(s,sign),fur,v(0.132*sign,0.104,0.069),take.ears[i]);
        mount(s,head,str("Nostril",side),dot,ink,v(0.019*sign,-0.046,0.336),
              mul(yaw(0.68*sign),roll(-0.49*sign)),v(0.009,0.0041,0.0032));
    }
    mount(s,head,"Nose",cat_nose(s),skin,v(0,-0.045,0.331));
    cat_chin(s,head,ink);
    cat_whiskers(s,head,silk);
}
