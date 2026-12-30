// The mask uses exactly the pool's vertex layout. Rebuild only the
// footprints of visible sources, keeping dry vertices at zero.
namespace water;
import .water_spray;

fn fade(c: Splash, age: f32) -> f32 {
    if age < 0 || age >= c.foam_lifetime { return 0; }
    let t = clamp(4*age/c.foam_lifetime-3,0.0,1.0);
    trig::exp2(-min(126.0,1.44269504*c.decay*age))*(1-t*t*(3-2*t))
}

fn splat(mask: f32[:], s: const State&, center: float2, radii: float2,
         ring: f32, gain: f32, seed: u64) {
    let p .= s.pool;
    let x = (center.x-p.center.x+p.width*0.5)/s.dx;
    let z = (center.y-p.center.z+p.depth*0.5)/s.dz;
    let left = floor(max(0.0,x-radii.x)) as i64;
    let right = ceil(min(p.columns-1.0,x+radii.x)) as i64;
    let top = floor(max(0.0,z-radii.y)) as i64;
    let bottom = ceil(min(p.rows-1.0,z+radii.y)) as i64;
    for row in top..bottom+1 {
        let dz = (row-z)/radii.y;
        for col in left..right+1 {
            let i = row*p.columns+col;
            if !s.wet[i] { continue; }
            let dx = (col-x)/radii.x;
            let q = dx*dx+dz*dz;
            if q >= 1 { continue; }
            var amount = (1-q)*(1-q);
            if ring > 0 {
                var r = rng { hash_combine(seed,::hash(i)) };
                let noise = rand_f32(r);
                let v0 = (sqrt(q)-ring+0.16*(noise-0.5))/(0.83*(1-ring));
                let edge = max(0.0,1-v0*v0);
                amount = (edge*edge+0.085*amount)*(0.23+1.6*noise*noise);
            }
            let w = min(1.0,gain*amount);
            mask[i] += (1-mask[i])*w;
        }
    }
}

fn splash(w: Whitewater&, s: State&, p: const Pool&, c: Splash, time: f32) -> SplashReport {
    w.sampled = false;
    let status = update(w,s,p,c,time);
    if status != SplashStatus.Ok {
        clear(w);
        return SplashReport { status };
    }
    w.sampled = true;
    if !c.enabled { return SplashReport {}; }
    w.droplets.clear();
    w.mask.clear();
    w.mask.resize(p.columns*p.rows,0);
    var result = SplashReport {};
    for &f in w.flights {
        if f.start > time || f.end <= time { continue; }
        let sample = airborne(f,p.gravity,time);
        let gap,ok = clearance(s,sample);
        if ok && gap >= -1e-6 { w.droplets.push(sample); }
    }
    for ring in w.rings {
        if ring.start > time { continue; }
        result.impacts++;
        result.emitted += ring.emitted;
        result.clipped += ring.clipped;
        if time >= ring.start+c.foam_lifetime { continue; }
        let age = time-ring.start;
        let weight = fade(c,age);
        if weight <= 0 { continue; }
        let hit = p.drops[ring.source];
        let spread = 1-trig::exp2(-7*age);
        let size = hit.radius*(0.73+1.12*spread);
        let seed = hash_combine(::hash(c.seed),::hash(ring.source));
        splat(w.mask[..],s,hit.center,float2 { size/s.dx,size/s.dz },0.5+0.24*spread,
              weight*(0.46+ring.power),seed);
    }
    for spot in w.spots {
        if spot.start > time { continue; }
        result.landed++;
        if time >= spot.impact+c.foam_lifetime { continue; }
        let weight = fade(c,time-spot.impact);
        if weight <= 0 { continue; }
        let radius = spot.radius*4;
        let footprint = float2 { clamp(radius/s.dx,1.25,4.0),clamp(radius/s.dz,1.25,4.0) };
        splat(w.mask[..],s,spot.center,footprint,0,weight*1.18,0);
    }
    for a in w.mask { result.peak = max(result.peak,a); }
    result
}

// Preserve the vertex RGB. The material can consume alpha as a scalar
// layer mask or use a cutout when rendering a transparent effect sheet.
fn coat(m: Mesh&, w: const Whitewater&, first: i64 = 0) -> bool {
    if !w.sampled { return false; }
    if !w.settings.enabled { return true; }
    if first < 0 || first > m.positions.len || w.mask.len > m.positions.len-first ||
       (m.colors.len != 0 && m.colors.len != m.positions.len) { return false; }
    if m.colors.len == 0 { m.colors.resize(m.positions.len,float4_1); }
    for weight,i in w.mask { m.colors[first+i].w = weight; }
    true
}

fn splash_surface(m: Mesh&, w: Whitewater&, s: State&, p: const Pool&, c: Splash, time: f32) -> SplashReport {
    if m.colors.len != 0 && m.colors.len != m.positions.len { return SplashReport { SplashStatus.BadSettings }; }
    let first = m.positions.len;
    let r = splash(w,s,p,c,time);
    if r.status != SplashStatus.Ok { return r; }
    if !surface(m,s,p,time) { return SplashReport { SplashStatus.BadPool }; }
    if !coat(m,w,first) { return SplashReport { SplashStatus.BadSettings }; }
    r
}
