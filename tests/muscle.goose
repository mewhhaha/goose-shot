import shot from "../src";
import binary;

// Independent measurement on the emitted triangle mesh, including caps.
fn volume(m: const Mesh&) -> f32 {
    let c = m.positions[0];
    var result: f32 = 0;
    for f in m.faces {
        result += dot(m.positions[f.x]-c,cross(m.positions[f.y]-c,m.positions[f.z]-c));
    }
    result/6.0
}

fn verify(pose: const muscle::Sample&, b: const muscle::Binding&,
          s: const rig::Skeleton&, m: const bone::Model&) {
    assert(pose.report.status == muscle::Status.Ok && pose.report.clearance >= 0);
    assert(abs(pose.volume/b.rest_volume-1) < 0.00001);
    let first,ok1 = bone::point(m,s,b.marks[0]);
    let last,ok2 = bone::point(m,s,b.marks[b.marks.len-1]);
    assert(ok1 && ok2 && pose.sections[0].center == first && pose.sections[pose.sections.len-1].center == last);
    for id,i in b.marks {
        let p,ok = bone::point(m,s,id);
        assert(ok && pose.controls[i] == p);
    }
    let head = pose.sections[muscle::END_STEPS];
    let tail = pose.sections[pose.sections.len-1-muscle::END_STEPS];
    assert(abs(head.distance-b.profile.proximal) < 0.000001 && head.radius == b.profile.tendon);
    assert(abs(pose.length-tail.distance-b.profile.distal) < 0.000001 && tail.radius == b.profile.tendon);
}

fn pair(left: bool, back: bool) {
    var s = rig::Skeleton {};
    var m = bone::Model {};
    let ids,err = arm::build(s,m,arm::Shape { left:left });
    assert(err.len == 0);
    assert(arm::pose(s,ids,0.61,0.23));
    var b = muscle::Binding {};
    let before = s.joints[ids.radial].world;
    assert(muscle::upper(b,s,m,ids,back).status == muscle::Status.Ok);
    assert(s.joints[ids.radial].world == before);
    var shape = muscle::Sample {};
    var rest: f32 = 0;
    var lengths: f32[3] = [0;3];
    var peaks: f32[3] = [0;3];
    let angles: f32[3] = [0,0.78539816,1.57079633];
    for index in [0,1,2,1,0] {
        assert(arm::pose(s,ids,angles[index],0));
        assert(muscle::sample(shape,b,s,m).status == muscle::Status.Ok);
        verify(shape,b,s,m);
        if rest == 0 { assert(abs(shape.length-b.rest_length) < 0.000001); }
        if lengths[index] != 0 { assert(lengths[index] == shape.belly && peaks[index] == shape.peak); }
        lengths[index] = shape.belly;
        peaks[index] = shape.peak;
        var body = Mesh {};
        var ends = Mesh {};
        assert(muscle::surface(body,ends,shape,24));
        let size = volume(body);
        if rest == 0 { rest = size; }
        assert(size > 0 && abs(size/rest-1) < 0.005);
        for j in 25 { assert(ends.positions[muscle::END_STEPS*25+j] == body.positions[j]); }
        assert(muscle::sample(shape,b,s,m,1.0).status == muscle::Status.Ok);
        verify(shape,b,s,m);
        assert(shape.peak > peaks[index]*1.17);
        var active = Mesh {};
        var tendons = Mesh {};
        assert(muscle::surface(active,tendons,shape,24));
        assert(abs(volume(active)/rest-1) < 0.005);
    }
    for i in 1..3 {
        if back {
            assert(peaks[i] < peaks[i-1] && lengths[i] > lengths[i-1]);
        } else {
            assert(peaks[i] > peaks[i-1] && lengths[i] < lengths[i-1]);
        }
    }

    // One and a half degrees per step. Check vertex identity through the
    // turn, including the seam, then seek directly into its middle.
    var prev: float3[>..] = [];
    var middle: float3[>..] = [];
    let track = [muscle::Command { 0,1 },muscle::Command { 1.2,0 }];
    for i in 61 {
        assert(arm::pose(s,ids,angles[2],angles[2]*i/60));
        let result = muscle::animate(shape,b,s,m,0.2+i/60.0,track);
        assert(result.status == muscle::Status.Ok);
        verify(shape,b,s,m);
        var belly = Mesh {};
        var tendon = Mesh {};
        assert(muscle::surface(belly,tendon,shape,24));
        assert(abs(volume(belly)/rest-1) < 0.005);
        if i > 0 {
            for p,k in belly.positions { assert(distance(p,prev[k]) < 0.0007); }
        }
        prev.clear();
        prev.append(belly.positions);
        if i == 30 { middle.append(belly.positions); }
    }
    assert(arm::pose(s,ids,angles[2],angles[2]*30/60));
    var direct = muscle::Sample {};
    assert(muscle::animate(direct,b,s,m,0.7,track).status == muscle::Status.Ok);
    var mesh = Mesh {};
    var tendon = Mesh {};
    assert(muscle::surface(mesh,tendon,direct,24));
    assert(mesh.positions == middle);
    var scene = Scene {};
    assert(muscle::draw(scene,direct,Material {},Material {}));
    assert(muscle::inspect(scene,direct));
    assert(scene.instances.len >= 5);
}

fn activation() {
    let p = muscle::Profile { contract:0.2,release:0.4 };
    let keys = [muscle::Command { 0,1 },muscle::Command { 0.1,0 }];
    let midway,ok = muscle::activation(p,keys,0.1);
    let fade,ok2 = muscle::activation(p,keys,0.3);
    let done,ok3 = muscle::activation(p,keys,0.5);
    assert(ok && ok2 && ok3 && abs(midway-0.5) < 0.000001 && abs(fade-0.25) < 0.000001 && done == 0);
    let early,ok4 = muscle::activation(p,keys,-1.0);
    assert(ok4 && early == 0);
    let invalid,bad = muscle::activation(p,[keys[0],keys[0]],0.3);
    assert(!bad && invalid == 0);
    let inf = binary::f32_of_bits(0x7f800000);
    let invalid2,bad2 = muscle::activation(p,[muscle::Command { 0,inf }],0);
    assert(!bad2 && invalid2 == 0);
}

fn routing() {
    // A submillimeter shaft crosses the interior of a long tapered
    // segment. Coarse interval searches can skip this contact entirely.
    var crossing = muscle::Sample {};
    crossing.sections.push(muscle::Section { float3_0,0.0001,0 });
    crossing.sections.push(muscle::Section { v(1,0,0),0.0002,1 });
    for i in 101 {
        let x: f32 = i*0.01;
        let c = bone::Capsule { v(x,0,-0.01),v(x,0,0.01),0.0001 };
        let hit = muscle::inspect_clearance(crossing,c,0);
        assert(hit.status == muscle::Status.Penetrating);
        assert(abs(hit.clearance+0.0002+0.0001*x) < 0.000001);
    }
    var s = rig::Skeleton {};
    var m = bone::Model {};
    let j = rig::joint(s,-1,float3_0);
    let shaft = bone::add(m,s,bone::Bone { "shaft",j,float3_0,v(0.35,0,0),v(0,1,0),0.012 });
    assert(bone::attach(m,bone::Landmark { "start",shaft,v(0,0.018,0) }) >= 0);
    assert(bone::attach(m,bone::Landmark { "end",shaft,v(0.35,0.018,0) }) >= 0);
    var binding = muscle::Binding {};
    var shape = muscle::Sample {};
    assert(muscle::bind(binding,s,m,"start","end").status == muscle::Status.Ok);
    assert(muscle::sample(shape,binding,s,m).status == muscle::Status.Ok);
    let hit = muscle::inspect_clearance(shape,bone::capsule(s,m.bones[0]),0);
    assert(hit.status == muscle::Status.Penetrating && hit.clearance < -0.01 && hit.segment >= 0);
    let wrap = [muscle::Wrap { shaft,v(0,1,0),0.001 }];
    let clear = muscle::bind(binding,s,m,"start","end",[],wrap);
    assert(clear.status == muscle::Status.Ok && clear.clearance > 0);
    assert(muscle::sample(shape,binding,s,m).status == muscle::Status.Ok);
    assert(shape.sections[24].center.y > 0.029);
    assert(muscle::bind(binding,s,m,"start","missing").status == muscle::Status.BadMark);
    assert(muscle::bind(binding,s,m,"start","start").status == muscle::Status.Discontinuous);
    assert(muscle::bind(binding,s,m,"start","end",[],[muscle::Wrap { 0,v(1,0,0) }]).status == muscle::Status.BadWrap);
    let bad = muscle::Profile { tendon:0.04 };
    assert(muscle::bind(binding,s,m,"start","end",[],[],bad).status == muscle::Status.BadProfile);
    let short = muscle::Profile { proximal:0.2,distal:0.2 };
    assert(muscle::bind(binding,s,m,"start","end",[],[],short).status == muscle::Status.Collapsed);
    assert(muscle::sample(shape,binding,s,m,2).status == muscle::Status.BadTrack);
    m.landmarks[0].local.y = 0.012;
    assert(muscle::sample(shape,binding,s,m).status == muscle::Status.Penetrating);
    var scene = Scene {};
    assert(muscle::inspect(scene,shape));
    assert(!muscle::draw(scene,shape,Material {},Material {}));
}

fn main() {
    activation();
    routing();
    for left in [false,true] {
        for back in [false,true] { pair(left,back); }
    }
    print("muscle tests passed");
}
