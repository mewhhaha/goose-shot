// A plain adult whose motion lives in mannequin.json. Edit the poses and
// run the film again. Nothing recompiles.
import shot from "../../src";

const SHEET = "examples/rig/mannequin.json";
let JOINTS = ["Pelvis","Chest","Head","HipL","KneeL","FootL","HipR","KneeR","FootR",
              "ShoulderL","ElbowL","HandL","ShoulderR","ElbowR","HandR"];
var sheet = poses::Sheet {};

// A rounded taper from the joint to a point below it.
fn part(m: Mesh&, center: float3, size: float3, drop: f32 = 0, taper: f32 = 1) {
    uv_sphere(m,1,32,20);
    for &p in m.positions {
        let low = p.y < 0;
        let r = if low { taper } else { 1.0 };
        p = center+p*size*r-v(0,if low { drop } else { 0 },0);
    }
    recompute_normals(m);
}

fn draw(s: Scene&, f: Frame) {
    var actor = rig::Skeleton {};
    let ids,err = body::build(actor,body::adult());
    assert(err == "");
    let r = poses::apply(actor,sheet,f.time);
    if r.message != "" { fail(r.message); }
    if r.residual > 0.005 {
        fail(str(JOINTS[r.joint]," misses its goal by ",r.residual," m at frame ",f.number));
    }

    let coat = add_material(s,Material { albedo:v(0.07,0.29,0.42),roughness:0.55 });
    let dark = add_material(s,Material { albedo:v(0.035,0.045,0.06),roughness:0.5 });
    let skin = add_material(s,Material { albedo:v(0.72,0.43,0.28),roughness:0.5 });
    for j,i in actor.joints {
        let local = rig::combine(j.bind,j.delta);
        add_node(s,j.parent,Transform { local.translation,local.rotation },JOINTS[i]);
    }
    for i in 15 {
        var m = Mesh {};
        var mat = coat;
        if i == ids.pelvis { part(m,v(0,0.02,0),v(0.155,0.12,0.115)); mat = dark; }
        else if i == ids.chest { part(m,v(0,0.09,0),v(0.185,0.16,0.125),0.17,0.75); }
        else if i == ids.head { part(m,v(0,0.1,0.015),v(0.087,0.112,0.102),0.01,0.86); mat = skin; }
        else if i == ids.hip_l || i == ids.hip_r { part(m,float3_0,rgb(0.085),0.43,0.68); mat = dark; }
        else if i == ids.knee_l || i == ids.knee_r { part(m,float3_0,rgb(0.06),0.4,0.7); mat = dark; }
        else if i == ids.foot_l || i == ids.foot_r { part(m,v(0,-0.028,0.055),v(0.045,0.042,0.125)); mat = skin; }
        else if i == ids.shoulder_l || i == ids.shoulder_r { part(m,float3_0,rgb(0.058),0.31,0.75); }
        else if i == ids.elbow_l || i == ids.elbow_r { part(m,float3_0,rgb(0.045),0.26,0.74); }
        else { part(m,v(0,-0.055,0.01),v(0.036,0.075,0.028)); mat = skin; }
        instance(s,add_mesh(s,m),Transform {},mat);
        add_node(s,i,Transform {},str(JOINTS[i],"Mesh"),s.instances.len-1);
    }
    // The neck and nose follow the head.
    for i in 2 {
        var m = Mesh {};
        if i == 0 { part(m,v(0,0.01,0),v(0.048,0.05,0.048),0.075,1.08); }
        else { part(m,v(0,0.085,0.12),v(0.013,0.022,0.018)); }
        instance(s,add_mesh(s,m),Transform {},skin);
        add_node(s,ids.head,Transform {},if i == 0 { "Neck" } else { "Nose" },s.instances.len-1);
    }

    if f.param("stage") > 0.5 {
        var wall = Mesh {};
        cyclorama(wall,14,6,-3,1.4,7);
        instance(s,add_mesh(s,wall),Transform {},Material { albedo:v(0.62,0.6,0.55),roughness:0.9 });
    }
    let focus = v(0,1.2,0);
    let turn = f.param("view");
    s.camera = Camera { eye:focus+v(5*trig::sin(turn),0.35,5*trig::cos(turn)),aim:focus,ortho_height:2.75 };
    s.environment = v(0.24,0.27,0.31);
    area_light(s,v(-2,3.4,2.6),focus,v(0,1,0),2,2,v(62,57,50));
    area_light(s,v(2.4,2.4,-1),focus,v(0,1,0),1.8,1.8,v(26,32,38));
}

fn main() {
    poses::open(sheet,SHEET,JOINTS);
    film(Film { title:"Mannequin",frames:91,fps:30,
        render:Render { width:480,height:480,spp:8,jobs:2 },
        params:[Param { "stage",1,0,1 },Param { "view",0.6,-3.15,3.15 }] },draw);
}
