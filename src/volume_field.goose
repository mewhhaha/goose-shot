namespace volume;
import .volume_grid;

fn valid_voxel(density: f32, emission: float3) -> bool {
    density >= 0 && density <= 1e6 && color(emission)
}

fn encode(density: f32, emission: float3) -> float4 {
    float4 { emission.x,emission.y,emission.z,1 }*density
}

fn span(center: f32, extent0: f32, count: i64) -> i64,i64 {
    let a = clamp(floor(center-extent0),0.0,count as f32);
    let b = clamp(ceil(center+extent0)+1,0.0,count as f32);
    return a as i64,b as i64;
}

// Compact quadratic ellipsoids. Store emission times density, so a hot
// particle next to an empty node contributes linearly under interpolation.
fn deposit(f: Field&, source: Source) -> Status {
    let p = source.center;
    let r = source.radius;
    if !finite3(p) || extent(p) > 1e8 || !finite3(r) || peak(r) > 1e6 ||
       min(r.x,min(r.y,r.z)) < 1e-7 || !valid_voxel(source.density,source.emission) {
        return Status.BadSource;
    }
    if source.density == 0 { return Status.Ok; }
    let g .= f.grid;
    let q = (p-g.lo)*f.inverse;
    let e = r*f.inverse;
    let x0,x1 = span(q.x,e.x,g.nx);
    let y0,y1 = span(q.y,e.y,g.ny);
    let z0,z1 = span(q.z,e.z,g.nz);
    let visits = (x1-x0)*(y1-y0)*(z1-z0);
    if visits == 0 { return Status.Ok; }
    if visits+f.report.samples > f.settings.limits.samples { return Status.SampleLimit; }
    f.report.deposits += visits;
    f.report.samples += visits;
    let value = encode(source.density,source.emission);
    let inv = float3_1/e;
    for z in z0..z1 {
        let w = (z-q.z)*inv.z;
        for y in y0..y1 {
            let t = (y-q.y)*inv.y;
            let yz = 1-t*t-w*w;
            if yz <= 0 { continue; }
            let start0 = (z*g.ny+y)*g.nx;
            for x in x0..x1 {
                let u = (x-q.x)*inv.x;
                let k = max(0.0,yz-u*u);
                f.values[start0+x] += value*(k*k);
            }
        }
    }
    Status.Ok
}

inline fn node(f: const Field&, i: i64) -> float3 {
    let g .= f.grid;
    let q = v(i%g.nx,(i/g.nx)%g.ny,i/(g.nx*g.ny));
    min3(g.hi,g.lo+q*f.pitch)
}

fn shape(p: float3, style: Variation) -> f32 {
    let q = p*style.frequency+style.offset;
    let n0 = texture::noise(q,style.seed);
    let n1 = texture::noise(v(q.z,-q.x,q.y)*2.13,style.seed+1);
    let n2 = texture::noise(v(q.y,q.z,-q.x)*4.41,style.seed+2);
    max(0.0,1.0+style.strength*(1.12*n0+0.58*n1+0.3*n2-1.0))
}

inline fn attenuation(tau: f32) -> f32 { trig::exp2(-1.44269504*tau) }

// March from each occupied grid point toward the directional light
// once per field. Reuse this shadow transmittance for all camera views.
fn illuminate(f: Field&) -> Status {
    let c .= f.settings;
    let g .= f.grid;
    let dir = -c.light.direction;
    let stride = g.nx*g.ny;
    for &value,i in f.values {
        if value.w == 0 { continue; }
        let p = node(f,i);
        let hit = intersect(f,p,dir,0,1e30);
        let distance0 = max(0.0,hit.leave) as f32;
        let count = ceil(distance0/c.shadow_step);
        if count > c.limits.shadow_steps { return Status.StepLimit; }
        let n = count as i64;
        if f.report.samples+n > c.limits.samples { return Status.SampleLimit; }
        f.report.shadows += n;
        f.report.samples += n;
        let dt = distance0/max(1,n);
        let local = p-g.lo;
        var sum: f32 = 0;
        for j in n {
            let x = local+dir*((j+0.5)*dt);
            sum += interpolate(f.values[..],locate_local(f,x),g.nx,stride).w;
        }
        f.direct[i] = value.w*attenuation(sum*dt*c.medium.extinction);
    }
    Status.Ok
}

fn prepare(f: Field&, style: Variation) -> Report {
    let g .= f.grid;
    if !(style.strength >= 0 && style.strength <= 8 && style.cutoff >= 0 &&
         style.cutoff <= 1e6 && finite3(style.frequency) && finite3(style.offset) &&
         extent(g.lo*style.frequency+style.offset) <= 1e7 &&
         extent(g.hi*style.frequency+style.offset) <= 1e7) {
        return stop(f,Status.BadSource);
    }
    for &value,i in f.values {
        if value.w == 0 { continue; }
        let p = node(f,i);
        let gain = if style.strength > 0 { shape(p,style) } else { 1.0 };
        value *= max(0.0,gain-style.cutoff/value.w);
        if value.w <= 0 { continue; }
        f.report.peak_density = max(f.report.peak_density,value.w);
        f.report.active++;
        f.low = min3(f.low,p);
        f.high = max3(f.high,p);
    }
    if f.report.active > 0 {
        // The linear interpolation stencil extends one node beyond the
        // occupied samples. Clip the support to the original world box.
        f.low = max3(g.lo,f.low-f.pitch);
        f.high = min3(g.hi,f.high+f.pitch);
        if f.direct.len > 0 {
            let status = illuminate(f);
            if status != Status.Ok { return stop(f,status); }
        }
    }
    f.ready = true;
    f.report
}

fn uniform(f: Field&, g: Grid, c: const Settings&, density0: f32 = 1) -> Report {
    if !start(f,g,c,0) { return f.report; }
    if !valid_voxel(density0,float3_0) { return stop(f,Status.BadSource); }
    for &value in f.values { value.w = density0; }
    prepare(f,Variation {})
}

fn load(f: Field&, g: Grid, c: const Settings&, nodes: const Voxel[:]) -> Report {
    if !start(f,g,c,0) { return f.report; }
    if nodes.len != f.values.len { return stop(f,Status.BadSource); }
    for &value,i in nodes {
        if !valid_voxel(value.density,value.emission) { return stop(f,Status.BadSource); }
        f.values[i] = encode(value.density,value.emission);
    }
    prepare(f,Variation {})
}

fn splat(f: Field&, g: Grid, c: const Settings&, points: const Source[:],
         variation: Variation = Variation {}) -> Report {
    if !start(f,g,c,points.len) { return f.report; }
    for &point in points {
        let status = deposit(f,point);
        if status != Status.Ok { return stop(f,status); }
    }
    prepare(f,variation)
}

fn particles(f: Field&, g: Grid, c: const Settings&, points: const sim::Particle[:],
             style: ParticleStyle = ParticleStyle {}, variation: Variation = Variation {}) -> Report {
    if !start(f,g,c,points.len) { return f.report; }
    let scale = style.scale;
    if !finite3(scale) || min(scale.x,min(scale.y,scale.z)) <= 0 || !mesh_positive(style.expansion) ||
       !valid_voxel(style.density,style.hot) || !color(style.cool) || !(style.fade >= 0 && style.fade <= 1) {
        return stop(f,Status.BadSource);
    }
    for &p in points {
        if !mesh_positive(p.lifetime) || !(p.age >= 0 && p.age <= p.lifetime) {
            return stop(f,Status.BadSource);
        }
        let age = p.age/p.lifetime;
        let r = scale*(p.radius*(1+age*(style.expansion-1)));
        let density0 = style.density*(1-style.fade*age);
        let source = Source { p.position,r,density0,lerp(style.hot,style.cool,age) };
        let status = deposit(f,source);
        if status != Status.Ok { return stop(f,status); }
    }
    prepare(f,variation)
}
