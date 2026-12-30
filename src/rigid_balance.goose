// Reactions in a cycle of welded pieces are statically indeterminate.
// A row solver alone can assign most of the load to the first face,
// even a tiny sliver. Redistribute the net impulse on each piece over
// the intact faces by minimizing the area-weighted elastic energy.
namespace rigid;
import .rigid_bonds;

struct Wrench { linear: double3 = double3_0, angular: double3 = double3_0 }
struct Station {
    diagonal: Wrench = Wrench {},
    residual: Wrench = Wrench {},
    direction: Wrench = Wrench {},
    action: Wrench = Wrench {},
    solution: Wrench = Wrench {},
}
struct Interface {
    a: i64, b: i64,
    ra: double3, rb: double3,
    area: f64,
    polar: f64,
    reaction: Wrench,
}

fn component(parent: i64[:], var id: i64) -> i64 {
    while parent[id] != id {
        parent[id] = parent[parent[id]];
        id = parent[id];
    }
    id
}

// Each leaf of a tree has just one reaction supporting its net wrench.
// Remove leaves recursively and the reactions are unique throughout.
// Only a graph containing a cycle can require load redistribution.
fn has_cycles(count: i64, bonds: const Bond[:], loads: const Load[:]) -> bool {
    if bonds.len < 3 { return false; }
    var parent: i64[>..] = [];
    for i in count { parent.push(i); }
    for &b,i in bonds {
        if loads[i].release >= 0 { continue; }
        let a = component(parent[..],b.a);
        let other = component(parent[..],b.b);
        if a == other { return true; }
        parent[a] = other;
    }
    false
}

fn wide(p: float3) -> double3 { double3 { p.x,p.y,p.z } }
fn narrow(p: double3) -> float3 { v(p.x as f32,p.y as f32,p.z as f32) }
fn scaled_add(d: Wrench, a: Wrench, scale: f64) -> Wrench {
    Wrench { d.linear+a.linear*scale,d.angular+a.angular*scale }
}

fn support(s: Station&, r: double3, value: Wrench, sign: f64, area: f64, polar: f64) {
    s.residual.linear += value.linear*sign;
    s.residual.angular += (value.angular+cross(r,value.linear))*sign;
    let ones = double3 { 1,1,1 };
    s.diagonal.linear += ones*area;
    let q = r*r;
    s.diagonal.angular += double3 { q.y+q.z,q.x+q.z,q.x+q.y }*area+ones*polar;
}

fn weight(s: const Station&) -> Wrench {
    if s.diagonal.linear.x == 0 { return Wrench {}; }
    Wrench { s.residual.linear/s.diagonal.linear,s.residual.angular/s.diagonal.angular }
}

fn inner(a: Wrench, b: Wrench) -> f64 {
    dot(a.linear,b.linear)+dot(a.angular,b.angular)
}

// The linear and angular compliances are proportional to 1/A and
// 1/(A R²), where R is the radius of a disk with the same area.
fn reaction(f: const Interface&, x: Wrench, y: Wrench) -> Wrench {
    let v0 = x.linear+cross(x.angular,f.ra)-y.linear-cross(y.angular,f.rb);
    Wrench { v0*f.area,(x.angular-y.angular)*f.polar }
}

fn action(nodes: Station[:], faces: const Interface[:]) -> f64 {
    for &s in nodes { s.action = Wrench {}; }
    var energy: f64 = 0;
    for &f in faces {
        let a .= nodes[f.a];
        let b .= nodes[f.b];
        let w = reaction(f,a.direction,b.direction);
        energy += length_sq(w.linear)/f.area+length_sq(w.angular)/f.polar;
        a.action.linear += w.linear;
        a.action.angular += w.angular+cross(f.ra,w.linear);
        b.action.linear -= w.linear;
        b.action.angular -= w.angular+cross(f.rb,w.linear);
    }
    energy
}

// The equilibrium matrix is symmetric positive semidefinite. Its six
// rigid motion modes per component need no arbitrary pin. The right hand
// side is itself a sum of equal and opposite face reactions. Keep that
// original solution as a fallback if the finite iteration budget runs out.
fn balance(nodes: Station[:], faces: Interface[:]) -> bool {
    for &s in nodes { s = Station {}; }
    for &f in faces {
        support(nodes[f.a],f.ra,f.reaction,1,f.area,f.polar);
        support(nodes[f.b],f.rb,f.reaction,-1,f.area,f.polar);
    }
    var norm: f64 = 0;
    for &s in nodes {
        s.direction = weight(s);
        norm += inner(s.residual,s.direction);
    }
    let tolerance = norm*1e-16;
    for i in min(192,nodes.len*8+8) {
        if norm <= tolerance { break; }
        let denominator = action(nodes,faces);
        if !(denominator > 0) { return false; }
        let step = norm/denominator;
        var next: f64 = 0;
        for &s in nodes {
            s.solution = scaled_add(s.solution,s.direction,step);
            s.residual = scaled_add(s.residual,s.action,-step);
            next += inner(s.residual,weight(s));
        }
        let ratio = next/norm;
        for &s in nodes { s.direction = scaled_add(weight(s),s.direction,ratio); }
        norm = next;
    }
    if !(norm <= tolerance) { return false; }
    for &f in faces { f.reaction = reaction(f,nodes[f.a].solution,nodes[f.b].solution); }
    true
}
