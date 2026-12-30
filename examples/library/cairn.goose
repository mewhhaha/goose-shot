// Stack a trail marker. The camera moves around a static, exportable prop.
import shot from "../../src";
import headland from "../../library";

fn draw(s: Scene&, f: Frame) {
    let p = headland::Cairn { seed:f.param("seed") as u32,stones:f.param("stones") as i64,width:f.param("width") };
    assert(headland::cairn(s,"Cairn",Transform {},p) >= 0);
    headland::turntable(s,f,0.102*p.stones,max(1.62*p.width,0.32*p.stones));
}

fn main() {
    film(Film { title:"Headland cairn",frames:48,fps:24,render:Render { width:400,height:400,spp:4 },
        params:[Param { "seed",31,0,65535 },Param { "stones",5,3,6 },Param { "width",1,0.75,1.25 }] },draw);
}
