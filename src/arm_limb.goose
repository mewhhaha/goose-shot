// Open shoulder-to-wrist study. The central bend has dedicated rows so
// the inner crease and outer stretch keep their own material coordinates.
namespace arm;
import .arm_envelope;
import .fat;
import .skin;

struct Layout { upper: i64 = 14, bend: i64 = 10, lower: i64 = 12, sides: i64 = 20 }

fn valid(layout: Layout) -> bool {
    layout.upper >= 3 && layout.upper <= 512 && layout.bend >= 4 && layout.bend <= 512 &&
    layout.lower >= 3 && layout.lower <= 512 && layout.sides >= 6 && layout.sides <= 512
}

fn elbow_v(layout: Layout) -> f32 {
    (layout.lower+layout.bend*0.5)/(layout.upper+layout.bend+layout.lower)
}

fn shape(a: Contour, b: Contour, t: f32) -> Contour {
    Contour { lerp(a.top,b.top,t),lerp(a.bottom,b.bottom,t),
              lerp(a.breadth,b.breadth,t),lerp(a.skew,b.skew,t) }
}

fn limb(out: Mesh&, s: const rig::Skeleton&, model: const bone::Model&, ids: Rig,
        front: const muscle::Sample&, back: const muscle::Sample&, layout: Layout = Layout {}) -> bool {
    if !valid(layout) || model.bones.len < 4 || ids.humerus != model.bones[1].joint ||
       front.report.status != muscle::Status.Ok || back.report.status != muscle::Status.Ok ||
       front.sections.len == 0 || back.sections.len == 0 { return false; }
    for id in [ids.humerus,ids.elbow,ids.palm] { if id < 0 || id >= s.joints.len { return false; } }
    let shaft .= model.bones[1];
    let f = bone::frame(s,shaft);
    let joint = s.joints[ids.elbow].world;
    let palm = s.joints[ids.palm].world;
    let forward = rotate(joint.rotation,v(ids.side,0,0));
    let bend = clamp(1.0-dot(f.axis,forward),0.0,1.0);
    if dot(f.axis,forward) < -0.5 { return false; }
    let span = 0.317*min(ids.shape.forearm,ids.shape.upper);
    let u = 1.0-span/ids.shape.upper;
    let v0 = span/ids.shape.forearm;
    let size = ids.shape.width*ids.shape.upper/0.31;
    let start = joint.translation-f.axis*span;
    let finish = joint.translation+forward*span;
    let circle = mesh_circle(layout.sides);
    let rim = circle[..layout.sides];
    let elbow = Contour { 0.028*size,0.027*size,0.025*size,0 };
    let forearm = Contour { 0.032*size,0.028*size,0.029*size,0 };
    let wrist = Contour { 0.017*size,0.016*size,0.025*size,0 };
    var points: float3[>..] = [];
    for i in layout.upper+1 {
        let t = 0.03+(u-0.03)*i/layout.upper;
        let center = lerp(f.proximal,f.distal,t);
        let c = smooth_contour(f,shaft.radius,t,front,back,ids.side);
        let taper = ease(ramp(t,u-0.22,u),Ease.Smooth);
        section(points,center,f.up,f.side,shape(c,elbow,taper),rim);
    }
    for i in 1..layout.bend+1 {
        let t: f32 = i*1.0/layout.bend;
        let a = lerp(start,joint.translation,t);
        let b = lerp(joint.translation,finish,t);
        let center = lerp(a,b,t);
        let up = cross(f.side,normalize(b-a));
        var c = shape(elbow,forearm,ease(t,Ease.Smooth));
        let k = 4*t*(1-t);
        // Keep the outside of the joint over the hinge as the inner
        // centreline cuts across the bend.
        c.bottom += bend*span*0.313*k*k;
        c.top -= bend*size*0.004*k*k;
        section(points,center,up,f.side,c,rim);
    }
    for i in 1..layout.lower+1 {
        let t: f32 = i*1.0/layout.lower;
        let along = v0+(1-v0)*t;
        let twist = ease(t,Ease.Smooth);
        let axis = rig::interpolate(joint,palm,twist);
        let simple = joint.translation+forward*(ids.shape.forearm*along);
        let target = lerp(joint.translation,palm.translation,along);
        let center = lerp(simple,target,twist);
        let up = rotate(axis.rotation,v(0,1,0));
        let side = rotate(axis.rotation,v(0,0,ids.side));
        section(points,center,up,side,shape(forearm,wrist,ease(t,Ease.Smooth)),rim);
    }
    let count = out.positions.len;
    loft(out,points[..],layout.sides,LoftOptions {});
    out.positions.len > count
}

// A procedural residual sculpt in the local support normal. Author a
// separate shape for the small diagonal fold revealed by a palm turn.
fn crease(out: skin::Change[>..]&, b: const skin::Binding&, layout: Layout, twist: bool = false) -> bool {
    if !valid(layout) || b.pins.len == 0 { return false; }
    out.clear();
    for uv,i in b.uvs {
        if i != b.vertices[i] { continue; }
        let along = (elbow_v(layout)-uv.y)*(layout.upper+layout.bend+layout.lower);
        let radial = trig::cos(6.28318531*uv.x);
        let inner = max(0.0,radial);
        let outer = max(0.0,-radial);
        var delta: f32 = 0;
        if twist {
            let side = trig::sin(6.28318531*uv.x);
            let d = along-1.6-side*1.8;
            delta = -0.00072*inner*trig::exp2(-2.2*d*d);
        } else {
            let ridge = abs(along)-0.88;
            let fold = 0.00135*trig::exp2(-3.5*ridge*ridge)-0.00175*trig::exp2(-5.4*along*along);
            delta = inner*inner*fold+outer*outer*0.00082*trig::exp2(-0.2*along*along);
        }
        if abs(delta) > 0.000001 { out.push(skin::Change { i as i32,v(0,0,delta) }); }
    }
    true
}

// Paint the upper arm from the authored station range. Tighten the
// attachment near joints to leave room for the inside of the elbow.
fn padding(out: fat::State&, support: const Mesh&, layout: Layout, thickness: f32 = 0.008,
           settings: fat::Settings = fat::Settings {}) -> fat::Report {
    if !valid(layout) || !is_finite(thickness) || thickness < 0 { return fat::Report { fat::Status.BadMap }; }
    var paint: fat::Paint[>..] = [];
    for uv in support.uvs {
        let t = (1-uv.y)*(layout.upper+layout.bend+layout.lower)/layout.upper;
        let k = ease(ramp(t,0.03,0.42),Ease.Smooth)*(1-ease(ramp(t,0.59,0.94),Ease.Smooth));
        paint.push(fat::Paint { 0,1,k });
    }
    let firm = fat::Region { thickness:min(0.002,thickness),attachment:1 };
    let soft = fat::Region { thickness:thickness,attachment:0.38 };
    fat::bind(out,support,[firm,soft],paint[..],settings)
}

fn cover(out: skin::Binding&, tissue: const Mesh&, levels: i64 = 1,
         distance0: f32 = 0.0035, slide: f32 = 0.93, reach: f32 = 0.0023,
         settings: skin::Settings = skin::Settings {}) -> skin::Report {
    if !mesh_positive(distance0) || !(slide >= 0 && slide <= 1) || levels < 0 || levels > 3 ||
       asset::check_mesh(tissue,asset::whole_mesh(tissue)).len > 0 { return skin::Report { skin::Status.BadMesh }; }
    var detail = Mesh {};
    asset::copy_part(detail,tissue,asset::whole_mesh(tissue));
    subdivide(detail,levels);
    var paint: skin::Paint[>..] = [];
    for &p,i in detail.positions {
        p += detail.normals[i]*distance0;
        let t = 1-detail.uvs[i].y;
        let k = ease(ramp(t,0,0.1),Ease.Smooth)*(1-ease(ramp(t,0.7,1.0),Ease.Smooth));
        paint.push(skin::Paint { slide*k,reach });
    }
    skin::bind(out,tissue,detail,paint[..],settings)
}
