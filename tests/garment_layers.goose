import shot from "../src";
import fold from "../studies";
import os;

fn parameters() -> garment::Settings {
    garment::Settings { fabric:garment::Fabric { stretch:0,bend:0,damping:0 },
                        hz:100,iterations:1,acceleration:float3_0 }
}

fn flat() {
    var m = Mesh {};
    fold::panel(m,v(-0.2,0,-0.1),v(0.4,0,0),v(0,0,0.2),12,6);
    var s = garment::State {};
    var c = garment::Contacts {};
    assert(garment::bind(s,m,parameters()).status == garment::Status.Ok);
    assert(garment::configure(c,s).status == garment::Status.Ok);
    for i in 12 {
        assert(garment::step(s,c).status == garment::Status.Ok);
        assert(c.stats.vertex_faces+c.stats.edge_pairs == 0 && s.sample == m.positions);
    }
    assert(garment::configure(c,s,garment::ContactSettings { thickness:-0.1 }).status == garment::Status.BadContact);
    assert(garment::configure(c,s,garment::ContactSettings { max_contacts:0 }).status == garment::Status.BadContact);
    assert(garment::configure(c,s,garment::ContactSettings {},[garment::Filter {}]).status == garment::Status.BadContact);

    // Explicitly disabled contact reproduces normal garment stepping exactly.
    var other = garment::State {};
    assert(garment::bind(other,m).status == garment::Status.Ok);
    assert(garment::bind(s,m).status == garment::Status.Ok);
    c.settings.enabled = false;
    for i in 18 {
        assert(garment::step(other).status == garment::Status.Ok);
        assert(garment::step(s,c).status == garment::Status.Ok);
        assert(s.sample == other.sample && c.stats.candidates == 0);
    }
}

fn seam() {
    var m = Mesh {};
    rectangle(m,v(-0.1,0,0),v(0.2,0,0),v(0,0,-0.15));
    rectangle(m,v(0.1,0,0),v(0.2,0,0),v(0,0,-0.15));
    var c = garment::Contacts {};
    var s = garment::State {};
    let a: i32[2] = [1,3];
    let b: i32[2] = [4,6];
    let join = garment::Seam { a[..],b[..] };
    assert(garment::bind(s,m,parameters(),[join]).status == garment::Status.Ok);
    assert(garment::configure(c,s).status == garment::Status.Ok);
    assert(garment::step(s,c).max_gap == 0 && c.pairs.len == 0 && s.current == m.positions);

    // The pinned plate lies under both stitched edges.
    rectangle(m,v(0,-0.025,0),v(0.65,0,0),v(0,0,-0.48));
    let fixed: i32[4] = [8,9,10,11];
    assert(garment::bind(s,m,parameters(),[join],[],fixed).status == garment::Status.Ok);
    assert(garment::step(s,c).status == garment::Status.BadContact);
    assert(garment::configure(c,s).status == garment::Status.Ok);
    for &p in s.particles[..8] { p.velocity = v(0.05,-5,0); }
    let result = garment::step(s,c);
    assert(result.status == garment::Status.Ok && result.max_gap == 0 && c.stats.crossings > 0);
    for p in s.current[..8] { assert(p.y >= -0.022001); }
}

fn slide(mu: f32, masked: bool) -> f32 {
    var m = Mesh {};
    fold::panel(m,v(-0.5,0,-0.5),v(1,0,0),v(0,0,1),2,2);
    fold::panel(m,v(-0.145,0.012,0.018),v(0.11,0,0),v(0,0,0.13),2,2);
    var c = garment::Contacts {};
    var s = garment::State {};
    let pins: i32[9] = [0,1,2,3,4,5,6,7,8];
    var cfg = parameters();
    cfg.acceleration = v(0,-10,0);
    assert(garment::bind(s,m,cfg,[],[],pins).status == garment::Status.Ok);
    var filters: garment::Filter[>..] = [];
    for i in 9 { filters.push(garment::Filter { 1,2 }); }
    for i in 9 { filters.push(garment::Filter { 2,if masked { 2 } else { 1 } }); }
    let policy = garment::ContactSettings { thickness:0.01,friction:mu };
    assert(garment::configure(c,s,policy,filters[..]).status == garment::Status.Ok);
    filters[0].mask = 4;
    assert(garment::configure(c,s,policy,filters[..]).status == garment::Status.BadContact);
    for &p in s.particles[9..] { p.velocity.x = 0.6; }
    var touched = false;
    for i in 36 {
        let q = garment::step(s,c);
        assert(q.status == garment::Status.Ok);
        if !masked {
            for p in s.sample[9..] { assert(p.y > 0.0099); }
        }
        if c.stats.vertex_faces > 0 { touched = true; }
    }
    if masked { assert(!touched && s.sample[9].y < -0.1); }
    else { assert(touched); }
    s.sample[9].x-m.positions[9].x
}

fn triangle(m: Mesh&, a: float3, b: float3, c: float3) {
    let n = m.positions.len as i32;
    m.positions.append([a,b,c]);
    m.faces.push(int3 { n,n+1,n+2 });
}

fn fast(edge: bool) {
    var m = Mesh {};
    if edge {
        // Only the edge interiors meet. The vertices miss by over 0.4 m.
        triangle(m,v(-0.6,0,0),v(0.6,0,0),v(-0.55,0,0.018));
        triangle(m,v(0,1,-0.6),v(0,1,0.6),v(0.018,1,-0.55));
    } else {
        triangle(m,v(-1,0,-1),v(1,0,-1),v(0,0,1));
        triangle(m,v(0,1,-0.1),v(0.12,1,0),v(0,1,0.1));
    }
    var s = garment::State {};
    var c = garment::Contacts {};
    let fixed: i32[3] = [0,1,2];
    assert(garment::bind(s,m,parameters(),[],[],fixed).status == garment::Status.Ok);
    for &p in s.particles[3..] { p.velocity = v(0,-200,0); }
    let policy = garment::ContactSettings { thickness:0.01,friction:0,iterations:24,max_contacts:1 };
    assert(garment::configure(c,s,policy).status == garment::Status.Ok);
    assert(garment::step(s,c).status == garment::Status.ContactLimit && c.stats.overflow > 0);
    assert(s.tick == 0 && s.current == m.positions && s.particles[3].velocity.y == -200);
    c.settings.max_contacts = 256;
    c.settings.max_candidates = 1;
    assert(garment::step(s,c).status == garment::Status.ContactLimit && c.stats.truncated);
    c.settings.max_candidates = 256;
    let q = garment::step(s,c);
    assert(q.status == garment::Status.Ok && c.stats.crossings > 0 && c.stats.exhausted == 0);
    if edge {
        assert(c.stats.edge_pairs > 0 && c.stats.vertex_faces == 0);
        let y = (s.sample[3].y+s.sample[4].y)*0.5;
        assert(y > 0.00999 && c.stats.residual < 1e-5);
    } else {
        assert(c.stats.vertex_faces == 3 && c.stats.edge_pairs == 0);
        for p in s.sample[3..] { assert(abs(p.y-0.01) < 1e-5); }
    }
}

fn driven() {
    var m = Mesh {};
    rectangle(m,v(0,-0.4,0),v(1.2,0,0),v(0,0,-1.2));
    rectangle(m,v(0,0.2,0),v(0.21,0,0),v(0,0,-0.29));
    var d = garment::Driver {};
    var r = rig::Skeleton {};
    let id = rig::joint(r,-1,float3_0);
    var s = garment::State {};
    assert(garment::bind(s,m,parameters()).status == garment::Status.Ok);
    for i in 4 { assert(garment::attach(d,s,i as i32,r,id)); }
    var c = garment::Contacts {};
    assert(garment::configure(c,s,garment::ContactSettings { max_contacts:1 }).status == garment::Status.Ok);
    assert(garment::drive(s,d,c,r,true).status == garment::Status.Ok);
    r.joints[id].delta.translation.y = 0.9;
    rig::evaluate(r);
    assert(garment::drive(s,d,c,r).status == garment::Status.ContactLimit && s.tick == 0 && d.tick == 0);
    c.settings.max_contacts = 256;
    let q = garment::drive(s,d,c,r);
    assert(q.status == garment::Status.Ok && q.tracking == 0 && c.stats.crossings >= 4);
    for p in s.current[4..] { assert(p.y >= 0.50299); }
    // Both sets of endpoints change pose during a sweep.
    let old = [v(-0.2,1,0),v(-1,0,-1),v(1,0,-1),v(0,0,1)];
    let target = [v(0.2,-1,0),v(-1,0.4,-1),v(1,-0.2,-1),v(0,0.1,1)];
    let hit = garment::swept(old,target,true,0.003);
    assert(hit.touching && hit.crossed && hit.normal.y > 0.9);
}

fn offset(r: rng&) -> float3 {
    v(rand_f32(r),rand_f32(r),rand_f32(r))*2.0-float3_1
}

// Construct a known intersection at an interior time, then move all
// four particles independently both backwards and forwards from it.
fn turning(vertex: bool) {
    var r = rng { 271923 };
    for i in 1024 {
        let t = rand_f32(r)*0.98+0.01;
        var q = [offset(r),offset(r),offset(r),offset(r)];
        let a = rand_f32(r);
        let b = rand_f32(r);
        if vertex {
            q[0] = lerp(q[1],lerp(q[2],q[3],a),b);
        } else {
            let p = lerp(q[0],q[1],a);
            let d = q[3]-q[2];
            q[2] = p-d*b;
            q[3] = p+d*(1-b);
        }
        var old = q;
        var target = q;
        for j in 4 {
            let d = offset(r)*1.5;
            old[j] = q[j]-d*t;
            target[j] = q[j]+d*(1-t);
        }
        let hit = garment::swept(old,target,vertex,0.003);
        assert(hit.touching && !hit.exhausted);
    }
}

fn scarf(rows: i64, width: i64) -> u64 {
    var s = garment::State {};
    var c = garment::Contacts {};
    fold::cut(s,c,rows,width);
    let start = clock_ns();
    var max_hits: i64 = 0;
    var max_pairs: i64 = 0;
    var min_y: f32 = 1;
    var max_memory: i64 = 0;
    var stretch: f32 = 0;
    var digest: u64 = 0;
    for i in 156 {
        let q = fold::advance(s,c,width);
        assert(q.status == garment::Status.Ok && c.stats.overflow == 0 && c.stats.exhausted == 0);
        max_hits = max(max_hits,c.stats.vertex_faces+c.stats.edge_pairs);
        max_pairs = max(max_pairs,c.stats.candidates);
        max_memory = max(max_memory,garment::contact_bytes(c));
        stretch = max(stretch,q.max_stretch);
        for p in s.sample[(rows/2+1)*(width+1)..] {
            if p.x < -0.001 { min_y = min(min_y,p.y); }
        }
        digest = hash_combine(digest,::hash(bytes_of(s.sample[..])));
    }
    let elapsed = (clock_ns()-start)*1e-6;
    print(s.particles.len," particles, ",s.faces.len," triangles, ms ",elapsed," contacts ",max_hits,
          " candidates ",max_pairs," min y ",min_y," stretch ",stretch," bytes ",max_memory);
    assert(min_y >= 0.0089 && min_y < 0.00905 && max_hits > 30 && stretch < 0.42);
    for p in s.sample[(rows/2+1)*(width+1)..] {
        assert(p.x < 0 && p.y < 0.022);
        if p.x < -0.1 { assert(p.y < 0.012); }
    }
    digest
}

fn main() {
    flat();
    seam();
    let free = slide(0,false);
    let rough = slide(0.42,false);
    assert(free > 0.2 && rough < free*0.5 && slide(0.42,true) > 0.2);
    fast(true);
    fast(false);
    turning(true);
    turning(false);
    driven();
    assert(scarf(16,5) == scarf(16,5));
    assert(scarf(32,10) == scarf(32,10));
    print("garment layer tests passed");
}
