// A joint test stand for the clothing driver. All lengths are metres.
namespace swing;
import shot from "../src";

fn record(m: garment::Motion&, r: rig::Skeleton&, t: f32, lift: f32, bend: f32, turn: f32) {
    r.joints[0].delta.rotation = mul(spin(v(0,1,0),turn),spin(v(0,0,1),lift));
    r.joints[1].delta.rotation = spin(v(0,0,1),bend);
    r.joints[2].delta.rotation = spin(v(0,1,0),turn*0.25);
    assert(garment::key(m,r,t));
}

fn create(s: garment::State&, d: garment::Driver&, m: garment::Motion&, pattern: garment::Pattern&,
          settings: garment::Settings = garment::Settings { hz:180,iterations:12 }, rows: i64 = 18, columns: i64 = 10) {
    var r = rig::Skeleton {};
    let shoulder = rig::joint(r,-1,v(0,0.72,0));
    let elbow = rig::joint(r,shoulder,v(0,-0.295,0));
    let wrist = rig::joint(r,elbow,v(0,-0.265,0));
    var rest = Mesh {};
    let spec = garment::Sleeve { top:v(0,0.662,0),end:v(0,0.16,0),upper:0.095,cuff:0.068,
                                 roll:v(0,0,1),gap:0,rows:rows,columns:columns };
    assert(garment::sleeve(rest,pattern,spec));
    // Gather the outer elbow so the cloth has spare length to unfold.
    // Keep both attachment rings in place and the two seams coincident.
    for &p,i in rest.positions {
        let row = (i/(columns+1))%(rows+1);
        if row == 0 || row == rows { continue; }
        let radial = normalize(v(p.x,0,p.z));
        let bias = clamp(0.5-radial.x*0.5,0.0,1.0);
        let fold: f32 = if row%2 == 0 { 0.008 } else { -0.008 };
        p += radial*(fold*bias);
    }
    recompute_normals(rest);
    assert(garment::sew(s,rest,pattern,settings,false,1,0).status == garment::Status.Ok);
    for id in pattern.hem { assert(garment::attach(d,s,id,r,wrist)); }
    // The top edge can flutter between four soft straps.
    for i in [columns/3,2*columns/3,columns+1+columns/3,columns+1+2*columns/3] {
        assert(garment::attach(d,s,pattern.top[i],r,shoulder,0.78));
    }
    d.clearance = 0.005;
    d.strain_threshold = 0.05;
    d.colliders.push(garment::Collider { shoulder,float3_0,v(0,-0.295,0),0.05,0.29 });
    d.colliders.push(garment::Collider { elbow,float3_0,v(0,-0.265,0),0.04,0.33 });
    d.colliders.push(garment::Collider { elbow,float3_0,float3_0,0.054,0.21 });
    record(m,r,0.0,0,0,0);
    record(m,r,0.16,0,0,0);
    record(m,r,0.54,0.24,1.53,0);
    record(m,r,0.72,0.24,1.53,0);
    record(m,r,0.90,0.54,0.74,0);
    record(m,r,1.0333333,0.54,0.74,1.48);
    record(m,r,1.13,0.54,0.74,1.48);
    record(m,r,1.5,0.06,0.0,0.16);
}
