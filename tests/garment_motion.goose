import shot from "../src";
import swing from "../studies";
import binary;

fn fixture(s: garment::State&) {
    var mesh = Mesh {};
    plane(mesh,1,1);
    let params = garment::Settings { fabric:garment::Fabric { stretch:0,bend:0,damping:0 },
                                     acceleration:float3_0,iterations:1,hz:100 };
    assert(garment::bind(s,mesh,params).status == garment::Status.Ok);
}

fn attachments() {
    var s = garment::State {};
    fixture(s);
    var d = garment::Driver {};
    var r = rig::Skeleton {};
    let id = rig::joint(r,-1,v(1,0,0));
    assert(!garment::attach(d,s,1,r,id,1.1));
    assert(!garment::attach(d,s,1,r,id,0.0));
    assert(garment::attach(d,s,1,r,id,0.5));
    assert(!garment::attach(d,s,1,r,id));
    var support = Mesh {};
    plane(support,1.2,0.6);
    let pin = rig::SurfacePin { 0,v(0.16,0.31,0.53) };
    assert(garment::pin(d,s,2,support,pin));
    assert(!garment::pin(d,s,3,support,rig::SurfacePin { -1,float3_1 }));
    assert(garment::drive(s,d,r,support).status == garment::Status.BadMotion);
    assert(garment::drive(s,d,r,support,true).status == garment::Status.Ok);
    s.particles[0].velocity = v(0.25,0,0);
    r.joints[id].delta.translation = v(0.4,0,0);
    rig::evaluate(r);
    let rotation = spin(v(0,0,1),0.46);
    let offset = v(0.02,0.13,-0.05);
    for &p in support.positions { p = offset+rotate(rotation,p); }
    let report = garment::drive(s,d,r,support);
    assert(report.status == garment::Status.Ok && report.tracking == 0 && abs(report.lag-0.2) < 1e-6);
    assert(distance(s.sample[2],offset+rotate(rotation,s.particles[2].rest)) < 1e-6);
    assert(distance(s.particles[0].velocity,v(0.25,0,0)) < 1e-5);
    assert(abs(s.particles[1].velocity.x-20.0) < 1e-5);
    let before = ::hash(bytes_of(s.current[..]));
    swap(support.faces[0].x,support.faces[0].y);
    assert(garment::drive(s,d,r,support).status == garment::Status.BadPin);
    assert(s.tick == 1 && ::hash(bytes_of(s.current[..])) == before);
    swap(support.faces[0].x,support.faces[0].y);
    assert(garment::drive(s,d,r,support).status == garment::Status.Ok);
    assert(abs(s.sample[0].x-s.particles[0].rest.x-0.005) < 1e-6);
    d.colliders.push(garment::Collider { id,float3_0,float3_0,-0.2 });
    assert(garment::drive(s,d,r,support,true).status == garment::Status.BadCollider && s.tick == 2);
    d.colliders[0].radius = 0.2;
    d.clearance = -1;
    assert(garment::drive(s,d,r,support,true).status == garment::Status.BadCollider);
}

fn reset_cache() {
    var s = garment::State {};
    fixture(s);
    var d = garment::Driver {};
    var r = rig::Skeleton {};
    let joint = rig::joint(r,-1,float3_0);
    assert(garment::attach(d,s,0,r,joint));
    var motion = garment::Motion {};
    r.joints[joint].delta.translation = v(0,0.2,0);
    assert(garment::key(motion,r,0));
    for pass in 3 {
        if pass == 1 { garment::reset(s); }
        if pass == 2 { fixture(s); }
        assert(garment::seek(s,d,motion,0).status == garment::Status.Ok);
        assert(abs(s.sample[0].y-0.2) < 1e-6);
    }
    d.strain_threshold = -0.1;
    assert(garment::seek(s,d,motion,0).status == garment::Status.BadFabric);
    d.strain_threshold = 0.01;
    assert(garment::seek(s,d,motion,0.01).status == garment::Status.Ok);
    assert(s.sample[1] != s.particles[1].rest);
    d.strain_threshold = 0;
    assert(garment::seek(s,d,motion,0.01).status == garment::Status.Ok);
    assert(s.sample[1] == s.particles[1].rest);
}

fn boundary_ticks() {
    var s = garment::State {};
    fixture(s);
    var d = garment::Driver {};
    var r = rig::Skeleton {};
    let id = rig::joint(r,-1,float3_0);
    assert(garment::attach(d,s,0,r,id));
    var motion = garment::Motion {};
    assert(garment::key(motion,r,0.03));
    r.joints[id].delta.translation.y = 1;
    assert(garment::key(motion,r,0.04));
    assert(garment::seek(s,d,motion,0.03).tick == 3 && s.sample[0].y == 0);
    let after = binary::f32_of_bits(binary::bits_of_f32(0.03)+1);
    let sample = garment::seek(s,d,motion,after);
    assert(sample.status == garment::Status.Ok && sample.tick == 4);
    assert(s.sample[0].y > 0 && s.sample[0].y < 0.000001 && s.current[0].y == 1);
    assert(garment::seek(s,d,motion,0.15).tick == 15 && s.sample == s.current);
    assert(garment::seek(s,d,motion,after).tick == 4 && s.sample[0].y > 0);
}

fn friction(mu: f32) -> f32 {
    var s = garment::State {};
    fixture(s);
    var d = garment::Driver { clearance:0 };
    var r = rig::Skeleton {};
    let j = rig::joint(r,-1,v(-0.5,-0.125,0));
    d.colliders.push(garment::Collider { j,v(0,0,0.8),v(0,0,-0.8),0.125,mu });
    assert(garment::drive(s,d,r,true).status == garment::Status.Ok);
    r.joints[j].delta.translation = v(0,0.08,0.04);
    rig::evaluate(r);
    let report = garment::drive(s,d,r);
    assert(report.status == garment::Status.Ok && report.contacts == 2 && report.penetration < 1e-6);
    assert(abs(s.sample[0].y-0.08) < 1e-6);
    s.sample[0].z-s.particles[0].rest.z
}

fn moving_sphere() {
    var s = garment::State {};
    fixture(s);
    var d = garment::Driver { clearance:0.01 };
    var r = rig::Skeleton {};
    let j = rig::joint(r,-1,v(-0.5,-1,0.5));
    d.colliders.push(garment::Collider { j,float3_0,float3_0,0.09 });
    assert(garment::drive(s,d,r,true).status == garment::Status.Ok);
    r.joints[j].delta.translation = v(0,2,0);
    rig::evaluate(r);
    let report = garment::drive(s,d,r);
    assert(report.status == garment::Status.Ok && report.crossings == 1);
    assert(abs(s.sample[0].y-1.10) < 1e-5);
    // A hard attachment wins a contradictory collision. The report
    // measures the clearance violation instead of silently shifting the pin.
    var opposite = garment::Driver { clearance:0.01 };
    let other = rig::joint(r,-1,s.particles[0].rest);
    assert(garment::attach(opposite,s,0,r,other));
    opposite.colliders.push(garment::Collider { other,float3_0,float3_0,0.09 });
    let bad = garment::drive(s,opposite,r,true);
    assert(bad.status == garment::Status.Ok && bad.tracking == 0 && abs(bad.penetration-0.1) < 1e-6);
    // Both endpoints lie outside a flat sheet and all four corners are
    // clear. The shaft still intersects the triangle interior.
    opposite.colliders[0].a = v(0.42,-1,-0.43);
    opposite.colliders[0].b = v(0.42,1,-0.43);
    let penetration,ok = garment::intrusion(s,opposite,r);
    assert(ok && abs(penetration-0.09) < 1e-6);
}

fn sleeves() {
    var m = garment::Motion {};
    var s = garment::State {};
    var d = garment::Driver {};
    var pattern = garment::Pattern {};
    swing::create(s,d,m,pattern);
    var rig0 = rig::Skeleton {};
    var track: f32 = 0;
    var depth: f32 = 0;
    var cloth: f32 = 0;
    var travel: f32 = 0;
    var lag: f32 = 0;
    var peak: i64 = 0;
    var stretch: f32 = 0;
    var reference: float3[>..] = [];
    let hz = s.settings.hz;
    for frame in 2*hz+1 {
        let t: f32 = frame*1.0/hz;
        let q = garment::seek(s,d,m,t);
        assert(q.status == garment::Status.Ok && q.tick == frame && q.max_gap < 1e-6);
        assert(garment::pose(rig0,m,t));
        let surface,ok = garment::intrusion(s,d,rig0);
        assert(ok);
        cloth = max(cloth,surface);
        track = max(track,q.tracking);
        lag = max(lag,q.lag);
        depth = max(depth,q.penetration);
        peak = max(peak,q.contacts);
        stretch = max(stretch,q.max_stretch);
        if frame > hz*3/2 {
            for id in pattern.top {
                let j = s.indices[id];
                travel = max(travel,distance(s.previous[j],s.sample[j]));
            }
        }
        if frame == 114 { reference.append(s.sample); }
    }
    print("sleeve ",s.particles.len," particles, contacts ",peak," tracking ",track,
          " lag ",lag," penetration ",depth," surface ",cloth," stretch ",stretch," hem step ",travel);
    assert(peak > 15 && track < 1e-6 && lag < 0.01 && depth < 1e-5 && cloth < 0.00005);
    assert(travel > 0.001 && stretch < 0.20);
    let probe: f32 = 114.0/180.0;
    assert(garment::seek(s,d,m,probe).status == garment::Status.Ok && s.sample == reference);
    assert(garment::seek(s,d,m,0.635).status == garment::Status.Ok);
    for p,i in s.sample { assert(distance(p,lerp(s.previous[i],s.current[i],0.3)) < 1e-6); }
    var fresh = garment::State {};
    var copy = garment::Driver {};
    var other = garment::Motion {};
    swing::create(fresh,copy,other,pattern);
    assert(garment::seek(fresh,copy,other,probe).status == garment::Status.Ok && fresh.sample == reference);
    assert(garment::seek(s,d,m,115.0/180.0).status == garment::Status.Ok && s.sample == s.current);
    // Edit an earlier elbow key. The pose at frame 115 stays the same.
    // Its inertia must change and must equal a clean replay.
    let before = ::hash(bytes_of(s.sample[..]));
    m.deltas[4].rotation = spin(v(0,0,1),0.4);
    assert(garment::seek(s,d,m,115.0/180.0).status == garment::Status.Ok);
    assert(::hash(bytes_of(s.sample[..])) != before);
    for tick in 116 {
        assert(garment::pose(rig0,m,tick/180.0));
        assert(garment::drive(fresh,copy,rig0,tick == 0).status == garment::Status.Ok);
    }
    assert(s.sample == fresh.sample);
    m.times[1] = m.times[0];
    assert(garment::seek(s,d,m,probe).status == garment::Status.BadMotion);
    m.times[1] = 0.16;
    assert(!garment::key(m,rig0,0.0));
    assert(garment::seek(s,d,m,binary::f32_of_bits(0x7fc00000)).status == garment::Status.BadMotion);
}

fn main() {
    attachments();
    reset_cache();
    boundary_ticks();
    assert(abs(friction(0)) < 1e-6 && abs(friction(0.25)-0.02) < 1e-6 && abs(friction(1)-0.04) < 1e-6);
    moving_sphere();
    sleeves();
    print("moving garment tests passed");
}
