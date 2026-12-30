import shot from "../src";
import binary;

fn close(a: f32, b: f32) { assert(abs(a-b) < 0.000002); }

fn contact() {
    var s = rig::Skeleton {};
    let id = rig::joint(s,-1,float3_0);
    let finger = rig::joint(s,id,v(1,0,0));
    let axis = v(0,0,1);
    let p = body::Ball { v(1,0,0),0.5 };
    var before: rig::Joint[>..] = [];
    before.append(s.joints);
    let tangent = body::avoid(s,id,axis,0,[p],body::Ball { v(2,0,0),0.5 });
    assert(tangent == body::Clearance {} && s.joints == before);
    let axial = body::avoid(s,id,axis,9,[p],body::Ball { float3_0,0.6 });
    assert(axial.message == "" && axial.limited && axial.angle == 0 && s.joints == before);
    let fixed = body::Ball { v(0,0,0.7),0.25 };
    assert(body::avoid(s,id,axis,9,[fixed],fixed).limited && s.joints == before);
    for angle in [0 as f32,1,1.0471] {
        let short = body::avoid(s,id,axis,angle,[p],p);
        assert(short.message == "" && short.limited && short.angle == 0 && s.joints == before);
    }
    // A single feasible tangent at the opposite end of the orbit.
    let large = body::Ball { p.center,1.5 };
    assert(body::avoid(s,id,axis,3.1415,[p],large).limited && s.joints == before);
    let opposite = body::avoid(s,id,axis,3.14159265,[p],large);
    assert(opposite.message == "" && !opposite.limited);
    close(opposite.angle,3.14159265);
    close(distance(s.joints[finger].world.translation,p.center),2);
    rig::reset(s);
    // Opposite probes on a radius-three circle both touch the obstacle
    // at pi/2. Neither side of that precise solution is feasible.
    let probes = [body::Ball { v(3,0,0),2 },body::Ball { v(-3,0,0),2 }];
    let both = body::avoid(s,id,axis,2,probes,body::Ball { v(4,0,0),3 });
    assert(both.message == "" && !both.limited);
    close(both.angle,1.57079633);
    for ball in probes { close(distance(rotate(s.joints[id].world.rotation,ball.center),v(4,0,0)),5); }
}

fn multiple() {
    var s = rig::Skeleton {};
    let id = rig::joint(s,-1,float3_0);
    let axis = v(0,0,1);
    let a = body::Ball { v(1,0,0),0.5 };
    let b = body::Ball { v(0,-1,0),0.5 };
    let c = body::Ball { v(-1,0,0),0.5 };
    let d = body::Ball { v(0,1,0),0.5 };
    let saved = s.joints[id];
    let none = body::avoid(s,id,axis,1e15,[a,b,c,d],a);
    assert(none.message == "" && none.limited && none.angle == 0 && s.joints[id] == saved);
    assert(body::avoid(s,id,axis,4.18,[a,b,c],a).limited && s.joints[id] == saved);
    // At 60 degrees A first clears, but B would penetrate. C blocks
    // the end of B's arc, so the first simultaneous release is at 240.
    let all = body::avoid(s,id,axis,5,[a,b,c],a);
    assert(all.message == "" && !all.limited);
    close(all.angle,4.1887902);
    let solved = s.joints[id];
    rig::reset(s);
    assert(body::avoid(s,id,axis,5,[c,a,b],a) == all && s.joints[id] == solved);
    rig::reset(s);
    let reverse = body::avoid(s,id,-axis,5,[a,b,c],a);
    assert(reverse.message == "" && !reverse.limited);
    close(reverse.angle,1.04719755);
    assert(rotate(s.joints[id].world.rotation,a.center).y < 0);
}

fn moving() {
    for i in 41 {
        var s = rig::Skeleton {};
        let chest = rig::joint(s,-1,v(0.7,1.2,-0.5),spin(v(1,0,0),0.2));
        let arm = rig::joint(s,chest,v(0.15,0.34,0),spin(v(0,0,1),0.43));
        let hand = rig::joint(s,arm,v(0.3,0,0.1));
        let thumb = rig::joint(s,hand,v(0.04,-0.01,0.02));
        let sibling = rig::joint(s,chest,v(-0.15,0.34,0));
        s.joints[chest].delta = rig::Pose { v(0.01*i,-0.04,0.23),spin(v(1,2,-1),-2+0.1*i) };
        s.joints[arm].delta = rig::Pose { v(0.02,-0.02,0.04),spin(v(2,1,-1),0.3) };
        // Input probes refer to the current deltas, even when world
        // transforms have not yet been reevaluated on the supplied rig.
        var expected = rig::Skeleton {};
        expected.joints.append(s.joints);
        rig::evaluate(expected);
        let pose = expected.joints[arm].world;
        let axis = rotate(pose.rotation,v(0,0,1));
        let probe = body::Ball { expected.joints[hand].world.translation,0.12 };
        let face = body::Ball { probe.center,0.18 };
        let report = body::avoid(s,arm,axis*7,1.4,[probe],face);
        assert(report.message == "" && !report.limited);
        close(report.angle,1.04719755);
        assert(s.joints[chest] == expected.joints[chest] && s.joints[sibling] == expected.joints[sibling]);
        assert(s.joints[arm].delta.translation == expected.joints[arm].delta.translation);
        for id in [hand,thumb] {
            let from = expected.joints[id].world.translation-pose.translation;
            let target = pose.translation+rotate(spin(axis,report.angle),from);
            assert(distance(s.joints[id].world.translation,target) < 1e-6);
            assert(s.joints[id].delta == expected.joints[id].delta);
        }
        let moved = body::Ball { s.joints[hand].world.translation,probe.radius };
        close(distance(moved.center,face.center),probe.radius+face.radius);
        let again = body::avoid(s,arm,axis,1.4,[moved],face);
        assert(again == body::Clearance {});
    }
}

fn paw() {
    var s = rig::Skeleton {};
    let ids, error = body::build(s,body::adult());
    assert(error == "");
    let start = s.joints[ids.paw].world.translation;
    let face = body::Ball { start+v(0,0.015,0.025),0.105 };
    let probes = [body::Ball { start,0.066 },body::Ball { start+v(-0.063,0.02,0),0.033 },
                  body::Ball { start+v(0.055,0,0),0.03 }];
    let axis = v(0,0,1);
    let pivot = s.joints[ids.shoulder_r].world.translation;
    let result = body::avoid(s,ids.shoulder_r,axis,0.8,probes,face);
    assert(result.message == "" && !result.limited && result.angle > 0);
    // Compare each rigid offset in the solved hand frame. A small step
    // earlier still blocks at least one of the three spheres.
    let before = spin(axis,result.angle-0.0001);
    var overlap = false;
    for p in probes {
        let moved = rig::place(s,ids.paw,at(p.center-start));
        let near = pivot+rotate(before,p.center-pivot);
        let radius = p.radius+face.radius;
        if distance(face.center,near) < radius-1e-6 { overlap = true; }
        assert(distance(face.center,moved.translation) >= radius-1e-6);
    }
    assert(overlap);
    rig::reset(s);
    assert(body::avoid(s,ids.shoulder_r,axis*1e30,0.8,probes,face) == result);
    rig::reset(s);
    assert(body::avoid(s,ids.shoulder_r,axis*1e-30,0.8,probes,face) == result);
}

fn invalid() {
    var s = rig::Skeleton {};
    let id = rig::joint(s,-1,float3_0);
    let child = rig::joint(s,id,v(1,0,0));
    s.joints[id].delta.translation = v(0.2,0,0);
    var before: rig::Joint[>..] = [];
    before.append(s.joints);
    let nan = binary::f32_of_bits(0x7fc00000);
    let inf = binary::f32_of_bits(0x7f800000);
    let axis = v(0,0,1);
    let p = body::Ball { v(1.2,0,0),0.5 };
    let bad = body::Ball { float3_0,-0.001 };
    assert(body::avoid(s,-1,axis,2,[p],p).message != "");
    assert(body::avoid(s,2,axis,2,[p],p).message != "");
    assert(body::avoid(s,id,float3_0,2,[p],p).message != "");
    assert(body::avoid(s,id,v(0,nan,0),2,[p],p).message != "");
    assert(body::avoid(s,id,axis,-1,[p],p).message != "");
    assert(body::avoid(s,id,axis,inf,[p],p).message != "");
    assert(body::avoid(s,id,axis,2,[],p).message != "");
    assert(body::avoid(s,id,axis,2,[p,bad],p).message != "");
    assert(body::avoid(s,id,axis,2,[p],body::Ball { axis,nan }).message != "");
    assert(body::avoid(s,id,axis,2,[body::Ball { v(0,inf,0),1 }],p).message != "");
    assert(body::avoid(s,id,axis,0,[p],p).limited);
    assert(before == s.joints);
    s.joints[child].parent = child;
    assert(body::avoid(s,id,axis,2,[p],p).message != "" && s.joints[id] == before[id]);
    s.joints[child].parent = id;
    s.joints[child].delta.rotation = floatq { 0,0,0,0 };
    assert(body::avoid(s,id,axis,2,[p],p).message != "" && s.joints[id] == before[id]);
}

fn main() {
    contact();
    multiple();
    moving();
    paw();
    invalid();
    print("Joint obstacle clearance tests passed");
}
