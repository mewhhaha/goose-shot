import shot from "../src";
import os;

fn measure(n: i32) {
    var cage = solid::Cage {};
    assert(solid::grid(cage,v(-1,-0.5,-0.5),v(1,0.5,0.5),int3 { 2*n,n,n }));
    var anchors: i32[>..] = [];
    for p in cage.points {
        let press = p.x > 0.99 && abs(p.y) < 0.26 && abs(p.z) < 0.26;
        anchors.push(if p.x < -0.99 { 0 } else if press { 1 } else { -1 });
    }
    var render = Mesh {};
    rounded_box(render,v(2,1,1),0.105,6);
    var s = solid::State {};
    assert(solid::bind(s,cage,render,[],anchors[..]).status == solid::Status.Ok);
    let hold = [solid::MotionKey { 0,solid::Target {} }];
    let down = rig::Pose { translation:v(-0.15,0,0) };
    let keys = [solid::MotionKey { 0,solid::Target {} },
                solid::MotionKey { 0.15,solid::Target { down } },
                solid::MotionKey { 0.3,solid::Target { down } },
                solid::MotionKey { 0.325,solid::Target { down,0 } }];
    let drives = [solid::Drive { hold[..] },solid::Drive { keys[..] }];
    var times: f64[3] = [0;3];
    var error: f32 = 0;
    var shear: f32 = 0;
    for run in 4 {
        solid::reset(s);
        assert(solid::solve(s,0,drives).status == solid::Status.Ok);
        let start = clock_ns();
        for i in 120 {
            let time: f32 = (i+1)/120.0;
            let report = solid::solve(s,time,drives);
            if report.status != solid::Status.Ok { print(report.time," ",report.element," ",report.max_volume_error," ",report.max_shear); }
            assert(report.status == solid::Status.Ok);
            error = max(error,report.max_volume_error);
            shear = max(shear,report.max_shear);
        }
        let elapsed = (clock_ns()-start)/120000000.0;
        if run > 0 { times[run-1] = elapsed; }
    }
    sort(times[..]);
    print(2*n,"x",n,"x",n," / ",s.particles.len," particles / ",s.elements.len," tetrahedra / ",
          s.bindings.len," render vertices / ",solid::bytes(s)," bytes / ",times[1]," ms/step / ",
          error," peak volume error / ",shear," peak shear");
}

fn main() {
    measure(2);
    measure(4);
}
