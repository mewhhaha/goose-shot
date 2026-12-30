// A 40 x 30 orange panel under a blue shutter. The last pose exits the frame.
import shot from "../../src";

fn panel(s: Scene&, name: const u8[:], label: const u8[:], color: float3, size: float3, center: float3) {
    var m = Mesh {};
    box(m,size);
    let finish = add_material(s,Material { emission: color });
    assert(name_material(s,finish,label) == "");
    instance(s,add_mesh(s,m),at(center),finish);
    add_node(s,-1,at(center),name,s.instances.len-1);
}

fn draw(s: Scene&, f: Frame) {
    let x = if f.number == 0 { 2.0 } else if f.number == 1 { 0.9 } else { 0.0 };
    panel(s,"Target","Orange",v(0.9,0.2,0.02),v(1.6,1.2,0.2),v(if f.number == 3 { 4 } else { 0 },0,0));
    panel(s,"Shutter","Blue",v(0.02,0.2,0.9),v(1.8,1.4,0.1),v(x,0,1));
    s.camera = Camera { eye:v(0,0,4),aim:float3_0,ortho_height:2 };
}

fn main() {
    // Depth reports one sample. Visibility must use all four matte samples.
    film(Film { title:"Blocked",frames:4,fps:24,render:Render { width:80,height:50,spp:4,pass:Pass.Depth } },draw);
}
