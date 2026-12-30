namespace liquid;
import .liquid_setup;

// A one-cell border lets every query visit the same 27 buckets. Insert
// particles after the query so each unordered pair appears only once.
fn neighbors(s: State&) -> bool {
    let g .= s.grid;
    let c .= s.settings;
    let cell = NEIGHBOR*c.spacing;
    let stride = g.nx*g.ny;
    let gap = cell*cell;
    for &head in s.heads { head = -1; }
    s.pairs.clear();
    for &item,i in s.work {
        let q = (item.p-c.lo)/cell;
        let x = 1+clamp(floor(q.x) as i64,0,g.nx-3);
        let y = 1+clamp(floor(q.y) as i64,0,g.ny-3);
        let z = 1+clamp(floor(q.z) as i64,0,g.nz-3);
        let id = (z*g.ny+y)*g.nx+x;
        for dz in -1..2 {
            for dy in -1..2 {
                let row = id+dz*stride+dy*g.nx;
                for dx in -1..2 {
                    var j = s.heads[row+dx];
                    while j >= 0 {
                        let other .= s.work[j];
                        if length_sq(item.p-other.p) < gap {
                            if s.pairs.len == c.limits.pairs { return false; }
                            s.pairs.push(Pair { i as i32,j,float3_0,0 });
                        }
                        j = other.next;
                    }
                }
            }
        }
        item.next = s.heads[id];
        s.heads[id] = i as i32;
    }
    s.peak_pairs = max(s.peak_pairs,s.pairs.len);
    true
}

fn boundary(item: Work&, c: const Settings&, old: rig::Pose, now: rig::Pose, dt: f32) {
    let radius = RADIUS*c.spacing;
    let q = local(now,item.p);
    let goal = project(c.vessel,q,radius);
    if q != goal {
        let diff = rotate(now.rotation,goal-q);
        item.p = world(now,goal);
        item.normal = mesh_unit(diff,item.normal);
        item.wall = (item.p-world(old,goal))/dt;
    }
    if c.floor && item.p.y < c.lo.y+radius {
        item.p.y = c.lo.y+radius;
        item.normal = v(0,1,0);
        item.wall = float3_0;
    }
}

fn kernel(q: f32) -> f32 {
    let x = max(0.0,1.0-q/(KERNEL*KERNEL));
    x*x*x
}

// Unilateral position-based density constraints. The target is the
// poly6 sum on a uniform 3D lattice at the chosen parcel spacing. Free
// surfaces can fall below it without a tensile pressure instability.
fn pressure(work: Work[:], pairs: Pair[:], spacing: f32) {
    let target = 1.0+6.0*kernel(1)+12.0*kernel(2)+8.0*kernel(3);
    let h = KERNEL*spacing;
    for &item in work {
        item.density = 1;
        item.grad = float3_0;
        item.norm = 0;
        item.delta = float3_0;
    }
    for &p in pairs {
        let a .= work[p.a];
        let b .= work[p.b];
        let v0 = (a.p-b.p)/h;
        let q = length_sq(v0);
        let x = max(0.0,1-q);
        p.grad = v0*(6*x*x);
        p.weight = x*x*x;
        a.density += p.weight;
        b.density += p.weight;
        a.grad += p.grad;
        b.grad -= p.grad;
        let n = length_sq(p.grad);
        a.norm += n;
        b.norm += n;
        // A short-range repulsion also separates isolated pairs, which
        // would otherwise lie below the full 3D density threshold.
        if q < 0.078 {
            let axis = if (p.a+p.b)%2 == 0 { v(1,0,0) } else { v(0,0,1) };
            let push = mesh_unit(v0,axis)*((0.5*spacing-sqrt(q)*h)*0.43);
            a.delta += push;
            b.delta -= push;
        }
    }
    for &item in work {
        item.norm = 0.48*h*max(0.0,item.density-target)/(length_sq(item.grad)+item.norm+0.12);
    }
    for &p in pairs {
        let a .= work[p.a];
        let b .= work[p.b];
        let push = p.grad*(a.norm+b.norm);
        a.delta += push;
        b.delta -= push;
    }
}

fn contact(item: Work&, c: const Settings&, mix: f32) {
    if item.normal == float3_0 { return; }
    let dr = item.velocity-item.wall;
    let speed = dot(item.normal,dr);
    let tangent = dr-item.normal*speed;
    let slip = max(length(tangent),1e-10);
    let keep = max(0.0,1+c.friction*min(0.0,speed)/slip);
    item.velocity = item.wall+item.normal*max(0.0,speed)+tangent*(keep*(1-mix));
}

// Exchange equal and opposite weighted velocity differences. The maximum
// of the two kernel sums bounds each parcel's total blend by one.
fn viscosity(s: State&, dt: f32) {
    let c .= s.settings;
    let physical = 17.31234*c.viscosity*dt/(c.spacing*c.spacing);
    let mix = 1-trig::exp2(-min(126.0,physical+1.44269504*c.smoothing*dt));
    let drag = 1-trig::exp2(-min(126.0,physical));
    for &item,i in s.work {
        item.velocity = (item.p-s.particles[i].position)/dt;
        item.delta = float3_0;
    }
    if mix > 0 {
        for &p in s.pairs {
            let a .= s.work[p.a];
            let b .= s.work[p.b];
            let exchange = (b.velocity-a.velocity)*(mix*p.weight/max(a.density,b.density));
            a.delta += exchange;
            b.delta -= exchange;
        }
    }
    for &item in s.work {
        item.velocity += item.delta;
        contact(item,c,drag);
    }
}

fn substep(s: State&, now: rig::Pose, dt: f32) -> Status {
    let c .= s.settings;
    let old = s.vessel;
    let keep = trig::exp2(-min(126.0,1.44269504*c.damping*dt));
    s.work.resize(s.particles.len,Work {});
    for &part,i in s.particles {
        let velocity = (part.velocity+c.gravity*dt)*keep;
        let p = part.position+velocity*dt;
        if !mesh_finite(p) { return Status.Unstable; }
        s.work[i] = Work { p };
        boundary(s.work[i],c,old,now,dt);
    }
    let max_push = 0.18*c.spacing;
    let reuse = 0.5*(NEIGHBOR-KERNEL)*c.spacing;
    var travel = reuse;
    for pass in c.iterations {
        if travel >= reuse {
            if !neighbors(s) { return Status.PairLimit; }
            travel = 0;
        }
        pressure(s.work[..],s.pairs[..],c.spacing);
        var peak: f32 = 0;
        for &item in s.work {
            let p = item.p;
            let size = length_sq(item.delta);
            if size > 0 {
                item.p += item.delta*min(1.0,max_push/sqrt(size));
                boundary(item,c,old,now,dt);
                peak = max(peak,length_sq(item.p-p));
            }
        }
        if peak == 0 { break; }
        travel += sqrt(peak);
    }
    viscosity(s,dt);
    var n: i64 = 0;
    for &item,i in s.work {
        if !mesh_finite(item.p) || !mesh_finite(item.velocity) { return Status.Unstable; }
        if outside(c,item.p) { s.escaped++; continue; }
        var part = s.particles[i];
        part.position = item.p;
        part.velocity = item.velocity;
        part.entered = part.entered || inside(c.vessel,local(now,part.position));
        s.penetration = max(s.penetration,-clearance(c,now,part.position));
        s.particles[n] = part;
        n++;
    }
    s.particles.resize(n);
    s.vessel = now;
    s.steps++;
    if s.penetration > c.spacing*0.0001 { return Status.Unstable; }
    Status.Ok
}
