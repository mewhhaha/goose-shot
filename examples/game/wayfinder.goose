// Export both team finishes and a shared baked emblem as one GLB.
// --variant Ember swaps paint. --set glow=1 previews a live Tide rim.
import shot from "../../src";
import wayfinder from "../../studies";

var shield = Scene {};

fn draw(s: Scene&, f: Frame) {
    if shield.meshes.len == 0 { wayfinder::forge(shield); }
    assert(apply_model(s,shield) == "");
    wayfinder::lamps(s,f.time);
    s.nodes[0].local.rotation = spin(v(0,1,0),f.param("turn"));
    if f.param("glow") > 0 {
        wayfinder::glow(s,v(0.17,1.28,1.74)*f.param("glow"));
    }
}

fn main() {
    film(Film { title: "Wayfinder",frames: 25,fps: 24,
        params: [Param { "glow",0,0,2 },Param { "turn",0,-3.15,3.15 }],
        render: Render { width: 432,height: 432,spp: 4,jobs: 2 } },draw);
}
