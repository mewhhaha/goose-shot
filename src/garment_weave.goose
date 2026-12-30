// Orthotropic membrane and signed dihedral bending constraints. Each
// step resets its XPBD multipliers and accumulates them across passes.
namespace garment;
import .garment_bind;

fn valid_weave(w: Weave) -> bool {
    mesh_positive(w.warp) && mesh_positive(w.weft) && mesh_positive(w.shear) &&
    mesh_positive(w.density) && is_finite(w.bend) && w.bend >= 0 &&
    is_finite(w.damping) && w.damping >= 0
}

fn grain_axis(g: Grain, ab: float3, ac: float3, n: float3,
              a: float2, b: float2, c: float2) -> float3 {
    // Grain specifies a direction. Its magnitude should neither overflow
    // length_sq nor turn a nonzero vector into a zero-length axis.
    let d = g.direction;
    let size = max(abs(d.x),max(abs(d.y),abs(d.z)));
    if !mesh_finite(d) || size == 0 { return float3_0; }
    let direction = d/size;
    if g.space == GrainSpace.Model {
        let axis = normalize(direction);
        let tangent = axis-n*dot(axis,n);
        if length_sq(tangent) < 1e-12 { return float3_0; }
        return normalize(tangent);
    }
    if g.direction.z != 0 { return float3_0; }
    let u = b-a;
    let v0 = c-a;
    let det = u.x*v0.y-u.y*v0.x;
    if !is_finite(det) || abs(det) <= 1e-6*length(u)*length(v0) { return float3_0; }
    let x = (v0.y*direction.x-v0.x*direction.y)/det;
    let y = (u.x*direction.y-u.y*direction.x)/det;
    mesh_unit(ab*x+ac*y,float3_0)
}

fn coefficients(ab: float3, ac: float3, unit: float3, area2: f32, axis: float3) -> float2 {
    float2 { dot(cross(axis,ac),unit)/area2,dot(cross(ab,axis),unit)/area2 }
}

fn dihedral(edge: float3, n: float3, m: float3) -> f32 {
    trig::atan2(dot(edge,cross(n,m)),dot(n,m))
}

// Build the complete material off to the side. A failed UV, grain or
// material check preserves the previous binding, masses and animation.
fn weave(s: State&, fabric: Weave, grain: Grain = Grain {}, field: const Grain[:] = []) -> Report {
    if s.tick < 0 { return Report { Status.BadMesh }; }
    if !valid_weave(fabric) { return Report { Status.BadFabric }; }
    if field.len > 0 && field.len != s.faces.len { return Report { Status.BadGrain }; }
    let hz2: f32 = s.settings.hz*s.settings.hz;
    var threads: Thread[>..] = [];
    var hinges: Hinge[>..] = [];
    var masses: f32[>..] = [];
    masses.resize(s.particles.len,0);
    var total: f32 = 0;
    for ids,i in s.faces {
        let a = s.particles[ids.x].rest;
        let ab = s.particles[ids.y].rest-a;
        let ac = s.particles[ids.z].rest-a;
        let normal = cross(ab,ac);
        let twice = length(normal);
        let unit = normal/twice;
        let t = s.triangles[i];
        let g = if field.len > 0 { field[i] } else { grain };
        let axis = grain_axis(g,ab,ac,unit,s.uvs[t.x],s.uvs[t.y],s.uvs[t.z]);
        if !mesh_positive(length_sq(axis)) { return Report { Status.BadGrain,-1,i }; }
        let warp = coefficients(ab,ac,unit,twice,axis);
        let weft = coefficients(ab,ac,unit,twice,cross(unit,axis));
        if !mesh_positive(length_sq(warp)) || !mesh_positive(length_sq(weft)) {
            return Report { Status.BadGrain,-1,i };
        }
        let area = twice*0.5;
        let mass = area*fabric.density;
        let k = hz2/area;
        let alpha = v(k/fabric.warp,k/fabric.weft,k/fabric.shear);
        if !mesh_positive(mass) || !mesh_finite(alpha) || min(alpha.x,min(alpha.y,alpha.z)) <= 0 {
            return Report { Status.BadFabric,-1,i };
        }
        threads.push(Thread { ids,warp,weft,alpha });
        for id in [ids.x,ids.y,ids.z] { masses[id] += mass/3; }
        total += mass;
    }
    if !mesh_positive(total) { return Report { Status.BadFabric }; }
    for m,i in masses { if !mesh_positive(1.0/m) { return Report { Status.BadFabric,i }; } }
    if fabric.bend > 0 {
        for &e,i in s.edges {
            if e.neighbor < 0 { continue; }
            let f = s.faces[e.neighbor];
            let d = if f.x != e.a && f.x != e.b { f.x } else if f.y != e.a && f.y != e.b { f.y } else { f.z };
            let a = s.particles[e.a].rest;
            let edge = s.particles[e.b].rest-a;
            let n = cross(edge,s.particles[e.opposite].rest-a);
            let m = cross(s.particles[d].rest-a,edge);
            let rest = dihedral(edge/e.rest,normalize(n),normalize(m));
            let span = (length(n)+length(m))/(3*e.rest);
            let alpha = hz2*span/(fabric.bend*e.rest);
            if !mesh_positive(alpha) || !is_finite(rest) { return Report { status:Status.BadFabric,edge:i }; }
            hinges.push(Hinge { e.a,e.b,e.opposite,d,rest,alpha });
        }
    }
    s.threads.clear();
    s.threads.append(threads);
    s.hinges.clear();
    s.hinges.append(hinges);
    s.weave_hz = s.settings.hz;
    s.mass = total;
    for &p,i in s.particles { p.mass = masses[i]; p.inverse = 1.0/masses[i]; }
    s.settings.fabric.density = fabric.density;
    s.settings.fabric.damping = fabric.damping;
    reset(s);
    Report {}
}

// Distribute a total payload, in kilograms, over distinct free particles.
// Add loads after assigning the material and before starting motion.
fn add_load(s: State&, vertices: const i32[:], kg: f32) -> Report {
    if s.tick != 0 || !mesh_positive(kg) || vertices.len == 0 ||
       !mesh_positive(s.mass+kg) || s.mass+kg <= s.mass {
        return Report { Status.BadMotion };
    }
    let portion = kg/vertices.len;
    if !mesh_positive(portion) { return Report { Status.BadMotion }; }
    var seen: bool[>..] = [];
    seen.resize(s.particles.len,false);
    for id in vertices {
        if id < 0 || id >= s.indices.len { return Report { Status.BadPin,id }; }
        let j = s.indices[id];
        if seen[j] || s.particles[j].fixed { return Report { Status.BadPin,id }; }
        let mass = s.particles[j].mass;
        if mass+portion <= mass || !mesh_positive(mass+portion) { return Report { Status.BadMotion,id }; }
        seen[j] = true;
    }
    for id in vertices {
        let p .= s.particles[s.indices[id]];
        p.mass += portion;
        p.inverse = 1.0/p.mass;
        p.movable = p.inverse;
    }
    s.mass += kg;
    s.generation++;
    Report {}
}

inline fn tangent(a: float3, b: float3, c: float3, uv: float2) -> float3 {
    (b-a)*uv.x+(c-a)*uv.y
}

// Axial values are relative extensions. Shear is the dot product of
// the two deformed directions that were orthogonal unit vectors at rest.
fn strain(s: const State&, face: i64) -> Strain, bool {
    if face < 0 || face >= s.threads.len { return Strain {},false; }
    let t .= s.threads[face];
    let a = s.sample[t.ids.x];
    let b = s.sample[t.ids.y];
    let c = s.sample[t.ids.z];
    let warp = tangent(a,b,c,t.warp);
    let weft = tangent(a,b,c,t.weft);
    return Strain { length(warp)-1,length(weft)-1,dot(warp,weft) },true;
}

inline fn axial(a: float3&, b: float3&, c: float3&, mass: float3, coeff: float2,
                alpha: f32, lambda: f32) -> f32 {
    let v0 = tangent(a,b,c,coeff);
    let len = length(v0);
    if len == 0 { return lambda; }
    let g = v(-coeff.x-coeff.y,coeff.x,coeff.y);
    let delta = -(len-1+alpha*lambda)/(dot(mass,g*g)+alpha);
    let shift = v0*(delta/len);
    a += shift*(mass.x*g.x);
    b += shift*(mass.y*g.y);
    c += shift*(mass.z*g.z);
    lambda+delta
}

fn stretch(x: float3[:], particles: const Particle[:], t: Thread&, reverse: bool) {
    var a = x[t.ids.x];
    var b = x[t.ids.y];
    var c = x[t.ids.z];
    let mass = v(particles[t.ids.x].movable,particles[t.ids.y].movable,particles[t.ids.z].movable);
    if reverse {
        t.lambda.y = axial(a,b,c,mass,t.weft,t.alpha.y,t.lambda.y);
        t.lambda.x = axial(a,b,c,mass,t.warp,t.alpha.x,t.lambda.x);
    } else {
        t.lambda.x = axial(a,b,c,mass,t.warp,t.alpha.x,t.lambda.x);
        t.lambda.y = axial(a,b,c,mass,t.weft,t.alpha.y,t.lambda.y);
    }
    let u = tangent(a,b,c,t.warp);
    let w = tangent(a,b,c,t.weft);
    let gb = u*t.weft.x+w*t.warp.x;
    let gc = u*t.weft.y+w*t.warp.y;
    let ga = -(gb+gc);
    let den = mass.x*length_sq(ga)+mass.y*length_sq(gb)+mass.z*length_sq(gc);
    let step = -(dot(u,w)+t.alpha.z*t.lambda.z)/(den+t.alpha.z);
    t.lambda.z += step;
    x[t.ids.x] = a+ga*(step*mass.x);
    x[t.ids.y] = b+gb*(step*mass.y);
    x[t.ids.z] = c+gc*(step*mass.z);
}

fn fold(x: float3[:], particles: const Particle[:], h: Hinge&) {
    let a = x[h.a];
    let e = x[h.b]-a;
    let p = x[h.c]-a;
    let q = x[h.d]-a;
    let n = cross(e,p);
    let m = cross(q,e);
    let ee = length_sq(e);
    let nn = length_sq(n);
    let mm = length_sq(m);
    if ee == 0 || nn == 0 || mm == 0 { return; }
    let len = sqrt(ee);
    var angle = dihedral(e/len,n/sqrt(nn),m/sqrt(mm))-h.angle;
    if angle > PI { angle -= TAU; }
    if angle < -PI { angle += TAU; }
    let gc = n*(-len/nn);
    let gd = m*(-len/mm);
    let gb = -(gc*dot(p,e)+gd*dot(q,e))/ee;
    let ga = -(gb+gc+gd);
    let wa = particles[h.a].movable;
    let wb = particles[h.b].movable;
    let wc = particles[h.c].movable;
    let wd = particles[h.d].movable;
    let den = wa*length_sq(ga)+wb*length_sq(gb)+wc*length_sq(gc)+wd*length_sq(gd);
    let delta = -(angle+h.alpha*h.lambda)/(den+h.alpha);
    h.lambda += delta;
    x[h.a] += ga*(wa*delta);
    x[h.b] += gb*(wb*delta);
    x[h.c] += gc*(wc*delta);
    x[h.d] += gd*(wd*delta);
}

fn project_weave(s: State&, reverse: bool) {
    for i in s.threads.len {
        let j = if reverse { s.threads.len-1-i } else { i };
        stretch(s.work[..],s.particles[..],s.threads[j],reverse);
    }
    for i in s.hinges.len {
        let j = if reverse { s.hinges.len-1-i } else { i };
        fold(s.work[..],s.particles[..],s.hinges[j]);
    }
}
