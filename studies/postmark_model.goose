namespace postmark;
import .postmark;
import shot from "../src";

// Keep one unit sphere and a small shared palette across the whole toy.
// Mesh dimensions and bindings stay fixed during a performance.
struct Palette {
    sphere0: i32,
    coat: i32, trim: i32, wool: i32, umber: i32, cream: i32,
    rose: i32, ink: i32, gold: i32, paper: i32, wax: i32, stripe: i32,
}

fn finish(s: Scene&, name: const u8[:], c: float3, rough: f32 = 0.46, metal: f32 = 0) -> i32 {
    let id = add_material(s,Material { albedo:c,roughness:rough,metallic:metal });
    assert(name_material(s,id,name) == "");
    id
}

fn colors(s: Scene&) -> Palette {
    var unit0 = Mesh {};
    uv_sphere(unit0,1,28,18);
    Palette {
        add_mesh(s,unit0),finish(s,"Marine",v(0.01,0.235,0.241)),finish(s,"Indigo",v(0.013,0.04,0.066)),
        finish(s,"Saffron",v(0.99,0.44,0.022)),
        finish(s,"Chestnut",v(0.099,0.033,0.029)),finish(s,"Ivory",v(0.975,0.827,0.613)),
        finish(s,"Rose",v(0.95,0.236,0.174)),finish(s,"Espresso",v(0.024,0.009,0.014),0.23),
        finish(s,"Brass",v(0.96,0.541,0.075),0.26,0.74),finish(s,"Linen",v(1,0.936,0.78),0.72),
        finish(s,"Sealing wax",v(0.73,0.025,0.036),0.29),finish(s,"Markings",float3_1),
    }
}

fn part(s: Scene&, parent: i64, name: const u8[:], id: i32, finish0: i32,
        p: float3, q: floatq = floatq_identity, scale: float3 = float3_1) -> i64 {
    instance(s,id,Transform {},finish0);
    add_node(s,parent,Transform { p,q,scale },name,s.instances.len-1)
}

fn oval(s: Scene&, c: Palette, parent: i64, name: const u8[:], finish0: i32,
        p: float3, scale: float3, q: floatq = floatq_identity) {
    part(s,parent,name,c.sphere0,finish0,p,q,scale);
}

fn slab(s: Scene&, parent: i64, name: const u8[:], finish0: i32, p: float3,
         size: float3, radius: f32, q: floatq = floatq_identity) {
    var shape = Mesh {};
    rounded_box(shape,size,radius,4);
    part(s,parent,name,add_mesh(s,shape),finish0,p,q);
}

fn trail(s: Scene&, c: Palette) {
    // Smoothly tapered ringed tail, with bands in the sweep's arc UV.
    let path = spline([float3_0,v(-0.05,-0.063,-0.113),v(-0.212,-0.089,-0.188),
        v(-0.356,-0.038,-0.187),v(-0.43,0.075,-0.166),v(-0.431,0.188,-0.106)],14,false);
    var spine: SweepPoint[>..] = [];
    for p,i in path {
        let t: f32 = (i as f32)/(path.len-1);
        let width = 0.064+0.038*trig::sin(2.04*t);
        let k = ramp(t,0.81,1);
        spine.push(SweepPoint { p,width*sqrt(max(0.0004,1-k*k)) });
    }
    var mesh = Mesh {};
    sweep(mesh,spine,28,true);
    for uv,i in mesh.uvs {
        let band = ease(ramp(trig::sin(uv.y*26.7+1.6),-0.09,0.09),Ease.Smooth);
        let color = lerp(v(0.255,0.048,0.026),v(0.89,0.205,0.061),band);
        assert(paint_vertex(mesh,i,float4 { color.x,color.y,color.z,1 }));
    }
    part(s,TAIL,"Brush",add_mesh(s,mesh),c.stripe,float3_0);
}

fn face(s: Scene&, c: Palette, take: Take) {
    var m = Mesh {};
    uv_sphere(m,1,72,48);
    for p,i in m.positions {
        let side = abs(p.x);
        let line = -0.34+0.14*side+0.35*ease(ramp(side,0.58,0.8),Ease.Smooth);
        let bib = 1-ease(ramp(p.y,line-0.05,line+0.04),Ease.Smooth);
        let tear = abs(side-0.41+p.y*0.49);
        let stripe = (1-ease(ramp(tear,0.125,0.2),Ease.Smooth))*(1-ease(ramp(p.y,0.04,0.22),Ease.Smooth));
        let base = lerp(v(0.54,0.075,0.022),v(0.924,0.209,0.053),0.55+0.45*p.y);
        let cheeks = lerp(base,v(0.987,0.814,0.563),bib);
        let mask = lerp(cheeks,v(0.265,0.047,0.028),stripe);
        let rgb0 = lerp(base,mask,ease(ramp(p.z,0.18,0.48),Ease.Smooth));
        assert(paint_vertex(m,i,float4 { rgb0.x,rgb0.y,rgb0.z,1 }));
    }
    part(s,HEAD,"Face",add_mesh(s,m),c.stripe,float3_0,floatq_identity,v(0.307,0.241,0.225));
    let open = 1-0.9*take.blink;
    for i in 2 {
        let label = if i == 0 { "L" } else { "R" };
        let side: f32 = i*2-1;
        let ear = add_node(s,HEAD,Transform { v(0.242*side,0.178,-0.014),z(-0.53*side) },str("Ear",label));
        oval(s,c,ear,str("Ruff",label),c.cream,float3_0,v(0.094,0.129,0.058));
        oval(s,c,ear,str("Shell",label),c.umber,v(0,0.003,0.03),v(0.074,0.108,0.044));
        oval(s,c,ear,str("Inside",label),c.rose,v(0,-0.013,0.056),v(0.053,0.078,0.02));
        let eye = add_node(s,HEAD,Transform { v(0.113*side,0.002,0.207),y(0.24*side) },str("Eye",label));
        oval(s,c,eye,str("Iris",label),c.ink,float3_0,v(0.029,0.043*open,0.018));
        oval(s,c,eye,str("Glint",label),c.paper,v(-0.007,0.014*open,0.016),v(0.007,0.008*open,0.004*open));
        oval(s,c,HEAD,str("Brow",label),c.cream,v(0.123*side,0.074,0.188),v(0.05,0.022,0.022),
             mul(y(0.29*side),z(-0.19*side)));
        oval(s,c,HEAD,str("Cheek",label),c.cream,v(0.066*side,-0.07,0.195),v(0.106,0.081,0.06));
        oval(s,c,HEAD,str("Freckle",label),c.umber,v(0.102*side,-0.079,0.251),rgb(0.0055));
        oval(s,c,HEAD,str("Dot",label),c.umber,v(0.117*side,-0.071,0.247),rgb(0.004));
    }
    oval(s,c,HEAD,"Nose",c.ink,v(0,-0.055,0.253),v(0.039,0.024,0.023));
    oval(s,c,HEAD,"NoseShine",c.cream,v(-0.012,-0.046,0.273),v(0.009,0.003,0.003));
    let w = take.shapes;
    let width = 0.053+0.018*w[2]-0.025*w[3];
    let height = 0.009-0.005*w[0]+0.035*w[1]+0.01*w[2]+0.022*w[3];
    oval(s,c,JAW,"Chin",c.cream,v(0,-0.003,0.012),v(0.124,0.066,0.059));
    var mouth = Mesh {};
    uv_sphere(mouth,1,32,18);
    for &p,i in mouth.positions {
        p.y += 0.8*p.x*p.x;
        let n = mouth.normals[i];
        mouth.normals[i] = normalize(v(n.x-1.6*p.x*n.y,n.y,n.z));
    }
    part(s,JAW,"Mouth",add_mesh(s,mouth),c.ink,v(0,0.001,0.066),floatq_identity,v(width,height,0.014));
    let tongue = 0.01+0.99*(w[1]+0.36*w[2]+0.43*w[3]);
    oval(s,c,JAW,"Tongue",c.rose,v(0,0.001-0.45*height,0.078),
         v(width*0.67*tongue,0.012*tongue,0.003*tongue));

    let cap = add_node(s,HEAD,Transform { v(-0.009,0.209,0.018),mul(z(0.083),x(-0.08)) },"Cap");
    oval(s,c,cap,"Crown",c.coat,v(0,0.029,-0.004),v(0.211,0.083,0.181));
    oval(s,c,cap,"Band",c.trim,v(0,0.002,0.018),v(0.196,0.043,0.176));
    oval(s,c,cap,"Visor",c.coat,v(0,-0.018,0.141),v(0.185,0.018,0.119),x(0.075));
    oval(s,c,cap,"Button",c.gold,v(0,0.111,0),v(0.018,0.009,0.018));
    oval(s,c,cap,"Badge",c.gold,v(0,0.038,0.173),v(0.048,0.042,0.012));
    slab(s,cap,"BadgeLetter",c.trim,v(0,0.039,0.186),v(0.051,0.031,0.006),0.002);
    var fold = Mesh {};
    sweep(fold,[v(-0.023,0.05,0.19),v(0,0.036,0.19),v(0.023,0.05,0.19)],0.002,8,true);
    part(s,cap,"BadgeFold",add_mesh(s,fold),c.gold,float3_0);
}

fn letter(s: Scene&, c: Palette) {
    let socket = add_node(s,GRIP,at(v(0.129,0.027,0.042)),"MailSocket");
    let envelope = add_node(s,socket,Transform {},"Letter");
    slab(s,envelope,"Paper",c.paper,float3_0,v(0.328,0.193,0.025),0.009);
    var crease = Mesh {};
    sweep(crease,[v(-0.154,0.087,0.012),v(0,-0.012,0.013),v(0.154,0.087,0.012)],0.004,10,true);
    part(s,envelope,"Fold",add_mesh(s,crease),c.wool,float3_0);
    oval(s,c,envelope,"WaxSeal",c.wax,v(0,-0.014,0.015),v(0.037,0.037,0.012));
    oval(s,c,envelope,"SealCenter",c.wax,v(0,-0.014,0.024),v(0.03,0.03,0.006));
    slab(s,envelope,"Stamp",c.gold,v(0,-0.014,0.03),v(0.021,0.021,0.005),0.002,z(0.7854));
}

fn jacket(s: Scene&, c: Palette) {
    var jacket0 = Mesh {};
    lathe_profile(jacket0,[float2 { 0,-0.042 },float2 { 0.119,-0.038 },float2 { 0.169,-0.016 },
        float2 { 0.185,0.006 },float2 { 0.194,0.041 },float2 { 0.186,0.166 },
        float2 { 0.16,0.253 },float2 { 0.116,0.294 },float2 { 0,0.298 }],48,60,true);
    part(s,CHEST,"Tunic",add_mesh(s,jacket0),c.coat,float3_0,floatq_identity,v(1,1,0.87));
    var hem = Mesh {};
    ring(hem,0.17,0.195,0.027,0.007,48);
    part(s,CHEST,"Hem",add_mesh(s,hem),c.trim,v(0,0.023,0),floatq_identity,v(1,1,0.87));
    for i in 3 {
        oval(s,c,CHEST,str("Fastener",i),c.gold,v(0,0.063+0.064*i,0.167-0.005*i),rgb(0.014));
    }
    oval(s,c,CHEST,"Scarf",c.wool,v(0,0.276,0.009),v(0.185,0.058,0.175),z(0.043));
    oval(s,c,CHEST,"Knot",c.wool,v(0.092,0.246,0.142),v(0.044,0.04,0.042));
    slab(s,CHEST,"ScarfEnd",c.wool,v(0.111,0.195,0.157),v(0.066,0.126,0.031),0.014,z(0.31));
}

fn limbs(s: Scene&, c: Palette, b: Build, mail: bool) {
    for i in 2 {
        let label = if i == 0 { "L" } else { "R" };
        let hip = 5+3*i;
        let arm = 11+3*i;
        oval(s,c,hip,str("Thigh",label),c.trim,v(0,-0.5*b.thigh,0),v(0.067,0.5*b.thigh+0.039,0.07));
        oval(s,c,hip+1,str("Shin",label),c.umber,v(0,-0.5*b.shin,0),v(0.061,0.5*b.shin+0.047,0.064));
        oval(s,c,hip+1,str("KneePad",label),c.trim,float3_0,rgb(0.061));
        let foot = hip+2;
        slab(s,foot,str("Sole",label),c.trim,v(0,-0.051,0.04),v(0.158,0.038,0.239),0.017);
        slab(s,foot,str("Boot",label),c.wool,v(0,-0.006,0.04),v(0.154,0.103,0.235),0.049);
        oval(s,c,foot,str("Cuff",label),c.wool,v(0,0.036,0),v(0.078,0.049,0.08));
        oval(s,c,arm,str("Sleeve",label),c.coat,v(0,-0.091,0),v(0.077,0.161,0.081));
        oval(s,c,arm+1,str("Forearm",label),c.umber,v(0,-0.094,0),v(0.054,0.152,0.056));
        oval(s,c,arm,str("Braid",label),c.wool,v(0,-0.162,0),v(0.073,0.031,0.076));
        let wrist = arm+2;
        let hold = i == 0 && mail;
        let hand = add_node(s,wrist,at(if hold { float3_0 } else { v(0,-0.039,0) }),str("Hand",label));
        oval(s,c,hand,str("Palm",label),c.umber,float3_0,v(0.068,0.073,0.044));
        if hold {
            oval(s,c,hand,"Thumb",c.umber,v(0.003,0.006,0.052),v(0.04,0.028,0.019),z(0.24));
            letter(s,c);
        } else {
            oval(s,c,hand,str("Pad",label),c.rose,v(0,0.003,0.04),v(0.036,0.029,0.008));
            for j in 3 {
                let p = v((j-1)*0.041,if j == 1 { -0.066 } else { -0.053 },0);
                oval(s,c,hand,str("Finger",label,j),c.umber,p,v(0.026,0.037,0.029));
                oval(s,c,hand,str("Print",label,j),c.rose,p+v(0,-0.009,0.026),v(0.013,0.015,0.007));
            }
        }
    }
}

fn character(s: Scene&, actor: const rig::Skeleton&, b: Build, take: Take, mail: bool) {
    let labels = names();
    for &joint,i in actor.joints {
        let local = rig::combine(joint.bind,joint.delta);
        assert(add_node(s,joint.parent,Transform { local.translation,local.rotation },labels[i]) == i);
    }
    let c = colors(s);
    trail(s,c);
    jacket(s,c);
    face(s,c,take);
    limbs(s,c,b,mail);
}
