// A radial succulent. Spread changes the horizontal reach of every leaf.
import shot from "../../src";
import headland from "../../library";

fn draw(s: Scene&, f: Frame) {
    let p = headland::Rosette { seed:f.param("seed") as u32,leaves:f.param("leaves") as i64,spread:f.param("spread") };
    assert(headland::rosette(s,"Rosette",Transform {},p) >= 0);
    headland::turntable(s,f,0.435,max(1.28,1.82*p.spread),4.12);
}

fn main() {
    film(Film { title:"Headland rosette",frames:48,fps:24,render:Render { width:400,height:400,spp:4 },
        params:[Param { "seed",17,0,65535 },Param { "leaves",30,12,32 },Param { "spread",1,0.65,1.4 }] },draw);
}
