import shot from "../src";
import locks from "../studies";
import binary;

fn exact_turn() {
    var s = groom::State {};
    var d = groom::Driver {};
    var m = groom::Motion {};
    var skull = rig::Skeleton {};
    let id = rig::joint(skull,-1,v(0.1,0,0),spin(v(0,0,1),0.44));
    rig::evaluate(skull);
    let bind = skull.joints[id].world;
    let path = [v(0.1,0.2,0),v(0.17,0.19,-0.03),v(0.18,0.1,-0.042),v(0.21,0.083,0.015)];
    assert(groom::guide(s,path[..],37,v(0,1,0)));
    assert(!groom::attach(m,s,skull,1));
    assert(groom::attach(m,s,skull,id));
    assert(groom::key(m,skull,0));
    skull.joints[id].delta = rig::Pose { v(0.23,-0.045,0),spin(v(0,1,0),2.57) };
    rig::evaluate(skull);
    assert(groom::key(m,skull,0.43));
    assert(!groom::key(m,skull,0.43));
    d.dynamics.physics.gravity = float3_0;
    d.volume.carry = 1;
    var rest = Mesh {};
    let style = locks::style();
    assert(groom::fibres(rest,s,style));
    for i in 74 {
        let t: f32 = (i+0.69)/120;
        let r = groom::seek(s,d,m,t);
        assert(r.status == groom::Status.Ok && r.drift == 0 && r.stretch < 0.00001);
        let owner = rig::interpolate(bind,skull.joints[id].world,min(1.0,t/0.43));
        for k,j in s.knots {
            let expected = garment::world_point(owner,garment::local_point(bind,path[j]));
            assert(distance(k.point,expected) < 0.00002);
        }
        var posed = Mesh {};
        assert(!groom::fibres(posed,s,style));
        assert(groom::fibres(posed,s,d,style));
        assert(posed.positions.len == rest.positions.len);
        for p,j in posed.positions {
            let expected = garment::world_point(owner,garment::local_point(bind,rest.positions[j]));
            assert(distance(p,expected) < 0.00002);
        }
    }
    // A cached driver may share neither a time nor a track with another.
    var other = groom::Driver {};
    other.dynamics = d.dynamics;
    other.volume.carry = 0.04;
    assert(groom::seek(s,d,m,0.295).status == groom::Status.Ok);
    let saved = s.knots[3].point;
    assert(groom::seek(s,other,m,0.295).status == groom::Status.Ok);
    var mesh = Mesh {};
    assert(!groom::fibres(mesh,s,d,style));
    assert(distance(s.knots[3].point,saved) > 0.001);
    assert(groom::seek(s,d,m,0.295).status == groom::Status.Ok && s.knots[3].point == saved);
    m.frames[1].translation.x += 0.032;
    assert(groom::seek(s,d,m,0.295).status == groom::Status.Ok && s.knots[3].point.x > saved.x+0.01);
    // Two drivers can have matching motion and volume with different
    // cached gravity. A report at the same tick must follow its owner.
    other.volume = d.volume;
    other.dynamics.physics.gravity = v(0,-12,0);
    let first = groom::seek(s,d,m,0.25);
    let second = groom::seek(s,other,m,0.25);
    assert(first.status == groom::Status.Ok && second.status == groom::Status.Ok && first.speed != second.speed);
    d.dynamics = other.dynamics;
    assert(groom::seek(s,d,m,0.25) == second);
    d.volume.carry = 0.5;
    assert(!groom::fibres(mesh,s,d,style));
    // Adjacent f32 timestamps around a tick must not commit it early.
    let exact: f32 = 47.0/120;
    let earlier = binary::f32_of_bits(binary::bits_of_f32(exact)-1);
    assert(groom::seek(s,d,m,earlier).status == groom::Status.Ok && s.tick == 46);
    assert(groom::seek(s,d,m,exact).status == groom::Status.Ok && s.tick == 47);
    assert(groom::solve(s,d.dynamics,0));
    assert(s.knots[3].point == s.knots[3].rest && !s.driven && groom::fibres(mesh,s,style));
    d.dynamics.sway = float3_1;
    assert(groom::seek(s,d,m,0.1).status == groom::Status.BadSettings);
    d.dynamics.sway = float3_0;
    groom::clear(s);
    assert(groom::guide(s,[v(0,0,0),v(0,1,0)],37));
    assert(groom::seek(s,d,m,0).status == groom::Status.BadMotion);
}

fn triangle_turn() {
    var s = groom::State {};
    var d = groom::Driver {};
    var m = groom::Motion {};
    var r = rig::Skeleton {};
    var scalp = Mesh {};
    scalp.positions.append([float3_0,v(1,0,0),v(0,1,0)]);
    scalp.faces.push(int3 { 0,1,2 });
    let pin = rig::SurfacePin { 0,v(2,1,1) };
    assert(groom::guide(s,[v(0.25,0.25,0),v(0.25,0.25,0.2),v(0.4,0.25,0.2)],84));
    assert(!groom::pin(m,s,scalp,rig::SurfacePin { 0,v(-1,1,1) }));
    assert(groom::pin(m,s,scalp,pin));
    assert(!groom::key(m,r,0));
    assert(groom::key(m,r,scalp,0));
    scalp.faces[0] = int3 { 1,2,0 };
    assert(!groom::key(m,r,scalp,0.5));
    scalp.faces[0] = int3 { 0,1,2 };
    scalp.positions[1] = v(0,1,0);
    assert(!groom::key(m,r,scalp,0.5));
    assert(m.times.len == 1 && m.frames.len == 1);
    scalp.positions[1] = v(0,0.66,0);
    scalp.positions[2] = v(0,0.1,1.3);
    assert(groom::key(m,r,scalp,0.5));
    d.volume.carry = 1;
    d.dynamics.physics.gravity = float3_0;
    let report = groom::seek(s,d,m,0.5);
    assert(report.status == groom::Status.Ok);
    let root = v(0,0.19,0.325);
    assert(distance(s.knots[0].point,root) < 1e-6);
    assert(distance(s.knots[1].point,root+v(0.2,0,0)) < 0.00002);
    assert(distance(s.knots[2].point,root+v(0.2,0.15,0)) < 0.00002);
    d.dynamics.physics.spheres.push(sim::Sphere { root,0.01 });
    let buried = groom::seek(s,d,m,0.5);
    assert(buried.status == groom::Status.RootInside && buried.guide == 0);
}

fn spacing() {
    var s = groom::State {};
    var d = groom::Driver {};
    var m = groom::Motion {};
    var r = rig::Skeleton {};
    rig::joint(r,-1,float3_0);
    rig::evaluate(r);
    for i in 2 {
        assert(groom::guide(s,[float3_0,v(0,-0.1,0),v(0,-0.2,0)],i as u64));
        assert(groom::attach(m,s,r,0));
    }
    assert(groom::key(m,r,0));
    d.dynamics.physics.gravity = float3_0;
    assert(groom::seek(s,d,m,0.22).status == groom::Status.Ok);
    assert(s.knots[2].point == s.knots[5].point);
    d.volume.spacing = 0.021;
    d.volume.budget = 1;
    let tiny = groom::seek(s,d,m,0.22);
    assert(tiny.truncated && tiny.checked == 1 && tiny.status == groom::Status.Ok);
    d.volume.budget = 32;
    let all = groom::seek(s,d,m,0.22);
    assert(!all.truncated && all.contacts > 0 && all.stretch < 0.00001 && all.drift == 0);
    assert(distance(s.knots[2].point,s.knots[5].point) > 0.015);
    // Sampling infinitesimally beyond a tick must not reapply a whole push.
    assert(groom::seek(s,d,m,0).status == groom::Status.Ok);
    let held = s.knots[2].point;
    assert(groom::seek(s,d,m,1e-8).status == groom::Status.Ok);
    assert(distance(s.knots[2].point,held) < 0.000001);
    d.volume.passes = 9;
    assert(groom::seek(s,d,m,0).status == groom::Status.BadSettings);
}

fn marigold() {
    var s = groom::State {};
    var d = groom::Driver {};
    var m = groom::Motion {};
    locks::build(s,d,m,48);
    var seq = Mesh {};
    let probe: f32 = 72.37/locks::HZ;
    var latest: i64 = 0;
    var narrowed: i64 = 0;
    var gap: f32 = 1;
    var drift: f32 = 0;
    var stretch: f32 = 0;
    var penetration: f32 = 0;
    for tick in locks::LAST+1 {
        let r = groom::seek(s,d,m,tick*1.0/locks::HZ);
        assert(r.status == groom::Status.Ok && !r.truncated);
        drift = max(drift,r.drift);
        stretch = max(stretch,r.stretch);
        penetration = max(penetration,r.penetration);
        if r.speed > 0.03 { latest = tick; }
        if tick%4 == 0 {
            var out = Mesh {};
            assert(groom::fibres(out,s,d,locks::style()));
            assert(out.positions.len == 11520);
            narrowed += d.tightened;
            let shoulder = d.bodies[1];
            let p = out.positions[..];
            for f in out.faces {
                gap = min(gap,garment::face_distance(shoulder,p[f.x],p[f.y],p[f.z])-shoulder.radius);
            }
            if tick == 72 {
                var unsafe = locks::style();
                unsafe.radius = 0.1;
                assert(!groom::fibres(out,s,d,unsafe) && out.positions.len == 11520);
                assert(groom::seek(s,d,m,probe).status == groom::Status.Ok);
                assert(groom::fibres(seq,s,d,locks::style()));
            }
        }
    }
    print("drift ",drift,", stretch ",stretch,", depth ",penetration,
          ", fibre gap ",gap,", adjusted ",narrowed,", last fast tick ",latest);
    assert(drift < 1e-7 && stretch < 0.000005 && penetration < 0.000002);
    assert(gap >= -0.000002 && gap < d.dynamics.radius && narrowed > 0);
    assert(latest > locks::STOP && latest < 220);
    assert(groom::seek(s,d,m,probe).status == groom::Status.Ok);
    var direct = Mesh {};
    assert(groom::fibres(direct,s,d,locks::style()));
    assert(direct.positions.len == seq.positions.len);
    for p,i in direct.positions {
        assert(p == seq.positions[i] && direct.normals[i] == seq.normals[i] && direct.uvs[i] == seq.uvs[i]);
    }
    let final = s.knots[11].point;
    groom::reset(s);
    // A fresh cache, followed by another partial seek on exactly the same tick.
    assert(groom::seek(s,d,m,probe+0.001).status == groom::Status.Ok);
    assert(groom::seek(s,d,m,probe).status == groom::Status.Ok && s.knots[11].point == final);
}

fn main() {
    exact_turn();
    triangle_turn();
    spacing();
    marigold();
}
