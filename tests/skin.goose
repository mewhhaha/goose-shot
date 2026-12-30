import shot from "../src";
import binary;

fn arm_motion() {
    var s = rig::Skeleton {};
    var model = bone::Model {};
    let ids,err = arm::build(s,model);
    assert(err.len == 0);
    var biceps = muscle::Binding {};
    var triceps = muscle::Binding {};
    assert(muscle::upper(biceps,s,model,ids).status == muscle::Status.Ok);
    assert(muscle::upper(triceps,s,model,ids,true).status == muscle::Status.Ok);
    var fat0 = fat::State {};
    var binding = skin::Binding {};
    var front = muscle::Sample {};
    var back = muscle::Sample {};
    let layout = arm::Layout {};
    var crease: skin::Change[>..] = [];
    var twist: skin::Change[>..] = [];
    let elbow = skin::Driver { ids.elbow,v(0,0,1) };
    let palm = skin::Driver { ids.radial,ids.turn_axis,0.1,1.4 };
    let pair = [elbow,palm];
    let row = layout.upper+layout.bend/2;
    let inner = row*(layout.sides+1);
    let outer = inner+layout.sides/2;
    let marker = 10*(layout.sides+1)+layout.sides/4;
    var bent: float3[>..] = [];
    var peak: f32 = 0;
    for index in [0,1,2,3,4,3,2,1,0] {
        let lift: f32 = min(index,2)*0.5;
        let turn: f32 = max(0,index-2)*0.5;
        assert(arm::pose(s,ids,1.57079633*lift,1.4*turn));
        assert(muscle::sample(front,biceps,s,model,lift).status == muscle::Status.Ok);
        assert(muscle::sample(back,triceps,s,model).status == muscle::Status.Ok);
        var support = Mesh {};
        assert(arm::limb(support,s,model,ids,front,back,layout));
        if fat0.tick < 0 { assert(arm::padding(fat0,support,layout).status == fat::Status.Ok); }
        else { assert(fat::reset(fat0,support).status == fat::Status.Ok); }
        var tissue = Mesh {};
        assert(fat::surface(tissue,fat0));
        for uv in tissue.uvs { tissue.uvs1.push(uv*0.417); }
        if binding.pins.len == 0 {
            assert(arm::cover(binding,tissue).status == skin::Status.Ok);
            assert(binding.pins.len > tissue.positions.len*3 && skin::bytes(binding) > 0);
            assert(arm::crease(crease,binding,layout));
            assert(arm::crease(twist,binding,layout,true));
        }
        let targets = [skin::Target { "bend",pair[..1],crease[..] },skin::Target { "turn",pair[..],twist[..] }];
        var out = Mesh {};
        let result = skin::deform(out,binding,tissue,s,targets);
        assert(result.status == skin::Status.Ok && result.min_clearance > 0.0015);
        assert(result.max_slide < 0.00231 && result.max_stretch < 0.6);
        peak = max(peak,result.max_slide);
        assert(out.faces == binding.faces && out.uvs == binding.uvs && out.uvs1 == binding.uvs1);
        assert(out.positions[inner] == out.positions[inner+layout.sides]);
        assert(out.normals[inner] == out.normals[inner+layout.sides]);
        for n in out.normals { assert(abs(length(n)-1.0) < 0.00001); }
        let pin .= binding.pins[marker];
        let f = skin::basis(tissue,pin.face,pin.weights);
        let slide = out.positions[marker]-(f.origin+skin::vector(f,pin.offset));
        assert(abs(dot(slide,f.normal)) < 0.000001 && length(slide) < pin.paint.reach);
        if index == 0 { assert(out.positions == binding.positions && result.max_slide == 0); }
        if index == 2 {
            if bent.len == 0 { bent.append(out.positions); }
            else { assert(bent == out.positions); }
            var plain = Mesh {};
            assert(skin::deform(plain,binding,tissue,s).status == skin::Status.Ok);
            assert(dot(out.positions[inner]-plain.positions[inner],plain.normals[inner]) < -0.001);
            assert(dot(out.positions[outer]-plain.positions[outer],plain.normals[outer]) > 0.0006);
            assert(distance(out.positions[marker],binding.positions[marker]) > 0.001);
            var captured: skin::Change[>..] = [];
            assert(skin::sculpt(captured,binding,tissue,plain,plain).status == skin::Status.Ok && captured.len == 0);
            assert(skin::sculpt(captured,binding,tissue,plain,out).status == skin::Status.Ok && captured.len > 0);
            let restored = [skin::Target { "sculpt",pair[..1],captured[..] }];
            var reproduced = Mesh {};
            assert(skin::deform(reproduced,binding,tissue,s,restored).status == skin::Status.Ok);
            for p,i in reproduced.positions { assert(distance(p,out.positions[i]) < 0.000001); }
        }
        if index == 4 {
            var elbow_only = Mesh {};
            assert(skin::deform(elbow_only,binding,tissue,s,targets[..1]).status == skin::Status.Ok);
            assert(elbow_only.positions != out.positions);
            assert(distance(out.positions[out.positions.len-12],bent[out.positions.len-12]) > 0.001);
        }
    }
    assert(peak > 0.001);
}

fn painted() {
    var s = rig::Skeleton {};
    var support = Mesh {};
    plane(support,0.4,0.3);
    var detail = Mesh {};
    plane(detail,0.4,0.3);
    for &p in detail.positions { p.y = 0.002; }
    subdivide(detail,1);
    var b = skin::Binding {};
    var map: skin::Paint[>..] = [];
    map.resize(detail.positions.len,skin::Paint { 1,0.001 });
    map[0] = skin::Paint {};
    assert(skin::bind(b,support,detail,map[..]).status == skin::Status.Ok);
    for &p in support.positions { p.x *= 1.7; }
    var out = Mesh {};
    let report = skin::deform(out,b,support,s);
    assert(report.status == skin::Status.Ok && abs(report.max_slide-0.001) < 0.000001);
    assert(distance(out.positions[0],support.positions[0]+v(0,0.002,0)) < 0.000001);
    let turn = spin(normalize(v(1,2,-1)),1.02);
    let shift = v(0.7,-0.23,1.1);
    var reference: float3[>..] = [];
    reference.append(out.positions);
    for &p,i in support.positions {
        p = rotate(turn,p)+shift;
        support.normals[i] = rotate(turn,support.normals[i]);
    }
    assert(skin::deform(out,b,support,s).status == skin::Status.Ok);
    for p,i in out.positions { assert(distance(p,rotate(turn,reference[i])+shift) < 0.00001); }
}

fn half_turn() {
    var s = rig::Skeleton {};
    let j = rig::joint(s,-1,float3_0);
    let axis = v(0,0,1);
    let forward = [skin::Driver { j,axis,0,3.14159265 }];
    let reverse = [skin::Driver { j,axis,0,-3.14159265 }];
    for rotation in [floatq { 0,0,1,0 },spin(axis,3.14159265),spin(axis,-3.14159265)] {
        for q in [rotation,-rotation] {
            s.joints[j].delta.rotation = q;
            let a,ok = skin::response(s,forward);
            let b,valid = skin::response(s,reverse);
            assert(ok && valid && a == 1 && b == 0);
        }
    }
    s.joints[j].delta.rotation = spin(axis,-3.14159);
    let weight,ok = skin::response(s,reverse);
    assert(ok && weight > 0.99999);
}

fn contact() {
    var s = rig::Skeleton {};
    var support = Mesh {};
    plane(support,0.4,0.2);
    rectangle(support,v(0,0.02,0),v(0.4,0,0),v(0,0,-0.2));
    var detail = Mesh {};
    rectangle(detail,v(0,0.002,0),v(0.2,0,0),v(0,0,-0.1));
    var b = skin::Binding {};
    assert(skin::bind(b,support,detail).status == skin::Status.Ok);
    var out = Mesh {};
    assert(skin::deform(out,b,support,s).status == skin::Status.Ok);
    // The gap at each pin remains positive, but the second support sheet
    // has moved through that gap. Only the spatial test can see the fold.
    for &p in support.positions[4..] { p.y = 0.001; }
    let contact = skin::deform(out,b,support,s);
    assert(contact.status == skin::Status.Crossing && contact.vertex >= 0 && contact.face >= 2);
    assert(out.positions == detail.positions);
    b.settings.crossings = false;
    let relaxed = skin::deform(out,b,support,s);
    assert(relaxed.status == skin::Status.Ok && relaxed.min_clearance > 0.0019);
}

fn rejected() {
    var s = rig::Skeleton {};
    let j = rig::joint(s,-1,float3_0);
    s.joints[j].delta.rotation = spin(v(0,0,1),-1.0);
    rig::evaluate(s);
    var support = Mesh {};
    plane(support,0.4,0.2);
    var detail = Mesh {};
    plane(detail,0.4,0.2);
    for &p in detail.positions { p.y = 0.002; }
    var b = skin::Binding {};
    assert(skin::bind(b,support,detail).status == skin::Status.Ok);
    let drivers = [skin::Driver { j,v(0,0,1),0,-1.0 }];
    let weight,ok = skin::response(s,drivers);
    assert(ok && weight > 0.99999);
    let inward = [skin::Change { 0,v(0,0,-0.007) }];
    let target = skin::Target { "dent",drivers[..],inward[..] };
    var out = Mesh {};
    assert(skin::deform(out,b,support,s).status == skin::Status.Ok);
    let crossing = skin::deform(out,b,support,s,[target]);
    assert(crossing.status == skin::Status.Crossing && crossing.vertex == 0 && out.positions == detail.positions);
    assert(skin::deform(out,b,support,s,[target,target]).status == skin::Status.Duplicate);
    let invalid = [skin::Change { 44,float3_0 }];
    let bad = skin::Target { "bad",drivers[..],invalid[..] };
    assert(skin::deform(out,b,support,s,[bad]).status == skin::Status.BadTarget);
    let broken = [skin::Driver { 2,v(0,1,0) }];
    let malformed = skin::Target { "missing",broken[..],inward[..] };
    assert(skin::deform(out,b,support,s,[malformed]).status == skin::Status.BadTarget);
    let nan = binary::f32_of_bits(0x7fc00000);
    assert(skin::bind(b,support,detail,[skin::Paint { nan,0.01 };4]).status == skin::Status.BadPaint);
    detail.positions[1].y = -0.01;
    assert(skin::bind(b,support,detail).status == skin::Status.Crossing);
    detail.positions[1].y = 0.2;
    assert(skin::bind(b,support,detail).status == skin::Status.TooFar);
    support.positions[0] = support.positions[1];
    assert(skin::deform(out,b,support,s).status == skin::Status.BadMesh);
    assert(out.positions == b.positions);
}

fn main() {
    arm_motion();
    painted();
    half_turn();
    contact();
    rejected();
    print("skin tests passed");
}
