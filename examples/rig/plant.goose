// One metre-scale walk, two sets of leg proportions and fixed stance points.
import shot from "../../src";

fn legs(s: rig::Skeleton&, size: f32, thigh: f32) {
    let root = rig::joint(s,-1,v(0,0.88*size,0));
    for i in 2 {
        let hip = rig::joint(s,root,v((i-0.5)*0.32*size,0,0));
        let knee = rig::joint(s,hip,v(0,-thigh*size,0));
        rig::joint(s,knee,v(0,(thigh-0.96)*size,0));
    }
}

fn walk(s: rig::Skeleton&, t: f32) {
    s.joints[0].delta.translation = v(0,0,0.52*t);
    for i in 2 {
        let x: f32 = (i-0.5)*0.32;
        let phase = clamp(t*2+i-1,0.0,1.0);
        let z = 0.13-0.26*i+0.52*ease(phase,Ease.Smooth);
        let lift = 0.13*trig::sin(phase*3.14159265);
        let foot = (3+3*i) as i32;
        assert(rig::reach(s,foot,v(x,0.08+lift,z),v(x,0.3,1.4)));
        rig::orient(s,foot,floatq_identity);
    }
}

fn walker(scene: Scene&, source: const rig::Skeleton&, t: f32,
          x: f32, size: f32, thigh: f32, color: float3) {
    var actor = rig::Skeleton {};
    legs(actor,size,thigh);
    let names = ["pelvis","hip.L","knee.L","foot.L","hip.R","knee.R","foot.R"];
    var map = retarget::Mapping {};
    let settings = retarget::Settings { root_scale:size };
    assert(retarget::build(map,source,names,actor,names,[],settings).message.len == 0);
    assert(retarget::apply(actor,source,map).len == 0);
    let place = rig::Pose { translation:v(x,0,0) };
    let paint = Material { albedo:color,roughness:0.31 };
    let dark = Material { albedo:v(0.026,0.037,0.042),roughness:0.27 };
    let ivory = Material { albedo:v(0.83,0.79,0.64),roughness:0.22 };
    let center = place.translation+actor.joints[0].world.translation;
    var casing = Mesh {};
    rounded_box(casing,v(0.56,0.335,0.37)*size,0.105*size,6);
    instance(scene,add_mesh(scene,casing),at(center+v(0,0.142,0)*size),paint);
    var face = Mesh {};
    rounded_box(face,v(0.39,0.116,0.065)*size,0.029*size,5);
    instance(scene,add_mesh(scene,face),at(center+v(0,0.16,0.17)*size),dark);
    var cap = Mesh {};
    uv_sphere(cap,0.077*size,24,12);
    let ball = add_mesh(scene,cap);
    var boot = Mesh {};
    rounded_box(boot,v(0.202,0.16,0.32)*size,0.058*size,4);
    let shoe = add_mesh(scene,boot);
    let root = add_node(scene,-1,Transform {},if x < 0 { "Amber" } else { "Teal" });
    for i in 2 {
        let side: f32 = (i-0.5)*0.32*size;
        let foot = (3+3*i) as i32;
        let anchor = v(x+side,0.08*size,(0.13+i*0.26)*size);
        let contact = retarget::Contact { foot,i*0.5,(i+1)*0.5,anchor,v(x+side,0.3,1.4),0.125 };
        let report = retarget::plant(actor,contact,t,place,0.01);
        if t >= contact.start && t < contact.end {
            assert(report.status == retarget::Status.Planted && report.residual <= 0.01);
        }
        let eye = Transform { translation:center+v(side*0.52,0.16*size,0.2*size),scale:v(0.35,0.35,0.15) };
        instance(scene,ball,eye,ivory);
        for id in [foot-1,foot] {
            let from = actor.joints[id-1].world.translation;
            let to = actor.joints[id].world.translation;
            let rot = rig::swing(v(0,1,0),normalize(to-from),v(1,0,0));
            let p = place.translation+(from+to)*0.5;
            var rod = Mesh {};
            cylinder(rod,0.059*size,length(actor.joints[id].bind.translation),24,true);
            instance(scene,add_mesh(scene,rod),Transform { translation:p,rotation:rot },ivory);
            instance(scene,ball,at(place.translation+from),dark);
        }
        let sole = place.translation+actor.joints[foot].world.translation;
        let boot_pose = at(sole+v(0,0,0.04*size));
        instance(scene,shoe,boot_pose,paint);
        add_node(scene,root,boot_pose,names[foot],scene.instances.len-1);
    }
}

fn draw(s: Scene&, f: Frame) {
    var source = rig::Skeleton {};
    legs(source,1,0.48);
    walk(source,f.time);
    walker(s,source,f.time,-0.5,0.78,0.41,v(0.96,0.245,0.024));
    walker(s,source,f.time,0.5,1.24,0.55,v(0.016,0.29,0.4));
    var wall = Mesh {};
    cyclorama(wall,12,6,-3,1.4,6);
    instance(s,add_mesh(s,wall),Transform {},Material { albedo:v(0.32,0.29,0.23) });
    let focus = v(0.03,0.73,0.25);
    let eye = v(-1.85,1.38,4.2);
    s.camera = Camera { eye:eye,aim:focus,fov:28,focus:distance(eye,focus) };
    area_light(s,v(-2,3,2),focus,v(0,1,0),2,2,v(58,54,49));
    area_light(s,v(2,2,-1),focus,v(0,1,0),1.8,1.8,v(23,29,33));
}

fn main() {
    film(Film { title:"Foot contacts",frames:31,fps:30 },draw);
}
