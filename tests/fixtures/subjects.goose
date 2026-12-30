// Pin changes instance slot while its parent and path stay fixed.
import shot from "../../src";

fn draw(s: Scene&, f: Frame) {
    var part = Mesh {};
    sphere(part,0.18,1);
    let mesh = add_mesh(s,part);
    let mat = add_material(s,Material { albedo: v(0.9,0.6,0.2) });
    assert(name_material(s,mat,"Brass") == "");
    if f.number > 0 {
        instance(s,mesh,Transform {},mat);
        add_node(s,-1,at(v(0,-0.5,0)),"Extra",0);
    }
    let root_a = add_node(s,-1,Transform {},"A/B~");
    instance(s,mesh,Transform {},mat);
    let center = if f.number == 0 { v(-0.5,0,0) } else { v(0.5,0,0) };
    add_node(s,root_a,at(center),"Pin",s.instances.len-1);
    let root_b = add_node(s,-1,Transform {},"Other");
    instance(s,mesh,Transform {},mat);
    add_node(s,root_b,at(v(0,0.5,0)),"Pin",s.instances.len-1);
    instance(s,mesh,Transform {},Material { camera_visible: false });
    add_node(s,root_b,Transform {},"--Flag",s.instances.len-1);
    s.camera = Camera { eye: v(0,0,4), aim: float3_0, fov: 40 };
}

fn main() {
    film(Film { title:"Subjects",frames:2,fps:24 },draw);
}
