// One-way coupling to the pool. Impact times, wet cells and the two
// height buffers are shared with the original wave solver.
namespace water;
import .water;
import binary;

struct Splash {
    enabled: bool = true,
    seed: u64 = 41,
    threshold: f32 = 0.4,        // minimum absolute impact speed
    burst: i64 = 96,             // candidates per impact
    budget: i64 = 1024,          // maximum simultaneous airborne particles
    radius: f32 = 0.009,
    launch: f32 = 1.4,           // multiplier on the impact speed
    lifetime: f32 = 0.8,         // airborne seconds
    foam_lifetime: f32 = 1.1,    // seconds from the original impact
    decay: f32 = 1.4,            // inverse seconds
}
enum SplashStatus { Ok, BadPool, BadSettings, Limit, InvalidMotion }
struct SplashReport {
    status: SplashStatus = SplashStatus.Ok,
    impacts: i64 = 0,
    emitted: i64 = 0,
    clipped: i64 = 0,           // candidates skipped for lack of free slots
    landed: i64 = 0,
    peak: f32 = 0,
}
struct Droplet {
    id: i64,
    source: i64,
    position: float3,
    velocity: float3,
    radius: f32,
    age: f32,
}
struct Flight {
    initial: Droplet,
    start: f32,
    end: f32,
}
struct Ring {
    source: i64, start: f32, power: f32,
    emitted: i64, clipped: i64,
}
struct Spot {
    source: i64, center: float2, radius: f32,
    impact: f32, start: f32,
}
root struct Whitewater {
    settings: Splash = Splash {},
    pool: Pool = Pool {},
    tick: i64 = -1,
    flights: Flight[>..] = [],
    rings: Ring[>..] = [],
    spots: Spot[>..] = [],
    droplets: Droplet[>..] = [],
    mask: f32[>..] = [],
    sampled: bool = false,
}

fn clear(w: Whitewater&) {
    w.tick = -1;
    w.flights.clear();
    w.rings.clear();
    w.spots.clear();
    w.droplets.clear();
    w.mask.clear();
    w.sampled = false;
}

fn valid_splash(c: Splash) -> bool {
    is_finite(c.threshold) && c.threshold >= 0 && c.burst >= 0 && c.budget >= 0 &&
    mesh_positive(c.radius) && mesh_positive(c.launch) &&
    mesh_positive(c.lifetime) && mesh_positive(c.foam_lifetime) &&
    is_finite(c.decay) && c.decay >= 0
}

fn airborne(f: const Flight&, gravity: f32, t: f32) -> Droplet {
    let age = t-f.start;
    var p = f.initial;
    p.age = age;
    p.position += p.velocity*age-v(0,0.5*gravity*age*age,0);
    p.velocity.y -= gravity*age;
    p
}

fn launch(w: Whitewater&, s: const State&, t: f32) -> bool {
    let c = w.settings;
    let p .= s.pool;
    var live: i64 = -1;
    for d,index in p.drops {
        if s.drop_ticks[index] != s.tick || abs(d.speed) <= c.threshold ||
           d.radius < 1.5*max(s.dx,s.dz) || !open(p,d.center.x,d.center.y) { continue; }
        let _,wet = height(s,d.center);
        if !wet { continue; }
        let speed = abs(d.speed)*c.launch;
        let energy = 1-c.threshold/abs(d.speed);
        if !mesh_positive(speed) || !is_finite(d.radius*4) || !is_finite(t+c.foam_lifetime) { return false; }
        if live < 0 {
            live = 0;
            for &f in w.flights { if f.end > t { live++; } }
        }
        var emitted: i64 = 0;
        var clipped: i64 = 0;
        let seed = hash_combine(::hash(c.seed),::hash(index));
        for i in c.burst {
            if live >= c.budget { clipped = c.burst-i; break; }
            var random = rng { hash_combine(seed,::hash(i)) };
            let theta = 6.283185307*rand_f32(random);
            let dir = float2 { trig::cos(theta),trig::sin(theta) };
            let offset = d.center+dir*(d.radius*(0.19+0.38*rand_f32(random)));
            let y,ok = height(s,offset);
            if !ok || !open(p,offset.x,offset.y) { continue; }
            let size = c.radius*(0.54+0.84*rand_f32(random));
            let xz = dir*(speed*(0.19+0.37*rand_f32(random)));
            let lift = speed*(0.47+0.72*rand_f32(random));
            let pos = v(offset.x,y+size*1.12,offset.y);
            let velocity = v(xz.x,lift,xz.y);
            if !mesh_finite(pos) || !mesh_finite(velocity) || !is_finite(t+c.lifetime) { return false; }
            let initial = Droplet { index*4096+i,index,pos,velocity,size,0 };
            w.flights.push(Flight { initial,t,t+c.lifetime });
            emitted++;
            live++;
        }
        w.rings.push(Ring { index,t,energy,emitted,clipped });
    }
    true
}

fn clearance(s: const State&, p: Droplet) -> f32, bool {
    let x = p.position.x;
    let z = p.position.z;
    let y,ok = height(s,float2 { x,z });
    return p.position.y-p.radius-y,ok && open(s.pool,x,z);
}

// Retain both ends of a solved interval until the next whole tick.
// Approaching droplets stop at their first wet contact. Interpolate
// both the ballistic path and the wave while finding that time.
fn land(w: Whitewater&, s: State&, start: f32, end: f32) -> bool {
    var count: i64 = 0;
    for f in w.flights {
        if f.end <= start { continue; }
        var track = f;
        let stop = min(end,track.end);
        s.blend = if stop == end { 1.0 } else { (1.0-(s.tick-sim::tick_at(stop,s.hz))) as f32 };
        let sample = airborne(f,s.pool.gravity,stop);
        if !mesh_finite(sample.position) || !mesh_finite(sample.velocity) { return false; }
        let gap,wet = clearance(s,sample);
        if !wet {
            track.end = stop;
        } else if gap <= 0 {
            var a = start;
            var b = stop;
            // Search positive f32 timestamps until they are adjacent.
            // Use the exact same wave blend as an independent seek, so
            // a droplet cannot disappear before its landing is visible.
            while binary::bits_of_f32(a)+1 < binary::bits_of_f32(b) {
                let t = binary::f32_of_bits((binary::bits_of_f32(a)+binary::bits_of_f32(b))>>1);
                s.blend = (1.0-(s.tick-sim::tick_at(t,s.hz))) as f32;
                let d,ok = clearance(s,airborne(f,s.pool.gravity,t));
                if !ok || d > 0 { a = t; } else { b = t; }
            }
            track.end = b;
            let hit = airborne(f,s.pool.gravity,b);
            w.spots.push(Spot { hit.source,float2 { hit.position.x,hit.position.z },hit.radius,f.start,b });
        }
        w.flights[count] = track;
        count++;
    }
    w.flights.resize(count);
    s.blend = 1;
    true
}

fn update(w: Whitewater&, s: State&, p: const Pool&, c: Splash, time: f32) -> SplashStatus {
    if !is_finite(time) { return SplashStatus.BadSettings; }
    if !c.enabled {
        clear(w);
        w.settings = c;
        return if solve(s,p,time) { SplashStatus.Ok } else { SplashStatus.BadPool };
    }
    if !valid_splash(c) { return SplashStatus.BadSettings; }
    let hz = frequency(p);
    if hz <= 0 { return SplashStatus.BadPool; }
    let ticks = sim::tick_at(max(time,0.0),hz);
    if c.burst > 4096 || c.budget > 65536 || p.columns*p.rows > 1048576 ||
       hz > 4096 || ticks > 262144 { return SplashStatus.Limit; }
    let target = ceil(ticks) as i64;
    if w.tick < 0 || w.tick > target || w.tick != s.tick || s.hz != hz ||
       s.pool != p || w.settings != c || w.pool != p {
        clear(w);
        if !prepare(s,p) { return SplashStatus.BadPool; }
        w.pool = p;
        w.settings = c;
        s.blend = 1;
        if !launch(w,s,0) { return SplashStatus.InvalidMotion; }
        w.tick = 0;
    }
    s.blend = 1;
    if s.tick < s.first_drop {
        let before = s.tick;
        s.tick = min(s.first_drop,target);
        if s.tick != before && s.tick == s.first_drop {
            if !launch(w,s,s.tick*1.0/hz) { return SplashStatus.InvalidMotion; }
        }
    }
    while s.tick < target {
        let start: f32 = s.tick*1.0/hz;
        advance(s);
        let end: f32 = s.tick*1.0/hz;
        if !land(w,s,start,end) || !launch(w,s,end) { return SplashStatus.InvalidMotion; }
    }
    s.blend = (1-(target-ticks)) as f32;
    w.tick = s.tick;
    SplashStatus.Ok
}
