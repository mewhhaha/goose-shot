// Run from the checkout root so the checked-in Blender GLB is accessible.
import shot from "../../src";
import breakwater from "../../studies";

var ocean = water::State {};
var mist = water::Whitewater {};

fn draw(s: Scene&, f: Frame) {
    breakwater::draw(s,ocean,mist,f.time,floor(f.param("seed")) as u64,f.param("spray") > 0.5);
}

fn main() {
    film(Film { title:"Breakwater",frames:breakwater::FRAMES,fps:breakwater::FPS,
        params:[Param { "seed",breakwater::SEED,1,65535 },Param { "spray",1,0,1 }],
        render:Render { width:512,height:288,spp:8,jobs:2 },
        grade:Grade { denoise:0.56 } },draw);
}
