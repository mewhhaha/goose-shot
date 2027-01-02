// Fixed view for the two instances in tests/morph_export.goose's long-morph.glb.
import shot from "../src";

fn draw(s: Scene&, f: Frame) {
    s.camera = Camera { eye:v(4,2,5),aim:v(1.4,0.28,0),ortho_height:1.9 };
    point_light(s,v(3,5,4),v(105,100,95));
    s.environment = v(0.06,0.11,0.17);
}

fn main() {
    film(Film { title:"Last morph target",frames:25,fps:24 },draw);
}
