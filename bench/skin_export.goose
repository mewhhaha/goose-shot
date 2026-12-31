// Isolate animation export from the cost of sculpting a detailed animal.
// Every vertex of the sphere uses four joints. A rigid box follows it
// in the mesh streams. See results/skin-export.md for the comparison.
import shot from "../src";

var surface = Mesh {};
var links: rig::Weights[>..] = [];

fn draw(s: Scene&, f: Frame) {
    var actor = rig::Skeleton {};
    for i in 4 {
        rig::joint(actor,(i-1) as i32,v(0,0.2,0));
        actor.joints[i].delta.rotation = spin(v(0.7,1,0.5),0.7*(i+1)*f.time);
        let joint .= actor.joints[i];
        let pose = rig::combine(joint.bind,joint.delta);
        let local = Transform { pose.translation,pose.rotation };
        assert(add_node(s,joint.parent,local,str("J",i)) == i);
    }
    if surface.positions.len == 0 {
        uv_sphere(surface,0.6,200,200);
        surface.colors.resize(surface.positions.len,float4_1);
        for p in surface.positions {
            let a = 0.3+p.x*0.2;
            links.push(rig::Weights { links:[
                rig::Influence { 0,a },rig::Influence { 1,0.1 },
                rig::Influence { 2,0.2 },rig::Influence { 3,0.7-a },
            ] });
        }
    }
    let material = add_material(s,Material {});
    let issue = rig::attach(s,actor,surface,links,material,"Coat");
    if issue != "" { fail(issue); }
    var solid = Mesh {};
    box(solid,v(0.2,0.3,0.4));
    instance(s,add_mesh(s,solid),Transform {},material);
}

fn main() {
    film(Film { title:"Dense",frames:73,fps:120 },draw);
}
