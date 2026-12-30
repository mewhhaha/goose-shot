// A storm lantern with a shared upright mesh and emissive amber globe.
import shot from "../../src";
import headland from "../../library";

fn draw(s: Scene&, f: Frame) {
    let p = headland::Lantern { seed:f.param("seed") as u32,posts:f.param("posts") as i64,globe:f.param("globe") };
    assert(headland::lantern(s,"Lantern",Transform {},p) >= 0);
    headland::turntable(s,f,0.39+0.5*p.globe,1.15+p.globe,1.04);
}

fn main() {
    film(Film { title:"Headland lantern",frames:48,fps:24,render:Render { width:400,height:400,spp:4 },
        params:[Param { "seed",59,0,65535 },Param { "posts",5,4,8 },Param { "globe",0.62,0.45,0.9 }] },draw);
}
