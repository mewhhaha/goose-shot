// After rain. A wet heel slips on the third step. Scrub back from
// f135 to f56 or compare --pass roughness with --pass albedo.
import shot from "../../src";

var path = marks::Track {};
var prints = marks::Layer {};

fn along(x: f32, z: f32) -> float3 { v(0.9*x+0.436*z,0,0.9*z-0.436*x) }

// A separate, mirrored mask for each foot. Carve grooves through the
// center lugs, keep the outer rim and break up the contact with grit.
fn tread(s: Scene&, side: f32) -> i32 {
    var texels: float3[>..] = [];
    for j in 384 {
        for i in 192 {
            let u = (i+0.5)/96-1;
            let x: f32 = side*u;
            let y: f32 = 2-(j+0.5)/96;
            let grain = texture::noise(v(x,y,0)*61,23);
            let smear = texture::noise(v(x,y,0)*9,5);
            let h = y+0.042*(grain+smear-1);
            let a = x+0.078*(h-0.72);
            let toe = a*a*1.17+(h-0.74)*(h-0.74)*0.82;
            let b = abs(x-0.09)/0.75;
            let c = abs(h+1.29)/0.58;
            let heel = b*b*b*b+c*c*c*c;
            var k: f32 = 0;
            if toe < 1 || heel < 1 || (h > -0.85 && h < 0.21 && x > 0.15 && x < 0.64) {
                let lateral = abs(x);
                let pitch = if h > -0.5 { h-0.49*lateral } else { -h+0.36*lateral };
                let rib = fract(pitch*2.85);
                let rim = toe < 1 && toe > 0.82;
                let cut = abs(lateral-0.53) < 0.05 && h < 1.54;
                if !cut && (rib > 0.21 || rim) && abs(h+0.54) > 0.08 {
                    k = clamp(0.61+0.55*smear+0.4*grain,0.0,1.0);
                    if grain < 0.21 { k *= 0.36; }
                } else { k = 0.24*smear; }
            } else if grain > 0.88 && smear > 0.57 { k = 0.72; }
            texels.push(rgb(k));
        }
    }
    let id,error = texture_linear(s,192,384,texels);
    assert(error == "");
    id
}

fn walk(s: Scene&, time: f32) {
    let masks = [tread(s,-1),tread(s,1)];
    var brush = marks::Brush {
        projector: decal::Projector {
            receiver: 0,outward: v(0,1,0),up: v(1,0,0),size: float2 { 0.61,1.22 },
            behind: 0.015,ahead: 0.01,
            paint: decal::Paint { color: v(0.006,0.023,0.04),color_mix: 1,
                                  roughness: 0.125,roughness_mix: 1 },
        },
        color: marks::Fade { 1.28,2.4 },
        roughness: marks::Fade { 0.56,1.84 },
    };
    for i in 5 {
        let side: f32 = if i%2 == 0 { -1 } else { 1 };
        let t: f32 = 0.49*i;
        let heading = unit(along(1,side*0.21));
        let p = along((i-2)*1.24,side*0.24);
        brush.projector.mask = masks[i%2];
        brush.projector.center = p;
        brush.projector.up = heading;
        if i == 2 {
            var skid = brush;
            skid.projector.size = float2 { 0.35,0.24 };
            skid.projector.mask = -1;
            skid.projector.edge = 0.36;
            skid.projector.opacity = 0.62;
            let heel = p-heading*0.39;
            let slide = [marks::Knot { t-0.16,heel-along(0.59,0.22),0.44 },
                         marks::Knot { t-0.1,heel-along(0.28,0.14),0.72 },
                         marks::Knot { t,heel }];
            assert(marks::stroke(path,s,100,skid,slide) == "");
        }
        assert(marks::stamp(path,s,i,t,brush) == "");
    }
    let report = marks::seek(s,prints,path,time,16);
    assert(report.error == "" && report.discarded == 0);
}

fn paving(s: Scene&) {
    var tile = Mesh {};
    rounded_box(tile,v(1.472,0.12,0.734),0.013,2);
    var platform = Mesh {};
    for j in -2..3 {
        for i in -3..4 {
            let x: f32 = i*1.48+0.74*(j&1);
            let center = along(x,j*0.742)+v(0,-0.06,0);
            let t = Transform { center,spin(v(0,1,0),0.451) };
            assert(append_transformed(platform,tile,t) == "");
        }
    }
    let patina = pattern_texture(s,Pattern {
        kind: PatternKind.Noise,a: v(0.072,0.114,0.155),b: v(0.28,0.37,0.44),
        scale: v(78,1,54),seed: 125 });
    instance(s,add_mesh(s,platform),Transform {},Material { albedo: float3_1,texture: patina,roughness: 0.51 });
    var bed = Mesh {};
    plane(bed,12,10);
    instance(s,add_mesh(s,bed),at(v(0,-0.04,0)),Material { albedo: rgb(0.016) });
    let metal = add_material(s,Material { albedo: v(0.18,0.21,0.24),metallic: 0.7,roughness: 0.33 });
    let brass = add_material(s,Material { albedo: v(1,0.53,0.086),metallic: 0.68,roughness: 0.28 });
    let angle = spin(v(0,1,0),0.451);
    var rim = Mesh {};
    rounded_box(rim,v(10,0.04,0.07),0.006,1);
    let stripe = add_mesh(s,rim);
    var grate = Mesh {};
    rounded_box(grate,v(0.058,0.025,0.31),0.008,1);
    let bar = add_mesh(s,grate);
    for side in [-1,1] {
        for z in [1.73,2.26,2.38] {
            instance(s,stripe,Transform { along(0,(z as f32)*side)+v(0,-0.014,0),angle },brass);
        }
        for i in -42..43 {
            instance(s,bar,Transform { along(i*0.104,2.055*side)+v(0,-0.014,0),angle },metal);
        }
    }
}

fn leaf(s: Scene&, center: float3, scale: f32, angle: f32, color: float3) {
    var m = Mesh {};
    let start = v(0,0.08,0.24);
    let tip = v(0,0.13,-1);
    let edge = [tip,v(0.15,0,-0.59),v(0.29,0.02,-0.65),v(0.24,0,-0.23),
        v(0.6,0.06,-0.52),v(0.58,0.11,-0.32),v(0.93,0.23,-0.29),
        v(0.75,0.12,-0.11),v(0.84,0.09,-0.08),v(0.39,0,0.18),
        v(0.64,0.1,0.34),v(0.31,0.03,0.38),v(0.34,0.05,0.58),v(0,0.02,0.45)];
    for side in [-1,1] {
        for i in 1..edge.len {
            let k = m.positions.len;
            for p in [start,edge[i],edge[i-1]] {
                mesh_vertex(m,p*v(side,1,1),v(0,1,0),float2_0);
                assert(paint_vertex(m,m.positions.len-1,float4 { 1,0.6-p.z*0.4,0.9,1 }));
            }
            if side > 0 { mesh_face(m,k,k+1,k+2); }
            else { mesh_face(m,k,k+2,k+1); }
        }
        for i in [4,6,10] { sweep(m,[start,edge[i]*v(side,1,1)],0.009,4,true); }
    }
    sweep(m,[tip,start,v(-0.02,0.04,0.64),v(-0.15,0.18,1.14)],0.018,5,true);
    let t = Transform { center+v(0,0.006,0),spin(v(0,1,0),angle),rgb(scale) };
    instance(s,add_mesh(s,m),t,Material { albedo: color,roughness: 0.43 });
}

fn draw(s: Scene&, f: Frame) {
    paving(s);
    walk(s,f.time);
    let red = v(0.98,0.086,0.007);
    let gold = v(1,0.51,0.028);
    leaf(s,along(-2.51,-0.99),0.26,1.06,red);
    leaf(s,along(-2.16,-1.23),0.16,-0.2,gold);
    leaf(s,along(0.84,1.18),0.24,-1.19,gold);
    leaf(s,along(2.42,1.47),0.39,-0.26,red);
    leaf(s,along(2.64,1.24),0.16,0.69,gold);
    leaf(s,along(-0.76,-1.46),0.17,0.18,gold);
    s.camera = Camera { eye: v(0,6.6,3.8),aim: float3_0,ortho_height: 3.55 };
    directional(s,v(-0.81,-0.69,-0.14),0.7,v(2.95,2.28,1.55));
    area_light(s,v(0.4,3.8,-1.9),float3_0,v(0,1,0),4.4,0.58,v(27,46,74));
    point_light(s,v(-2.8,1.72,-2.14),v(8,12,18));
    s.environment = v(0.15,0.25,0.4);
}

fn main() {
    film(Film { title: "After rain", frames: 141,fps: 24,grade: Grade { denoise: 0.26 },
        render: Render { width: 640,height: 360,spp: 4,jobs: 2 } },draw);
}
