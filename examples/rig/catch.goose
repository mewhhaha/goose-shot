// Catch a falling weight. The elbow, both muscles and the held mass
// share the result of the same motor solve at each requested time.
import shot from "../../src";
import lifting from "../../studies";

fn finish(s: Scene&, name: const u8[:], color: float3, metal: f32 = 0, rough: f32 = 0.34) -> i32 {
    let m = add_material(s,Material { albedo:color,metallic:metal,roughness:rough,clearcoat:0.11 });
    assert(name_material(s,m,name) == "");
    m
}

fn part(s: Scene&, parent: i64, name: const u8[:], mesh: i32, material: i32,
        p: float3, q: floatq = floatq_identity) {
    instance(s,mesh,Transform {},material);
    add_node(s,parent,Transform { translation:p,rotation:q },name,s.instances.len-1);
}

fn tissue(s: Scene&, pose: const muscle::Sample&, skeleton: const rig::Skeleton&,
          model: const bone::Model&, name: const u8[:], color: float3, tendon: i32, back: bool) {
    var belly = Mesh {};
    var ends = Mesh {};
    assert(muscle::surface(belly,ends,pose,48));
    // Carry the landmark ends into the tapered bone shafts.
    let names = if back { ["triceps.origin","triceps.insertion"] } else { ["biceps.origin","biceps.insertion"] };
    for label,i in names {
        let shaft = model.landmarks[bone::find(model,label)].bone;
        let row = pose.sections[i*(pose.sections.len-1)];
        let capsule = bone::capsule(skeleton,model.bones[shaft]);
        let q = bone::closest(capsule,row.center);
        sweep(ends,[SweepPoint { row.center,row.radius },SweepPoint { q,2*row.radius }],16,true);
    }
    // Fine longitudinal fibres run from one tendon rim to the other.
    for uv,i in belly.uvs {
        let c: f32 = 0.80+0.20*trig::cos(75.39822*uv.x);
        assert(paint_vertex(belly,i,float4 { c,c,c,1 }));
    }
    let mat = finish(s,name,color,0,0.42);
    part(s,-1,name,add_mesh(s,belly),mat,float3_0);
    part(s,-1,str(name,"Tendons"),add_mesh(s,ends),tendon,float3_0);
}

fn weight(s: Scene&, take: lifting::Take, c: lifting::Controls, time: f32,
          biceps: const muscle::Sample&, triceps: const muscle::Sample&, gold: i32) {
    let m = take.motor;
    var info: u8[>..] = [];
    format(info,"{\"time_s\":",time,",\"load_kg\":",c.load,",\"strength_Nm\":",c.strength,
           ",\"impact_Nms\":",c.impact,",\"hit_time_s\":",c.hit_time,",\"inertia_kg_m2\":",m.inertia,
           ",\"target_rad\":",m.target,",\"angle_rad\":",m.angle,",\"velocity_rad_s\":",m.velocity,
           ",\"torque_Nm\":",m.torque,",\"gravity_Nm\":",m.gravity_torque,
           ",\"biceps\":",biceps.effort,",\"triceps\":",triceps.effort,
           ",\"biceps_radius_m\":",biceps.peak,",\"triceps_radius_m\":",triceps.peak,"}");
    let dark = finish(s,"Enamel",v(0.018,0.076,0.085),0.38,0.25);
    let glove = finish(s,"Glove",v(0.025,0.235,0.245));
    var grip = take.weight;
    grip.rotation = mul(grip.rotation,spin(v(1,0,0),-0.18));
    var bar = Mesh {};
    cylinder(bar,0.009,0.183,40,true);
    instance(s,add_mesh(s,bar),Transform {},gold);
    let root = add_node(s,-1,grip,"Weight",s.instances.len-1,info);
    let r = 0.03+0.022*sqrt(c.load);
    var plate = Mesh {};
    ring(plate,0.009,r,0.028,0.0045,56);
    let disc = add_mesh(s,plate);
    var lip = Mesh {};
    ring(lip,r-0.01,r-0.006,0.029,0.0014,48);
    let band = add_mesh(s,lip);
    var cap = Mesh {};
    ring(cap,0.009,0.017,0.037,0.002,40);
    let hub = add_mesh(s,cap);
    for side,i in [-1,1] {
        let p = v(0,side*0.069,0);
        part(s,root,str("Plate",i),disc,dark,p);
        part(s,root,str("Band",i),band,gold,p);
        part(s,root,str("Hub",i),hub,gold,p);
    }
    var palm = Mesh {};
    rounded_box(palm,v(0.063,0.068,0.037),0.016,6);
    part(s,root,"Grip",add_mesh(s,palm),glove,v(-0.022,0,0));
    var thumb = Mesh {};
    rounded_box(thumb,v(0.04,0.017,0.017),0.008,4);
    part(s,root,"Thumb",add_mesh(s,thumb),glove,v(-0.006,0.015,0.022),spin(v(0,0,1),-0.7));
    var finger = Mesh {};
    rounded_box(finger,v(0.037,0.015,0.033),0.007,5);
    let finger_id = add_mesh(s,finger);
    for i in 4 {
        part(s,root,str("Finger",i),finger_id,glove,v(0.008,(i-1.5)*0.016,0.004));
    }
}

// A fixed scale behind the hinge. The brass cursor marks the requested
// angle. The moving forearm shows how far the muscle actually gets.
fn scale(s: Scene&, pivot: float3, goal: f32, gold: i32) {
    let cyan = finish(s,"Graduations",v(0.37,0.64,0.58),0.21);
    let root = add_node(s,-1,at(pivot-v(0,0,0.031)),"Scale");
    var path: float3[>..] = [];
    for i in 41 {
        let q = spin(v(0,0,1),lifting::TILT+1.57079633*i/40.0);
        path.push(rotate(q,v(0.161,0,0)));
    }
    var arc = Mesh {};
    sweep(arc,path,0.0025,10,true);
    part(s,root,"Rail",add_mesh(s,arc),gold,float3_0);
    var pin = Mesh {};
    cylinder(pin,0.0045,0.081,18,true);
    let rod = add_mesh(s,pin);
    for p,i in [path[0],path[40]] {
        part(s,root,str("Pivot",i),rod,gold,p-v(0,0,0.039),spin(v(1,0,0),1.57079633));
    }
    var tick = Mesh {};
    rounded_box(tick,v(0.011,0.0024,0.0024),0.001,2);
    let small = add_mesh(s,tick);
    var line = Mesh {};
    rounded_box(line,v(0.02,0.003,0.003),0.001,2);
    let long = add_mesh(s,line);
    for i in 31 {
        let q = spin(v(0,0,1),lifting::TILT+1.57079633*i/30.0);
        let radius: f32 = if i%5 == 0 { 0.171 } else { 0.166 };
        part(s,root,str("Mark",i),if i%5 == 0 { long } else { small },cyan,rotate(q,v(radius,0,0)),q);
    }
    let cursor = spin(v(0,0,1),lifting::TILT+goal);
    part(s,root,"Needle",long,gold,rotate(cursor,v(0.174,0,0.003)),cursor);
    var pointer = Mesh {};
    uv_sphere(pointer,0.008,20,10);
    part(s,root,"Target",add_mesh(s,pointer),gold,rotate(cursor,v(0.188,0,0.003)));
}

fn mount(s: Scene&, position: float3, brass: i32) {
    let pose = Transform { translation:v(position.x,position.y,-0.071),rotation:spin(v(1,0,0),1.57079633) };
    let root = add_node(s,-1,pose,"Mount");
    let dark = finish(s,"Socket",v(0.016,0.07,0.084),0.26);
    var pin = Mesh {};
    cylinder(pin,0.019,0.079,48,true);
    part(s,root,"Spindle",add_mesh(s,pin),brass,float3_0);
    var base = Mesh {};
    ring(base,0.018,0.055,0.032,0.005,56);
    part(s,root,"Flange",add_mesh(s,base),dark,v(0,-0.024,0));
    var band = Mesh {};
    torus(band,0.048,0.002,48,10);
    part(s,root,"Inlay",add_mesh(s,band),brass,v(0,-0.007,0));
    var bolt = Mesh {};
    cylinder(bolt,0.0048,0.004,6,true);
    let id = add_mesh(s,bolt);
    for i in 4 {
        let q = spin(v(0,1,0),i*1.57079633);
        part(s,root,str("Bolt",i),id,brass,rotate(q,v(0.035,-0.007,0)));
    }
}

fn draw(s: Scene&, f: Frame) {
    let c = lifting::Controls { f.param("strength"),f.param("load"),f.param("impact"),f.param("hit_time") };
    var skeleton = rig::Skeleton {};
    var bones = bone::Model {};
    var biceps = muscle::Sample {};
    var triceps = muscle::Sample {};
    let t = clamp(f.time,0.0,4.0);
    let take = lifting::pose(skeleton,bones,biceps,triceps,t,c);
    let ivory = finish(s,"Ivory",v(0.86,0.68,0.42),0,0.42);
    let gold = finish(s,"Brass",v(0.94,0.51,0.13),0.72,0.25);
    for &b in bones.bones {
        var shape = Mesh {};
        assert(bone::surface(shape,b,28));
        let p = rig::place(skeleton,b.joint);
        part(s,-1,b.name,add_mesh(s,shape),ivory,p.translation,p.rotation);
    }
    mount(s,bone::frame(skeleton,bones.bones[0]).proximal,gold);
    if f.param("paths") > 0.5 {
        assert(muscle::inspect(s,biceps,0.002) && muscle::inspect(s,triceps,0.002));
    } else {
        let tendon = finish(s,"Tendon",v(0.86,0.83,0.71),0,0.31);
        tissue(s,biceps,skeleton,bones,"Biceps",v(0.78,0.076,0.035),tendon,false);
        tissue(s,triceps,skeleton,bones,"Triceps",v(0.43,0.031,0.027),tendon,true);
    }
    weight(s,take,c,t,biceps,triceps,gold);
    scale(s,skeleton.joints[take.ids.elbow].world.translation,take.motor.target,gold);

    var board = Mesh {};
    box(board,v(3,3,0.08));
    instance(s,add_mesh(s,board),at(v(0,0,-0.15)),Material { albedo:v(0.013,0.057,0.066),roughness:0.77 });
    let stage = v(0.26,0.429,0);
    let close = f.param("close");
    let focus = lerp(stage,v(0.141,0.4,0),close);
    let eye = focus+v(-0.32,0.62,1.08);
    s.camera = Camera { eye:eye,aim:focus,fov:25.5-15*close,focus:distance(eye,focus) };
    area_light(s,stage+v(-0.37,0.54,0.54),stage,v(0,1,0),0.47,0.52,v(6.6,6.1,5.7));
    area_light(s,stage+v(0.5,0.04,0.21),stage,v(0,1,0),0.22,0.4,v(1.7,2.1,2.5));
}

fn main() {
    film(Film { title:"Catch",frames:121,fps:30,grade:Grade { denoise:0.92,vignette:0.22 },
                params:[Param { "strength",3.2,0,8 },Param { "load",0.75,0,1.5 },
                        Param { "impact",-0.48,-0.8,0.8 },Param { "hit_time",2,0,4 },
                        Param { "paths",0,0,1 },Param { "close",0,0,1 }] },draw);
}
