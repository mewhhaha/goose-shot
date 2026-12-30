// An upper arm support follows both the bone shaft and muscle surfaces.
// Cross sections remain indexed by material station as the elbow moves.
namespace arm;
import .muscle;

struct Contour { top: f32, bottom: f32, breadth: f32, skew: f32 }

fn extent(path: const muscle::Sample&, f: bone::Frame, center: float3, radius: f32, sign: f32) -> f32, f32 {
    var height = radius*2.0;
    var width = radius*2.0;
    for ring in path.sections {
        let q = ring.center-center;
        let x = dot(q,f.axis);
        // Parabolic support gives a smooth falloff between ring centres.
        let reach = ring.radius+0.38*radius-x*x/(2*(2.5*radius+ring.radius));
        height = max(height,sign*dot(q,f.up)+reach);
        width = max(width,abs(dot(q,f.side))+reach);
    }
    return height,width;
}

fn contour(f: bone::Frame, radius: f32, t: f32, front: const muscle::Sample&,
           back: const muscle::Sample&) -> Contour {
    let center = lerp(f.proximal,f.distal,t);
    let top,w1 = extent(front,f,center,radius,1);
    let bottom,w2 = extent(back,f,center,radius,-1);
    let breadth = max(w1,w2);
    let skew = 0.53*radius*ramp(min(top,bottom),2*radius,3*radius);
    Contour { top,bottom,breadth,skew }
}

fn smooth_contour(f: bone::Frame, radius: f32, t: f32, front: const muscle::Sample&,
                  back: const muscle::Sample&, mirror: f32) -> Contour {
    var c = Contour { 0,0,0,0 };
    for j in 9 {
        let neighbor = contour(f,radius,t+(j-4)*0.021,front,back);
        let weight: f32 = (5-abs(j-4))/25.0;
        c.top += neighbor.top*weight;
        c.bottom += neighbor.bottom*weight;
        c.breadth += neighbor.breadth*weight;
        c.skew += neighbor.skew*weight*mirror;
    }
    c
}

fn section(points: float3[>..]&, center: float3, up: float3, side: float3, c: Contour, circle: const float2[:]) {
    let h = (c.top+c.bottom)*0.5;
    let shift = (c.top-c.bottom)*0.5;
    for uv in circle {
        points.push(center+up*(shift+uv.x*h)+side*(uv.y*c.breadth+uv.x*c.skew));
    }
}

// Append an open tube between shoulder and elbow. Smooth the support
// heights over a fixed physical span, separately from the render density.
fn envelope(out: Mesh&, skeleton: const rig::Skeleton&, model: const bone::Model&, ids: Rig,
            front: const muscle::Sample&, back: const muscle::Sample&,
            rows: i64 = 20, sides: i64 = 24) -> bool {
    if rows < 3 || rows > 1024 || sides < 4 || sides > 1024 || model.bones.len < 2 ||
       ids.humerus != model.bones[1].joint || ids.humerus < 0 || ids.humerus >= skeleton.joints.len ||
       front.report.status != muscle::Status.Ok || back.report.status != muscle::Status.Ok ||
       front.sections.len == 0 || back.sections.len == 0 { return false; }
    let shaft .= model.bones[1];
    let f = bone::frame(skeleton,shaft);
    let circle = mesh_circle(sides);
    let mirror: f32 = if ids.side > 0 { 1 } else { -1 };
    var points: float3[>..] = [];
    for i in rows+1 {
        let t: f32 = 0.03+0.93*i/rows;
        let center = lerp(f.proximal,f.distal,t);
        let c = smooth_contour(f,shaft.radius,t,front,back,mirror);
        section(points,center,f.up,f.side,c,circle[..sides]);
    }
    let before = out.positions.len;
    loft(out,points[..],sides,LoftOptions {});
    out.positions.len > before
}
