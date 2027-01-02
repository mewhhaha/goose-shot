// The same three translucent inks, rendered as opaque, cutout and blend.
import shot from "../src";

fn draw(s: Scene&, f: Frame) {
    s.camera = Camera { eye:v(0,0,3),aim:float3_0,ortho_height:2.2 };
    s.environment = v(0.026,0.038,0.066);
    var disc = Mesh {};
    mesh_vertex(disc,float3_0,v(0,0,1),float2_0);
    for p in mesh_circle(96) { mesh_vertex(disc,v(p.x,p.y,0)*0.63,v(0,0,1),p); }
    for i in 96 { mesh_face(disc,0,i+1,i+2); }
    for i in 1..disc.positions.len {
        assert(paint_vertex(disc,i,float4 { 1,1,1,0.1 }));
    }
    let id = add_mesh(s,disc);
    let colors = [v(0.05,0.8,0.86),v(0.98,0.16,0.12),v(1,0.7,0.04)];
    for p,i in [v(-0.355,-0.21,0),v(0.355,-0.21,0.1),v(0,0.38,0.2)] {
        instance(s,id,at(p),Material { albedo:float3_0,emission:colors[i],
            alpha_mask:f.number == 1,alpha_blend:f.number == 2 });
    }
}
fn main() {
    film(Film { title:"Translucent ink",frames:3,fps:1 },draw);
}
