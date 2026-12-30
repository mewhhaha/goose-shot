namespace postmark;
import .postmark;
import .postmark_outfit;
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

fn trail(s: Scene&, actor: const rig::Skeleton&, c: Palette) {
    // Smooth band edges, with distal bends following the pelvis in time.
    let path = spline(brush_path(),18,false);
    let pivot = rest(actor,TAIL);
    var spine: SweepPoint[>..] = [];
    for p,i in path {
        let t: f32 = (i as f32)/(path.len-1);
        let width = 0.06+0.047*trig::sin(2.07*t);
        let k = ramp(t,0.78,1);
        spine.push(SweepPoint { pivot+p,width*sqrt(max(0.0004,1-k*k)) });
    }
    let sides = 32;
    var tube = Mesh {};
    sweep(tube,spine,sides,false);
    var mesh = Mesh {};
    var weights: rig::Weights[>..] = [];
    let last = path.len-1;
    for i in path.len {
        let row = i*(sides+1);
        let band = smooth(trig::sin(tube.uvs[row].y*26.7+1.6),-0.42,0.42);
        let color = lerp(v(0.255,0.05,0.029),v(0.858,0.201,0.063),band);
        let u: f32 = (i as f32)/18;
        let w = if u < 2.5 {
            rig::pair(TAIL,TAIL_BONES,smooth(u,1.42,2.50))
        } else if u < 3.5 {
            rig::pair(TAIL_BONES,TAIL_BONES+1,smooth(u,2.5,3.5))
        } else {
            rig::pair(TAIL_BONES+1,TAIL_BONES+2,smooth(u,3.5,4.52))
        };
        // Keep the transported sweep normals, sharing the first and last column.
        for j in sides {
            let id = sew(mesh,weights,tube.positions[row+j],w,color);
            mesh.normals[id] = tube.normals[row+j];
        }
        if i > 0 { join_rings(mesh,(i-1)*sides,i*sides,sides); }
    }
    let start = mesh.colors[0];
    let tip = mesh.colors[last*sides];
    close_ring(mesh,weights,0,sides,pivot,pin(TAIL),true,v(start.x,start.y,start.z));
    close_ring(mesh,weights,last*sides,sides,pivot+path[last],pin(TAIL_BONES+2),false,v(tip.x,tip.y,tip.z));
    mesh.normals[mesh.normals.len-2] = normalize(path[0]-path[1]);
    mesh.normals[mesh.normals.len-1] = normalize(path[last]-path[last-1]);
    let err = rig::attach(s,actor,mesh,weights,c.stripe,"Brush");
    if err != "" { fail(err); }
}

// One continuous surface from the bridge of the nose to the chin. Sample
// the same profile when seating the eyes, nose, freckles and mouth.
fn fur_blend(t: f32, a: f32, b: f32) -> f32 { ease(ramp(t,a,b),Ease.Smooth) }
fn face_sq(d: f32) -> f32 { d*d }
fn head_width(t: f32) -> f32 {
    0.302*(1-0.085*t+0.064*trig::exp2(-face_sq((t+0.26)/0.31)))
}
fn fur_depth(px: f32, py: f32, depth: f32) -> f32 {
    let h = py+0.108;
    let bridge = 0.255+0.31*h-1.6*px*px-1.55*h*h;
    let cheek = 0.005*trig::exp2(-face_sq((abs(px)-0.073)/0.048)-face_sq((py+0.061)/0.026));
    let radius = face_sq(px/0.183)+face_sq(h/0.126);
    depth+fur_blend(depth,0,0.12)*trig::exp2(-2.6*radius*radius)*(bridge+cheek-depth)
}
fn face_depth(px: f32, py: f32) -> f32 {
    let t = py/0.233;
    fur_depth(px,py,0.231*(1-0.062*t)*sqrt(1-t*t-face_sq(px/head_width(t))))
}

fn fur_color(p: float3) -> float3 {
    let h = p.y;
    let u = abs(p.x);
    let coat = lerp(v(0.42,0.046,0.021),v(0.935,0.192,0.037),fur_blend(h,-0.177,0.1));
    let cream = lerp(v(0.91,0.643,0.42),v(1,0.882,0.692),fur_blend(h,-0.21,-0.046));
    let tear = u-0.117+0.57*h+0.48*h*h;
    let stripe = (1-fur_blend(abs(tear),0.032,0.073))*(1-fur_blend(h,0.014,0.066));
    let patch = lerp(coat,v(0.242,0.041,0.025),stripe);
    let edge = 0.055-5.3*face_sq(u-0.295)-h;
    let offset = tear-0.045;
    let corner = (offset+edge-sqrt(face_sq(edge-offset)+0.0016))*0.5;
    let ruff = fur_blend(corner,-0.017,0.017);
    let face0 = lerp(patch,cream,ruff*fur_blend(p.z,0.001,0.102));
    let peak = -0.023-2.4*u*u;
    let bib = (1-fur_blend(h,peak-0.012,peak+0.012))*(1-fur_blend(u+0.34*h,0.096,0.121));
    let bib0 = max(bib,1-fur_blend(h,-0.222,-0.157));
    let face1 = lerp(face0,cream,bib0*fur_blend(p.z,-0.048,0.103));
    let blush = trig::exp2(-face_sq((u-0.112)/0.038)-face_sq((h+0.08)/0.023));
    let face2 = lerp(face1,v(1,0.311,0.176),0.53*blush);
    lerp(coat,face2,fur_blend(p.z,-0.043,0.053))
}

fn portrait(s: Scene&, c: Palette) {
    var m = Mesh {};
    let around = 160;
    let rows = 96;
    round_base(m,around,rows);
    // Concentrate meridians at the eyes. The back needs fewer paint samples.
    for &p,i in m.positions {
        let t = p.y;
        // Rotate the meridians without reversing the winding.
        // Game engines cull back faces even when the studio shows both.
        let angle = trig::atan2(p.z,-p.x);
        let a = angle-0.47*trig::sin(angle);
        let r = sqrt(max(0.0,1-t*t));
        let px = head_width(t)*r*trig::sin(a);
        let py = 0.233*t;
        let pz = 0.231*(1-0.062*t)*r*trig::cos(a);
        p = v(px,py,fur_depth(px,py,pz));
        let color = fur_color(p);
        assert(paint_vertex(m,i,float4 { color.x,color.y,color.z,1 }));
    }
    recompute_normals(m);
    part(s,HEAD,"Face",add_mesh(s,m),c.stripe,float3_0);
}

// Pupil, iris and rim are adjacent patches of a single optical surface.
// Offset each circle vertically to catch a crescent of amber below the pupil.
// Each row stores its radius, horizontal offset and vertical offset.
fn eye_zone(m: Mesh&, from: float3, to: float3, rows: i64) {
    let circle = mesh_circle(40);
    for j in rows+1 {
        let arc = lerp(from,to,(j as f32)/rows);
        let row = m.positions.len;
        for d in circle {
            let px = d.x*arc.x+arc.y;
            let py = d.y*arc.x+arc.z;
            let p = v(px,py,1-px*px-py*py);
            mesh_vertex(m,p,normalize(v(2*px,2*py,1)),float2 { px,py }*0.39+float2 { 0.5,0.5 });
        }
        if j == 1 && from.x == 0 {
            for k in 40 { mesh_face(m,row-circle.len+k,row+k,row+k+1); }
        } else if j > 0 { mesh_strip(m,row,row-circle.len,40); }
    }
}

fn eyebrow(s: Scene&, c: Palette, label: const u8[:], side: f32, take: Take) {
    var m = Mesh {};
    uv_sphere(m,1,36,16);
    for &p in m.positions {
        let px = 0.119+0.048*p.x;
        let py = 0.085-0.01*p.x-0.009*p.x*p.x+0.018*(1-0.27*p.x)*p.y;
        p = v(px,py,face_depth(px,py)-0.002+0.006*p.z);
    }
    if side < 0 {
        for &p in m.positions { p.x = -p.x; }
        for &f in m.faces { f = int3 { f.x,f.z,f.y }; }
    }
    recompute_normals(m);
    let w = take.shapes;
    let lift = (0.034+0.018*side)*w[1]+(0.013-0.017*side)*w[2]+(0.04-0.016*side)*w[3]-0.044*take.blink;
    part(s,HEAD,str("Brow",label),add_mesh(s,m),c.cream,float3_0,x(-lift));
}

fn eyes(s: Scene&, c: Palette, take: Take) {
    let amber = finish(s,"Hazel",v(0.236,0.065,0.016),0.32);
    var stroke: SweepPoint[>..] = [];
    for j in 25 {
        let t: f32 = j/12.0-1;
        stroke.push(SweepPoint { v(0.044*t,0.006-0.014*t*t,-0.003*t*t),0.005*sqrt(1-0.997*t*t) });
    }
    var lid = Mesh {};
    sweep(lid,stroke,10,true);
    let lid0 = add_mesh(s,lid);
    let b = take.blink;
    let open = 1-0.9*b;
    for i in 2 {
        let label = if i == 0 { "L" } else { "R" };
        let side: f32 = i*2-1;
        var rim = Mesh {};
        var iris = Mesh {};
        let pupil = v(0.72,-0.067*side,0.06);
        let edge = v(0.87,-0.032*side,-0.018);
        eye_zone(rim,v(0,pupil.y,pupil.z),pupil,7);
        eye_zone(iris,pupil,edge,2);
        eye_zone(rim,edge,v(1.34,0,0),4);
        let eye0 = add_mesh(s,rim);
        let iris0 = add_mesh(s,iris);
        let px = 0.114*side;
        let py = 0.003-0.007*b;
        let center = v(px,py,face_depth(px,py)+0.0007-0.013*b*b);
        let eye = add_node(s,HEAD,Transform { center,mul(y(0.348*side),x(-0.248)) },str("Eye",label));
        let size = v(0.039,0.043*open,0.015-0.01*b);
        part(s,eye,str("Iris",label),eye0,c.ink,float3_0,floatq_identity,size);
        part(s,eye,str("Hazel",label),iris0,amber,float3_0,floatq_identity,size);
        oval(s,c,eye,str("Glint",label),c.paper,v(-0.26,0.35,0.811)*size,v(0.009,0.0098,0.0025)*open,mul(y(-0.23),x(-0.22)));
        oval(s,c,eye,str("Spark",label),c.paper,v(0.33,-0.27,0.81)*size,v(0.004,0.004,0.0019)*open);
        // Roll the lit dome into the fur as the curved lid closes over it.
        part(s,eye,str("Lid",label),lid0,c.ink,v(0,0,0.013*b*b-0.024*face_sq(1-b)));
        eyebrow(s,c,label,side,take);
    }
}

fn smile(s: Scene&, c: Palette, take: Take) {
    var nose = Mesh {};
    uv_sphere(nose,1,40,24);
    for &p,i in nose.positions {
        let k = 1+0.39*p.y;
        let n = nose.normals[i];
        nose.normals[i] = normalize(v(n.x/k,n.y-0.39*p.x*n.x/k,n.z));
        p.x *= k;
    }
    part(s,HEAD,"Nose",add_mesh(s,nose),c.ink,v(0,-0.054,face_depth(0,-0.054)),x(-0.15),v(0.036,0.023,0.021));
    for i in 2 {
        let label = if i == 0 { "L" } else { "R" };
        let side: f32 = i*2-1;
        oval(s,c,HEAD,str("Freckle",label),c.umber,v(0.088*side,-0.081,face_depth(0.088,-0.081)),rgb(0.004));
        oval(s,c,HEAD,str("Dot",label),c.umber,v(0.102*side,-0.073,face_depth(0.102,-0.073)),rgb(0.003));
    }
    let ink0 = finish(s,"Cocoa",v(0.048,0.006,0.012),0.72);
    let w = take.shapes;
    let width = 0.053+0.018*w[2]-0.025*w[3];
    let height = 0.009-0.005*w[0]+0.035*w[1]+0.01*w[2]+0.022*w[3];
    // Follow the hinge through the cue, then fit the mouth to the local
    // tangent of the muzzle so the opening stays seated as the jaw drops.
    let jaw = s.nodes[JAW].local;
    let rest = v(0,-0.105,face_depth(0,-0.105));
    let swing = jaw.translation+rotate(jaw.rotation,rest-jaw.translation);
    let py = swing.y+0.0025*w[0]-0.0015*w[1]+0.002*w[2];
    let slope = trig::atan2(face_depth(0,py+0.001)-face_depth(0,py-0.001),0.002 as f32);
    let center = rotate(conjugate(jaw.rotation),v(0,py,face_depth(0,py)+0.0006)-jaw.translation);
    let pitch = mul(conjugate(jaw.rotation),x(slope));
    // Godot 4.7.2 can mix animated rotation into nonuniform scale on
    // import. Orient one rigid parent and animate each contour below it.
    let plane = add_node(s,JAW,Transform { center,pitch },"LipPlane");
    let bend = face_depth(0,py)-face_depth(width,py);
    var mouth = Mesh {};
    uv_sphere(mouth,1,44,22);
    for &p in mouth.positions {
        p.y = 0.54*p.x*p.x+(0.76-0.11*p.y)*p.y;
        p.z = (if p.z > 0 { 0.19 } else { 3.2 })*p.z-p.x*p.x;
    }
    recompute_normals(mouth);
    part(s,plane,"Mouth",add_mesh(s,mouth),ink0,float3_0,floatq_identity,v(width,height,bend));

    // A soft upturn at rest, a broad flashed smile on E, a round aperture
    // on O. All contours and their depths follow the jaw's tangent plane.
    let call = w[1]+w[2]+w[3];
    let curl = 1-0.49*w[0]-0.88*call;
    var lip = Mesh {};
    uv_sphere(lip,1,44,16);
    for &p in lip.positions {
        p.y = 1.91*p.x*p.x-0.74+0.53*p.y;
        p.z = (if p.z > 0 { 0.21 } else { 1.0 })*p.z-p.x*p.x;
    }
    recompute_normals(lip);
    let extent = 1.18-0.77*call;
    part(s,plane,"Smile",add_mesh(s,lip),ink0,float3_0,floatq_identity,
         v(width*extent,0.009*curl,bend*extent*extent));
    let round0 = 0.02+0.98*fur_blend(w[3],0,0.78);
    oval(s,c,plane,"Round",ink0,v(0,0.001,0.002*(round0-1)),
         v(width*1.24*round0,height*1.015*round0,0.0014*round0));
    var tongue = Mesh {};
    uv_sphere(tongue,1,36,14);
    for &p in tongue.positions {
        p.y = 0.47*p.x*p.x+p.y;
        p.z -= 0.96*p.x*p.x;
    }
    recompute_normals(tongue);
    let show = 0.02+0.98*(w[1]+0.62*w[2]+0.93*w[3]);
    part(s,plane,"Tongue",add_mesh(s,tongue),c.rose,
         v(0,-0.46*height,0.0019-0.004*(1-call)),floatq_identity,
         v(width*0.54*show,0.285*height*show,0.0014*show));
    var teeth = Mesh {};
    uv_sphere(teeth,1,32,14);
    for &p in teeth.positions {
        p.y += 0.71*p.x*p.x;
        p.z -= 2*p.x*p.x;
    }
    recompute_normals(teeth);
    let flash = 0.02+0.98*w[2];
    part(s,plane,"Teeth",add_mesh(s,teeth),c.paper,
         v(0,0.43*height,0.003-0.007*(1-flash)),floatq_identity,
         v(width*0.81*flash,height*0.23*flash,0.0018*flash));
}

// Turn a folded outer lip and an inset shell, then taper both towards the
// tip. The profiles meet on the same ring, including on the rear of the ear.
fn ear_section(s: Scene&, profile: const float2[:]) -> i32 {
    var m = Mesh {};
    lathe(m,profile,48);
    for &p,i in m.positions {
        let n = m.normals[i];
        let k = 1+0.38*p.z;
        m.normals[i] = normalize(v(n.x/k,-n.z+0.38*p.x*n.x/k,n.y));
        p = v(p.x*k,-p.z,p.y);
    }
    add_mesh(s,m)
}

fn ears(s: Scene&, c: Palette, take: Take) {
    let rim = ear_section(s,[float2 { 0,-0.36 },float2 { 0.6,-0.32 },float2 { 0.84,-0.23 },
        float2 { 0.95,-0.11 },float2 { 1,0.035 },float2 { 0.993,0.16 },float2 { 0.944,0.263 },
        float2 { 0.859,0.307 },float2 { 0.783,0.287 },float2 { 0.732,0.22 }]);
    let shell = ear_section(s,[float2 { 0.732,0.22 },float2 { 0.69,0.125 },float2 { 0.628,0.058 },
        float2 { 0.55,0.013 },float2 { 0.46,-0.023 }]);
    let lining = ear_section(s,[float2 { 0.46,-0.023 },float2 { 0.28,-0.053 },float2 { 0,-0.064 }]);
    let inside = finish(s,"Peach",v(0.82,0.196,0.125),0.72);
    let perk = 0.041*take.shapes[1]+0.026*take.shapes[3]-0.069*take.blink;
    for i in 2 {
        let label = if i == 0 { "L" } else { "R" };
        let side: f32 = i*2-1;
        let tilt = mul(y(0.32*side),z((perk-0.527)*side));
        let ear = add_node(s,HEAD,Transform { v(0.237*side,0.157,-0.029),tilt },str("Ear",label));
        let size = v(0.092,0.145,0.137);
        part(s,ear,str("Ruff",label),rim,c.cream,float3_0,floatq_identity,size);
        part(s,ear,str("Shell",label),shell,c.umber,float3_0,floatq_identity,size);
        part(s,ear,str("Inside",label),lining,inside,float3_0,floatq_identity,size);
    }
}

fn service_cap(s: Scene&, c: Palette) {
    let cap = add_node(s,HEAD,Transform { v(-0.006,0.188,0.014),mul(z(0.089),x(-0.09)) },"Cap");
    var crown = Mesh {};
    lathe(crown,[float2 { 0,-0.004 },float2 { 0.167,-0.002 },float2 { 0.197,0.01 },
        float2 { 0.215,0.025 },float2 { 0.22,0.047 },float2 { 0.216,0.066 },
        float2 { 0.204,0.082 },float2 { 0.18,0.096 },float2 { 0.137,0.109 },
        float2 { 0.082,0.116 },float2 { 0.038,0.117 },float2 { 0,0.113 }],64);
    part(s,cap,"Crown",add_mesh(s,crown),c.coat,float3_0,floatq_identity,v(1,1,0.9));
    var band = Mesh {};
    ring(band,0.153,0.195,0.046,0.007,64);
    part(s,cap,"Band",add_mesh(s,band),c.trim,v(0,-0.01,0),floatq_identity,v(1,1,0.922));
    var cord = Mesh {};
    torus(cord,0.196,0.0038,64,10);
    part(s,cap,"Cord",add_mesh(s,cord),c.gold,v(0,-0.003,0),floatq_identity,v(1,1,0.922));
    var brim = Mesh {};
    uv_sphere(brim,1,54,24);
    for &p in brim.positions {
        let arc = p.x*p.x;
        p = v(0.176*p.x,0.014*p.y-0.011*arc-0.012*p.z,0.17+0.096*p.z-0.098*arc);
    }
    recompute_normals(brim);
    part(s,cap,"Visor",add_mesh(s,brim),c.coat,v(0,-0.021,0));
    oval(s,c,cap,"Button",c.gold,v(0,0.117,0),v(0.017,0.009,0.017));
    // The turned lip wraps into the curved crown at the top and bottom.
    var badge = Mesh {};
    lathe(badge,[float2 { 0,-0.04 },float2 { 0.036,-0.038 },float2 { 0.041,-0.03 },
        float2 { 0.042,-0.007 },float2 { 0.041,-0.003 },float2 { 0.038,-0.001 },
        float2 { 0.027,0 },float2 { 0,0 }],48);
    part(s,cap,"Badge",add_mesh(s,badge),c.gold,v(0,0.05,0.2),x(1.47),v(1.23,1,0.97));
    oval(s,c,cap,"Enamel",c.trim,v(0,0.05,0.196),v(0.045,0.009,0.035),x(1.47));
    slab(s,cap,"BadgeLetter",c.gold,v(0,0.05,0.205),v(0.058,0.035,0.005),0.0025,x(-0.1));
    var fold = Mesh {};
    sweep(fold,[v(-0.027,0.015,0),v(0,-0.0035,0),v(0.027,0.015,0)],0.0027,8,true);
    part(s,cap,"BadgeFold",add_mesh(s,fold),c.trim,v(0,0.05,0.208),x(-0.1));
}

fn face(s: Scene&, c: Palette, take: Take) {
    portrait(s,c);
    eyes(s,c,take);
    smile(s,c,take);
    ears(s,c,take);
    service_cap(s,c);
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

fn jacket(s: Scene&, actor: const rig::Skeleton&, c: Palette) {
    coat(s,actor,c.stripe);
    for i in 3 {
        oval(s,c,CHEST,str("Fastener",i),c.gold,v(0,0.063+0.064*i,0.174-0.009*i),rgb(0.014));
    }
    oval(s,c,CHEST,"Scarf",c.wool,v(0,0.276,0.008),v(0.195,0.062,0.178),z(0.043));
    oval(s,c,CHEST,"Knot",c.wool,v(0.091,0.245,0.145),v(0.043,0.039,0.042));
    slab(s,CHEST,"ScarfEnd",c.wool,v(0.117,0.197,0.163),v(0.063,0.137,0.031),0.015,z(0.35));
}

// An asymmetric last flows continuously from a broad toe box into a
// narrow ankle. Roll the top cuff out and over the edge of the trousers.
fn boot(s: Scene&, actor: const rig::Skeleton&, c: Palette, foot: i32, label: const u8[:]) {
    slab(s,foot,str("Sole",label),c.trim,v(0,-0.051,0.04),v(0.158,0.038,0.239),0.017);
    let path = spline([
        v(-0.04,0.069,0.145),v(-0.027,0.077,0.157),v(-0.008,0.078,0.157),
        v(0.013,0.076,0.149),v(0.027,0.074,0.128),v(0.044,0.068,0.093),
        v(0.063,0.068,0.078),v(0.085,0.07,0.075),v(0.09,0.074,0.08),
        v(0.103,0.074,0.08),v(0.108,0.069,0.074),v(0.103,0.059,0.064),
        v(0.077,0.055,0.055)
    ],3,false);
    var m = Mesh {};
    let ankle = rest(actor,foot);
    var weights: rig::Weights[>..] = [];
    let count = 36;
    let ring0 = mesh_circle(count);
    for pt,i in path {
        let toe = 1-smooth(pt.x,0.012,0.069);
        let back = min(pt.z,pt.y);
        let half = (pt.z+back)*0.5;
        let base = m.positions.len;
        for q,j in ring0[..count] {
            let x0 = q.x*(1+0.34*toe*q.y*q.y);
            let z0 = -q.y*(1+0.34*toe*q.x*q.x);
            let p = ankle+v(x0*pt.y,pt.x,half*z0+pt.z-half);
            let weight = smooth(pt.x,-0.009,0.091);
            weights.push(rig::pair(foot,foot-1,weight));
            mesh_vertex(m,p,v(q.x,0,-q.y),float2 { j/36.0,(i as f32)/(path.len-1) });
        }
        if i > 0 { join_rings(m,base-count,base,count); }
    }
    let center = m.positions.len;
    mesh_vertex(m,ankle+v(0,-0.041,0.038),v(0,-1,0),float2_0);
    mesh_vertex(m,ankle+v(0,0.073,0),v(0,1,0),float2_0);
    weights.push(pin(foot));
    weights.push(rig::pair(foot,foot-1,smooth(0.073,-0.009,0.091)));
    fan(m,center,0,count,true);
    fan(m,center+1,center-count,count,false);
    recompute_normals(m);
    let err = rig::attach(s,actor,m,weights,c.wool,str("Boot",label));
    if err != "" { fail(err); }
}

// Smooth union of the palm and three toe lobes. Shoot the rays
// from inside the palm so all four volumes share one outer surface.
fn paw_distance(p: float3) -> f32 {
    var d = length((p-v(0,0.012,0))/v(0.071,0.082,0.054))-1;
    for j in 3 {
        let q = p-v((j-1)*0.041,if j == 1 { -0.058 } else { -0.044 },0.001);
        let toe = (length(q/v(0.027,0.035,0.035))-1)*0.48;
        let join = max(0.0,0.23-abs(d-toe));
        d = min(d,toe)-join*join/0.92;
    }
    d
}

fn paw(s: Scene&, c: Palette, wrist: i64, label: const u8[:], hold: bool) {
    let center = if hold { float3_0 } else { v(0,-0.046,0) };
    let hand = add_node(s,wrist,at(center),str("Hand",label));
    if hold {
        oval(s,c,hand,"PalmL",c.umber,v(0,0.009,-0.012),v(0.071,0.073,0.046));
        oval(s,c,hand,"Thumb",c.umber,v(0.003,0.006,0.052),v(0.04,0.028,0.019),z(0.24));
        letter(s,c);
        return;
    }
    // A single lobed paw pad keeps the three toes joined to the palm.
    var shape = Mesh {};
    round_base(shape,64,40);
    for &p,i in shape.positions {
        var lo: f32 = 0;
        var hi: f32 = 0.13;
        for step in 16 {
            let r = 0.5*(lo+hi);
            if paw_distance(p*r) > 0 { hi = r; } else { lo = r; }
        }
        p *= (lo+hi)*0.5;
        let h: f32 = 0.0001;
        let dx = v(h,0,0);
        let dy = v(0,h,0);
        let dz = v(0,0,h);
        shape.normals[i] = normalize(v(paw_distance(p+dx)-paw_distance(p-dx),
            paw_distance(p+dy)-paw_distance(p-dy),paw_distance(p+dz)-paw_distance(p-dz)));
    }
    part(s,hand,str("Palm",label),add_mesh(s,shape),c.umber,float3_0);
    oval(s,c,hand,str("Pad",label),c.rose,v(0,0.005,0.05),v(0.036,0.029,0.008));
    for j in 3 {
        let p = v((j-1)*0.04,if j == 1 { -0.062 } else { -0.05 },0.034);
        let rot = mul(y(0.21*(j-1)),x(0.31));
        oval(s,c,hand,str("Finger",label,j),c.rose,p,v(0.0125,0.015,0.0075),rot);
    }
}

fn limbs(s: Scene&, actor: const rig::Skeleton&, c: Palette, b: Build, mail: bool) {
    for i in 2 {
        let label = if i == 0 { "L" } else { "R" };
        trousers(s,actor,b,c.trim,i);
        boot(s,actor,c,(7+3*i) as i32,label);
        paw(s,c,13+3*i,label,i == 0 && mail);
    }
}

fn character(s: Scene&, actor: const rig::Skeleton&, b: Build, take: Take, mail: bool) {
    let labels = body::names();
    let helpers = helper_names();
    for &joint,i in actor.joints {
        let local = rig::combine(joint.bind,joint.delta);
        assert(add_node(s,joint.parent,Transform { local.translation,local.rotation },
                        if i < labels.len { labels[i] } else { helpers[i-labels.len] }) == i);
    }
    let c = colors(s);
    trail(s,actor,c);
    jacket(s,actor,c);
    face(s,c,take);
    limbs(s,actor,c,b,mail);
}
