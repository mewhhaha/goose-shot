namespace locks;
import shot from "../src";

const HZ: i64 = 120;
const STOP: i64 = 78;
const LAST: i64 = 300;

fn head(r: rig::Skeleton&, tick: i64) {
    if r.joints.len == 0 {
        rig::joint(r,-1,v(0,0.205,-0.01));
        rig::joint(r,-1,v(0,0.468,0));
    }
    let phase = ramp(tick,24,72);
    let shrug = ease(ramp(tick,34,STOP),Ease.Smooth);
    r.joints[0].delta = rig::Pose { v(0,0.014*shrug,0),spin(v(0,0,1),0.103*shrug) };
    // Finish the head turn at full speed. The shoulders settle six
    // ticks later. Neither transform moves during the settling window.
    let turn = phase*phase*(1.9-0.9*phase);
    r.joints[1].delta = rig::Pose { v(0.026*turn,0.018*turn,0),spin(v(0,1,0),-0.84+1.89*turn) };
    rig::evaluate(r);
}

fn build(s: groom::State&, d: groom::Driver&, m: groom::Motion&, count: i64) {
    assert(count >= 2 && m.times.len == 0);
    var rig0 = rig::Skeleton {};
    head(rig0,0);
    let scalp = rig0.joints[1].world;
    for i in count {
        let row = i%3;
        let a: f32 = 3.78*(i*1.0/(count-1)-0.5);
        let side = v(trig::sin(a),0,-trig::cos(a));
        let lat: f32 = 0.29+0.325*row;
        var path: float3[>..] = [];
        for k in 6 {
            let t: f32 = k/5.0;
            let angle = lat+(1.57-lat)*t;
            let rise = ease(t,Ease.Smooth);
            let radius: f32 = 0.139+(0.021-0.008*row)*rise;
            let p = (side*trig::sin(angle)+v(0,trig::cos(angle),0))*radius;
            path.push(garment::world_point(scalp,p));
        }
        let length: f32 = 0.274-0.018*row+0.013*trig::cos(5*a);
        for k in 1..7 {
            let t: f32 = k/6.0;
            let spread: f32 = (0.16-0.008*row)+0.029*t+0.013*trig::sin(5.5*t);
            let p = side*spread+v(0,-length*t,0);
            path.push(garment::world_point(scalp,p));
        }
        assert(groom::guide(s,path[..],(874+i) as u64,path[0]-scalp.translation));
        assert(groom::attach(m,s,rig0,1));
    }
    m.colliders.push(garment::Collider { 1,float3_0,float3_0,0.13,0.17 });
    m.colliders.push(garment::Collider { 0,v(-0.174,0,0),v(0.174,0,0),0.073,0.36 });
    d.dynamics = groom::Dynamics { physics:sim::Physics { hz:HZ,drag:54 },radius:0.0055,root_hz:24,bend_hz:9 };
    d.volume = groom::Volume { carry:0.72,spacing:0.013,strength:0.27,passes:2,budget:262144 };
    for i in 14 {
        let tick = i*6;
        head(rig0,tick);
        assert(groom::key(m,rig0,tick*1.0/HZ));
    }
}

fn style() -> groom::Style {
    groom::Style { children:5,sides:4,radius:0.0038,tip:0.2,spread:0.009,clump:0.17,frizz:0.18,trim:0.09,dye:true }
}
