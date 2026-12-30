import shot from "../../src";
import ply from "../../readers";

fn draw(s: Scene&, frame: Frame) {
    var fallback = Mesh {};
    box(fallback,float3_1);
    instance(s,add_mesh(s,fallback),Transform {},Material {});
    s.camera = Camera { eye: v(0,0.5,4),aim:v(0,0.5,0) };
    directional(s,v(-0.2,-0.5,-1),0,rgb(3.2));
}

fn main() {
    film(Film { title:"PLY preview",frames:4 },ply::readers,draw,ply::read);
}
