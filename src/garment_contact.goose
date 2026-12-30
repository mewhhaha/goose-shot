// Sweep cloth points in the collider's own moving frame. Rigid transport
// includes rotation around the shaft, so a spinning cuff carries friction.
namespace garment;
import .bone;

struct Collider {
    joint: i32,
    a: float3, b: float3,   // equal endpoints specify a sphere
    radius: f32,
    friction: f32 = 0.32,
}
struct Hit { position: float3, touched: bool = false, crossing: bool = false }

fn local_point(pose: rig::Pose, point: float3) -> float3 {
    rotate(conjugate(pose.rotation),point-pose.translation)
}

fn world_point(pose: rig::Pose, point: float3) -> float3 {
    pose.translation+rotate(pose.rotation,point)
}

// Closest approach of a moving point to a stationary straight segment.
// Clamp the second parameter first, then minimize again on that end cap.
fn approach(p: float3, v0: float3, a: float3, b: float3) -> f32 {
    let edge = b-a;
    let r = p-a;
    let ee = length_sq(edge);
    let vv = length_sq(v0);
    if vv == 0 { return 0; }
    let rv = dot(r,v0);
    if ee == 0 { return clamp(-rv/vv,0.0,1.0); }
    let ev = dot(edge,v0);
    let re = dot(r,edge);
    let axis = cross(v0,edge);
    let det = length_sq(axis);
    let t: f32 = if det > 0 { clamp(dot(axis,cross(edge,r))/det,0.0,1.0) } else { 0.0 };
    let u = (re+ev*t)/ee;
    if u <= 0 { return clamp(-rv/vv,0.0,1.0); }
    if u >= 1 { return clamp((ev-rv)/vv,0.0,1.0); }
    t
}

fn collide(c: bone::Capsule, old: float3, goal: float3, friction: f32) -> Hit {
    let dr = goal-old;
    var axis = bone::closest(c,goal);
    var radial = goal-axis;
    let r2 = c.radius*c.radius;
    let outside = length_sq(radial) >= r2;
    var swept = false;
    // A long step can enter on one side and exit on the other. Find the
    // entry normal and keep the result in its exterior supporting halfspace.
    // Short steps only need the final radial projection.
    if length_sq(dr) > r2*0.0625 {
        var right = approach(old,dr,c.a,c.b);
        if right > 0 {
            let at_min = old+dr*right;
            let prior = old-bone::closest(c,old);
            if length_sq(at_min-bone::closest(c,at_min)) < r2 &&
               (length_sq(prior) >= r2 || dot(prior,dr) < 0) {
                var left: f32 = 0;
                for i in 12 {
                    let mid = 0.5*(left+right);
                    let probe = old+dr*mid;
                    if length_sq(probe-bone::closest(c,probe)) < r2 { right = mid; }
                    else { left = mid; }
                }
                let boundary = old+dr*left;
                axis = bone::closest(c,boundary);
                radial = boundary-axis;
                swept = true;
            }
        }
    }
    if !swept && outside { return Hit { goal }; }
    var n = mesh_unit(radial,mesh_unit(old-bone::closest(c,old),float3_0));
    if n == float3_0 {
        n = if c.a == c.b { v(1,0,0) } else { rig::perpendicular(normalize(c.b-c.a),v(1,0,0)) };
    }
    let depth = c.radius-dot(goal-axis,n);
    if depth <= 0 { return Hit { goal }; }
    // Cancel tangential motion relative to this rotating body, limited by
    // the Coulomb friction cone. Never pull a point towards a receding body.
    let slide = dr-n*dot(n,dr);
    let slip = length(slide);
    let drag: f32 = if slip > 0 { min(1.0,friction*depth/slip) } else { 0.0 };
    Hit { goal+n*depth-slide*drag,true,swept && outside }
}

// Minimum axis-to-triangle distance for offline surface verification.
// Handle inside face projections and segment crossings explicitly. Every
// remaining minimum lies on one of the three triangle edges.
fn face_distance(c: bone::Capsule, x: float3, y: float3, z: float3) -> f32 {
    let edge1 = y-x;
    let edge2 = z-x;
    let normal = cross(edge1,edge2);
    let nn = length_sq(normal);
    var best = length_sq(x-c.a);
    if nn > 0 {
        let start = dot(c.a-x,normal);
        let end = dot(c.b-x,normal);
        let t: f32 = if start == end { 0.0 } else { clamp(start/(start-end),0.0,1.0) };
        let p = lerp(c.a,c.b,t)-x;
        let y0 = dot(cross(p,edge2),normal);
        let z0 = dot(cross(edge1,p),normal);
        if y0 >= 0 && z0 >= 0 && y0+z0 <= nn {
            let d = dot(p,normal);
            return abs(d)/sqrt(nn);
        }
    }
    let pts = [x,y,z];
    for a,i in pts {
        let dr = pts[(i+1)%3]-a;
        let q = a+dr*approach(a,dr,c.a,c.b);
        best = min(best,length_sq(q-bone::closest(c,q)));
    }
    sqrt(best)
}
