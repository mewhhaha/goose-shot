// Compare --filter-gloss with bilinear sampling as the camera slides.
import shot from "../../src";
import grooves from "../../studies";

fn draw(s: Scene&, f: Frame) {
    grooves::panel(s);
    grooves::move(s,f.number,f.param("close") > 0);
}

fn main() {
    film(Film { title:"Grooves",frames:17,fps:24,render:Render { width:192,height:108,spp:1 },
        params:[Param { "close",0,0,1 }] },draw);
}
