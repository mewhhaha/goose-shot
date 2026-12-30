import shot from "../src";
import binary;

fn fixture(s: solid::State&, cage: solid::Cage&, mesh: Mesh&, rigid: bool) {
    assert(solid::grid(cage,v(-1,-0.5,-0.5),v(1,0.5,0.5),int3 { 4,2,2 }));
    var anchors: i32[>..] = [];
    for p in cage.points {
        let press = p.x > 0.99 && abs(p.y) < 0.26 && abs(p.z) < 0.26;
        anchors.push(if rigid || p.x < -0.99 { 0 } else if press { 1 } else { -1 });
    }
    rounded_box(mesh,v(2,1,1),0.105,3);
    for uv in mesh.uvs { mesh.uvs1.push(uv*0.5); }
    assert(solid::bind(s,cage,mesh,[],anchors[..]).status == solid::Status.Ok);
    assert(s.particles.len == 45 && s.elements.len == 96 && s.bindings.len > s.particles.len);
    assert(solid::bytes(s) > 0);
}

fn rigid_motion() {
    var s = solid::State {};
    var cage = solid::Cage {};
    var rest = Mesh {};
    fixture(s,cage,rest,true);
    let pose = rig::Pose { v(1.0,2.0,-0.8),spin(normalize(v(1,2,-3)),1.2) };
    let report = solid::step(s,[solid::Target { pose }]);
    assert(report.status == solid::Status.Ok && report.inversions == 0);
    assert(report.max_volume_error < 0.00001 && report.max_shear < 0.00001);
    var mesh = Mesh {};
    assert(solid::surface(mesh,s));
    assert(mesh.faces == rest.faces && mesh.uvs == rest.uvs && mesh.uvs1 == rest.uvs1);
    for p,i in rest.positions {
        assert(distance(mesh.positions[i],pose.translation+rotate(pose.rotation,p)) < 0.00001);
        assert(dot(mesh.normals[i],rotate(pose.rotation,rest.normals[i])) > 0.99999);
    }
    solid::reset(s);
    assert(s.sample == cage.points && s.tick == 0);
    assert(solid::surface(mesh,s));
    for p,i in rest.positions { assert(distance(mesh.positions[i],p) < 0.000001); }
}

fn press_release() {
    var s = solid::State {};
    var cage = solid::Cage {};
    var rest = Mesh {};
    fixture(s,cage,rest,false);
    let hold = [solid::MotionKey { 0,solid::Target {} }];
    let down = rig::Pose { translation:v(-0.15,0,0) };
    let keys = [solid::MotionKey { 0,solid::Target {} },
                solid::MotionKey { 0.15,solid::Target { down } },
                solid::MotionKey { 0.3,solid::Target { down } },
                solid::MotionKey { 0.325,solid::Target { down,0 } }];
    let drives = [solid::Drive { hold[..] },solid::Drive { keys[..] }];
    let report = solid::solve(s,0.251,drives);
    assert(report.status == solid::Status.Ok && report.inversions == 0 && report.max_volume_error < 0.05);
    var saved: float3[>..] = [];
    saved.append(s.sample);
    let near = distance(saved[23],cage.points[23]);
    let far = distance(saved[21],cage.points[21]);
    assert(near > 0.08 && far < 0.01 && near > 8*far);
    assert(distance(saved[24],v(0.85,0,0)) < 0.000001);
    var mesh = Mesh {};
    assert(solid::surface(mesh,s) && mesh.positions != rest.positions);
    let release = solid::solve(s,2.0,drives);
    assert(release.status == solid::Status.Ok);
    var error: f32 = 0;
    for p,i in s.sample { error = max(error,distance(p,cage.points[i])); }
    assert(error < 0.0001);
    assert(solid::solve(s,0.251,drives).status == solid::Status.Ok && s.sample == saved);
    solid::reset(s);
    for i in 12 { assert(solid::solve(s,i*0.02,drives).status == solid::Status.Ok); }
    assert(solid::solve(s,0.251,drives).status == solid::Status.Ok && s.sample == saved);
    let still = [solid::Drive { hold[..] },solid::Drive { hold[..] }];
    assert(solid::solve(s,0.251,still).status == solid::Status.Ok && s.sample == cage.points);

    for &cell in cage.cells {
        cell.region = if cage.points[cell.ids[0]].x >= 0 { 1 } else { 0 };
    }
    var anchors: i32[>..] = [];
    for p in s.particles { anchors.push(p.anchor); }
    let soft = solid::Region { shear:0.03,damping:4 };
    let hard = solid::Region { shear:0.75,damping:16,density:1.5 };
    assert(solid::bind(s,cage,rest,[soft,hard],anchors[..]).status == solid::Status.Ok);
    assert(abs(s.particles[23].damping-16.0) < 0.0001 && abs(s.particles[21].damping-4.0) < 0.0001);
    assert(solid::solve(s,0.251,drives).status == solid::Status.Ok);
    assert(distance(s.sample[23],saved[23]) > 0.01);
}

fn diagnostics() {
    var s = solid::State {};
    var cage = solid::Cage {};
    var rest = Mesh {};
    assert(!solid::surface(rest,s));
    assert(!solid::grid(cage,float3_0,float3_1,int3 { 0,1,1 }));
    cage.points.append([float3_0,v(1,0,0),v(0,1,0),v(0,0,1)]);
    cage.cells.push(solid::Cell { [0,1,2,3],1 });
    rest.positions.append([float3_0,v(0.1,0,0),v(0.1,0.3,0.3)]);
    rest.faces.push(int3 { 0,1,2 });
    let regions = [solid::Region {};2];
    let pins: i32[4] = [0,0,0,1];
    let stationary = solid::Target {};
    assert(solid::bind(s,cage,rest,regions,pins).status == solid::Status.Ok);
    let inverted = solid::Target { rig::Pose { translation:v(0,0,-2) } };
    let failed = solid::step(s,[stationary,inverted]);
    assert(failed.status == solid::Status.Inverted && failed.inversions == 1);
    assert(failed.region == 1 && failed.element == 0 && abs(failed.time-1.0/120.0) < 0.000001);
    assert(s.tick == 0 && s.sample == cage.points);
    let flat = solid::Target { rig::Pose { translation:v(0,0,-0.95) } };
    let unstable = solid::step(s,[stationary,flat]);
    assert(unstable.status == solid::Status.Unstable && unstable.region == 1 && unstable.max_volume_error > 0.9);
    assert(s.tick == 0 && s.sample == cage.points);
    let shear = solid::Target { rig::Pose { translation:v(0.25,0,0) } };
    assert(solid::step(s,[stationary,shear]).status == solid::Status.Ok);
    let strain = solid::strain(s,0);
    assert(abs(strain.ratio-1.0) < 0.000001 && strain.shear > 0.35);
    var mesh = Mesh {};
    assert(solid::surface(mesh,s) && mesh.normals.len == 3 && mesh.uvs.len == 3);
    assert(distance(mesh.positions[2],v(0.175,0.3,0.3)) < 0.00001);
    assert(solid::step(s).status == solid::Status.InvalidMotion);
    let nan = binary::f32_of_bits(0x7fc00000);
    let invalid = solid::Target { weight:nan };
    assert(solid::step(s,[stationary,invalid]).status == solid::Status.InvalidMotion);
    let keys = [solid::MotionKey { 0,stationary };2];
    assert(solid::solve(s,1,[solid::Drive { keys[..] };2]).status == solid::Status.InvalidMotion);
    // At 100 Hz, 0.15 s rounds above tick 15 in f32, while the next
    // float after 0.03 s rounds back onto tick 3. Only off-grid samples
    // should evaluate the following, inverted pose.
    for tick in [3,15] {
        let at: f32 = tick*1.0/100;
        let end: f32 = (tick+1)*1.0/100;
        var timed = solid::State {};
        assert(solid::bind(timed,cage,rest,regions,pins,solid::Settings { hz:100 }).status == solid::Status.Ok);
        let wall = [solid::MotionKey { 0,stationary }];
        let press = [solid::MotionKey { at,stationary },solid::MotionKey { end,inverted }];
        let tracks = [solid::Drive { wall[..] },solid::Drive { press[..] }];
        let last = solid::solve(timed,at,tracks);
        assert(last.status == solid::Status.Ok && timed.tick == tick && last.time == at);
        let next = binary::f32_of_bits(binary::bits_of_f32(at)+1);
        let broken = solid::solve(timed,next,tracks);
        assert(broken.status == solid::Status.Inverted && broken.time == end && timed.tick == tick);
        assert(solid::solve(timed,at,tracks).status == solid::Status.Ok && timed.sample == cage.points);
    }
    assert(solid::bind(s,cage,rest).status == solid::Status.InvalidRest);
    rest.positions[1] = v(2,0,0);
    let outside = solid::bind(s,cage,rest,regions);
    assert(outside.status == solid::Status.Outside && outside.vertex == 1);
    rest.positions[1] = v(0.1,0,0);
    cage.cells.push(solid::Cell { [1,2,0,3],1 });
    assert(solid::bind(s,cage,rest,regions).status == solid::Status.InvalidRest);
    let invalid_cells: i32[4][3] = [[0,2,1,3],[0,1,2,0],[0,1,2,4]];
    for ids in invalid_cells {
        cage.cells.clear();
        cage.cells.push(solid::Cell { ids,1 });
        let err = solid::bind(s,cage,rest,regions);
        assert(err.status == solid::Status.InvalidRest && err.region == 1 && err.element == 0);
    }
    assert(s.tick == 1 && s.sample[3].x == 0.25);
}

fn main() {
    rigid_motion();
    press_release();
    diagnostics();
    print("solid ok");
}
