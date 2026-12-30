// Vertex-face and edge-edge continuous contact for linearly swept cloth.
namespace garment;
import .garment;

struct Constraint {
    ids: i32[4],
    mix: f32[4],
    normal: float3,
    crossed: bool,
}
struct Approach {
    mix: f32[4] = [0;4],
    normal: float3 = float3_0,
    touching: bool = false,
    crossed: bool = false,
    exhausted: bool = false,
}

fn edge_parameter(delta: float3, edge: float3) -> f32 {
    let squared = length_sq(edge);
    if squared <= 0 { 0.0 } else { clamp(dot(delta,edge)/squared,0.0,1.0) }
}

fn point_face(x: const float3[4]&) -> f32[4] {
    let p = x[0];
    let ab = x[2]-x[1];
    let ac = x[3]-x[1];
    let n = cross(ab,ac);
    let nn = length_sq(n);
    if nn > 0 {
        let d = p-x[1];
        let b = dot(cross(d,ac),n);
        let c = dot(cross(ab,d),n);
        if b >= 0 && c >= 0 && b+c <= nn {
            return [1.0,-(nn-(b+c))/nn,-b/nn,-c/nn];
        }
    }
    var weights: f32[4] = [1,-1,0,0];
    var best = length_sq(p-x[1]);
    for i in 1..4 {
        let j = 1+i%3;
        let edge = x[j]-x[i];
        let t = edge_parameter(p-x[i],edge);
        let dist = length_sq((p-x[i])-edge*t);
        if dist < best {
            weights = [1,0,0,0];
            weights[i] = t-1;
            weights[j] = -t;
            best = dist;
        }
    }
    weights
}

fn segment_pair(x: const float3[4]&) -> f32[4] {
    let d = x[1]-x[0];
    let e = x[3]-x[2];
    let v0 = x[0]-x[2];
    let n = cross(d,e);
    let nn = length_sq(n);
    var a: f32 = if nn == 0 { 0.0 } else { clamp(dot(n,cross(e,v0))/nn,0.0,1.0) };
    let b = edge_parameter(v0+d*a,e);
    if b == 0 || b == 1 || nn == 0 { a = edge_parameter(e*b-v0,d); }
    [1-a,a,b-1,-b]
}

fn separation(x: const float3[4]&, w: const f32[4]&) -> float3 {
    (x[0]-x[3])*w[0]+(x[1]-x[3])*w[1]+(x[2]-x[3])*w[2]
}

// A separating plane at the nearest pair gives a conservative time step.
// Keep a half-thickness witness while looking for an actual crossing.
// This avoids stalling on parallel sliding at the full contact distance.
// The final pose is still checked against the entire thickness.
fn swept(old: const float3[4]&, target: const float3[4]&, vertex: bool, thickness: f32) -> Approach {
    let tolerance = thickness*0.00001;
    var x = old;
    var time: f32 = 0;
    var previous = float3_0;
    // Rapid rotations with nearly tangential contact can need many small
    // advances. Ordinary separated pairs exit on the first plane test.
    for iteration in 256 {
        let weights = if vertex { point_face(x) } else { segment_pair(x) };
        let delta = separation(x,weights);
        let size = length(delta);
        var normal = if size > tolerance*0.01 { delta/size } else { previous };
        if size <= thickness+tolerance {
            let end = separation(target,weights);
            if normal == float3_0 {
                let axis = if vertex { cross(x[2]-x[1],x[3]-x[1]) } else { cross(x[1]-x[0],x[3]-x[2]) };
                normal = mesh_unit(separation(old,weights),mesh_unit(axis,mesh_unit(-end,v(0,1,0))));
                if dot(end,normal) > 0 { normal = -normal; }
            }
            let distance0 = dot(end,normal);
            if distance0 < thickness {
                return Approach { weights,normal,true,distance0 < 0 };
            }
            // A separating witness can change features before the end.
            // Keep tracking the support plane when the pair has a side.
            if size <= tolerance {
                if time >= 1 { return Approach {}; }
                x = target;
                time = 1;
                previous = normal;
                continue;
            }
        }
        if time >= 1 { return Approach {}; }
        // Keep the plane relative to one endpoint. Subtracting two large
        // world-space dot products can lose a millimetre-scale gap.
        let a = dot(target[0]-target[3],normal);
        let b = dot(target[1]-target[3],normal);
        let c = dot(target[2]-target[3],normal);
        let future = if vertex { a-max(b,max(c,0.0)) } else { min(a,b)-max(c,0.0) };
        if future >= thickness { return Approach {}; }
        let margin = min(size,thickness)*0.5;
        let fraction: f32 = if future >= margin { 1.0 } else { clamp((size-margin)/(size-future),0.0,1.0) };
        let next = time+(1-time)*fraction;
        if next <= time { return Approach { exhausted:true }; }
        time = next;
        previous = normal;
        for &p,i in x { p = lerp(old[i],target[i],time); }
    }
    Approach { exhausted:true }
}

fn constraint_gap(points: const float3[:], hit: const Constraint&) -> float3 {
    let i = hit.ids;
    let base = points[i[3]];
    (points[i[0]]-base)*hit.mix[0]+(points[i[1]]-base)*hit.mix[1]+(points[i[2]]-base)*hit.mix[2]
}

fn separate(s: State&, hit: const Constraint&, thickness: f32, friction: f32) {
    let relative = constraint_gap(s.work[..],hit);
    let amount = thickness-dot(hit.normal,relative);
    if amount <= 0 { return; }
    var total: f32 = 0;
    for id,i in hit.ids { total += s.particles[id].movable*hit.mix[i]*hit.mix[i]; }
    if total == 0 { return; }
    var correction = hit.normal*amount;
    if friction > 0 {
        let delta = relative-constraint_gap(s.current[..],hit);
        let tangent = delta-hit.normal*dot(hit.normal,delta);
        let size = length(tangent);
        if size > 0 { correction -= tangent*min(1.0,amount*friction/size); }
    }
    correction /= total;
    for id,i in hit.ids { s.work[id] += correction*(hit.mix[i]*s.particles[id].movable); }
}
