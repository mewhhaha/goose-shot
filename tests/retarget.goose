import shot from "../src";

fn near(a: float3,b: float3) { assert(distance(a,b) < 1e-5); }
fn same(a: floatq,b: floatq) { assert(abs(abs(dot(a,b))-1.0) < 1e-5); }

fn check_paths() {
    var s = rig::Skeleton {};
    let root = rig::joint(s,-1,float3_0);
    let left = rig::joint(s,root,v(1,0,0));
    let wrist = rig::joint(s,left,v(0,1,0));
    let right = rig::joint(s,root,v(-1,0,0));
    let other = rig::joint(s,right,v(0,1,0));
    let names = ["R~ig","L/arm","wrist","R","wrist"];
    assert(joint_path::find(s,names,"wrist") == -2);
    assert(joint_path::find(s,names,"/R~0ig/R/wrist") == other);
    assert(joint_path::find(s,names,"/R/wrist") == -1);
    assert(joint_path::find(s,names,"L/arm") == left);
    var path: u8[>..] = [];
    assert(joint_path::write(path,s,names,wrist) && path[..] == "/R~0ig/L~1arm/wrist");
    assert(joint_path::find(s,names,path[..]) == wrist);
    assert(!joint_path::write(path,s,names,-1));
    var a = rig::Skeleton {};
    rig::joint(a,-1,float3_0);
    var map = retarget::Mapping {};
    let rule = retarget::Rule { "hand",path[..] };
    let d = retarget::build(map,a,["hand"],s,names,[rule]);
    assert(d.message.len == 0 && map.sources[wrist] == 0 && map.sources[other] == -1);
    let multiple = retarget::build(map,a,["hand"],s,names,[retarget::Rule { "hand","wrist" }]);
    assert(multiple.message == "ambiguous target joint" && multiple.rule == 0);
    let missing = retarget::build(map,a,["hand"],s,names,[retarget::Rule { "hand","ankle" }]);
    assert(missing.message == "missing target joint" && missing.rule == 0);
    let unknown = retarget::build(map,s,names,a,["hand"],[retarget::Rule { "wrist","hand" }]);
    assert(unknown.message == "ambiguous source joint");
    let auto = retarget::build(map,s,names,a,["wrist"]);
    assert(auto.message == "ambiguous source name" && auto.joint == wrist);
    assert(map.sources.len == 5 && map.sources[wrist] == 0);
    // The explicit path claims one wrist, leaving the other unique.
    let target_names = ["base","arm","wrist","forearm","wrist"];
    let exact = retarget::Rule { path[..],"/base/arm/wrist" };
    let d2 = retarget::build(map,s,names,s,target_names,[exact]);
    assert(d2.message == "" && map.sources[wrist] == wrist && map.sources[other] == other);
}

fn check_arm() {
    var source = rig::Skeleton {};
    let base = rig::joint(source,-1,v(2,0,0));
    let elbow = rig::joint(source,base,v(1,0,0));
    rig::joint(source,elbow,v(1,0,0));
    var target = rig::Skeleton {};
    let shoulder = rig::joint(target,-1,v(-1,0,0));
    let helper = rig::joint(target,shoulder,v(0.25,0,0));
    let twist = spin(v(1,0,0),1.57079633);
    let hinge = rig::joint(target,helper,v(1.25,0,0),twist);
    let tip = rig::joint(target,hinge,v(0.75,0,0));
    let a = ["root","elbow","hand"];
    let b = ["base","helper","joint","hand"];
    var map = retarget::Mapping {};
    let rules = [retarget::Rule { "root","base" },
                 retarget::Rule { "elbow","/base/helper/joint" },
                 retarget::Rule { "toe","toe",false }];
    let d = retarget::build(map,source,a,target,b,rules,retarget::Settings { root_scale:0.5 });
    assert(d.message.len == 0 && map.sources[tip] == 2);
    target.joints[helper].delta.translation = v(5,5,5);
    assert(retarget::apply(target,source,map).len == 0);
    for &joint in target.joints {
        near(joint.delta.translation,float3_0);
        same(joint.delta.rotation,floatq_identity);
    }
    near(target.joints[tip].world.translation,v(1.25,0,0));
    source.joints[elbow].delta.rotation = spin(v(0,0,1),1.04719755);
    source.joints[base].delta.translation = v(0,0,2);
    rig::evaluate(source);
    assert(retarget::apply(target,source,map).len == 0);
    near(target.joints[shoulder].world.translation,v(-1,0,1));
    near(target.joints[helper].world.translation,v(-0.75,0,1));
    assert(target.joints[helper].delta == rig::Pose {});
    let forearm = target.joints[tip].world.translation-target.joints[hinge].world.translation;
    near(forearm,v(0.375,0.64951905,0));
    same(target.joints[hinge].world.rotation,mul(source.joints[elbow].world.rotation,twist));
    assert(abs(length(forearm)-0.75) < 1e-6);
    // A non-root translation on the source cannot stretch a target bone.
    source.joints[elbow].delta.translation = v(3,0,0);
    rig::evaluate(source);
    assert(retarget::apply(target,source,map).len == 0);
    near(target.joints[hinge].world.translation,v(0.5,0,1));
    assert(retarget::apply(source,target,map).len > 0);
}

fn legs(s: rig::Skeleton&, scale: f32, thigh: f32, calf: f32) {
    let root = rig::joint(s,-1,v(0,0.8*scale,0));
    for i in 2 {
        let side: f32 = if i == 0 { -1 } else { 1 };
        let hip = rig::joint(s,root,v(0.12*side*scale,0,0));
        let knee = rig::joint(s,hip,v(0,-thigh*scale,0));
        rig::joint(s,knee,v(0,-calf*scale,0));
    }
}

fn walk(s: rig::Skeleton&, t: f32) {
    s.joints[0].delta.translation = v(0,0,t*0.52);
    for i in 2 {
        let sign: f32 = if i == 0 { -1.0 } else { 1.0 };
        let hip = 1+3*i;
        let bend = sign*trig::sin(6.2831853*t);
        s.joints[hip].delta.rotation = spin(v(1,0,0),0.3*bend);
        s.joints[hip+1].delta.rotation = spin(v(1,0,0),0.28+0.2*bend);
    }
    rig::evaluate(s);
}

fn check_contact(scale: f32, thigh: f32, calf: f32) {
    var a = rig::Skeleton {};
    var b = rig::Skeleton {};
    legs(a,1,0.48,0.48);
    legs(b,scale,thigh,calf);
    let names = ["root","L","knee.L","foot.L","R","knee.R","foot.R"];
    var map = retarget::Mapping {};
    let d = retarget::build(map,a,names,b,names,[],retarget::Settings { root_scale:scale });
    assert(d.message.len == 0);
    let placement = rig::Pose { v(1.5,0,-0.5),spin(v(0,1,0),0.57) };
    var drift: f32 = 0;
    var locked = 0;
    for frame in 121 {
        let time: f32 = frame/120.0;
        walk(a,time);
        assert(retarget::apply(b,a,map).len == 0);
        for i in 2 {
            let side: f32 = if i == 0 { -1 } else { 1 };
            let x = 0.12*side*scale;
            let local = v(x,0,(0.1+0.22*i)*scale);
            let anchor = placement.translation+rotate(placement.rotation,local);
            let pole = placement.translation+rotate(placement.rotation,v(x,0.3*scale,1.25*scale));
            let foot = (3+3*i) as i32;
            let c = retarget::Contact { foot,0.5*i,0.5*(i+1),anchor,pole,0.125 };
            let before = b.joints[foot].world;
            let result = retarget::plant(b,c,time,placement);
            if time >= c.start && time < c.end {
                assert(result.status == retarget::Status.Planted && result.weight == 1);
                let world = rig::combine(placement,b.joints[foot].world);
                drift = max(drift,distance(world.translation,anchor));
                same(before.rotation,b.joints[foot].world.rotation);
                locked++;
            } else if time == c.end {
                assert(result.status == retarget::Status.Releasing && result.weight == 1);
            } else if time > c.end && time < c.end+c.release {
                assert(result.status == retarget::Status.Releasing && result.weight > 0 && result.weight < 1);
                assert(result.solve_error < 1e-5 && result.residual > result.solve_error);
            } else if time < c.start || time >= c.end+c.release {
                assert(result.status == retarget::Status.Inactive);
                assert(before == b.joints[foot].world);
            }
        }
    }
    print("scale ",scale,", maximum foot drift ",drift," m");
    assert(locked == 120 && drift < 0.01);
    let distant = retarget::Contact { 3,0,1,v(0,0,9),v(0,0,1) };
    let reached = retarget::plant(b,distant,0.5);
    assert(reached.status == retarget::Status.Unreachable && reached.residual > 4);
    let invalid = retarget::Contact { 1,0,1,float3_0,float3_0 };
    assert(retarget::plant(b,invalid,0.5).status == retarget::Status.Invalid);
}

fn main() {
    check_paths();
    check_arm();
    check_contact(0.78,0.42,0.48);
    check_contact(1.24,0.52,0.43);
    print("retarget tests passed");
}
