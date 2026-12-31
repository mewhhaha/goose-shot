import shot from "../../src";

// Expose both clocks in the exported translation. Only the half-frame
// between f0 and f1 changes geometry.
fn draw(s: Scene&, f: Frame) {
    var mesh = Mesh {};
    plane(mesh,if f.time == 0.25 { 2 } else { 1 },1);
    instance(s,add_mesh(s,mesh),at(v(f.time,f.number,0)),Material {});
}

fn main() {
    // Few selected keys, but a full 64-way export would overflow i64.
    film(Film { title:"Frame clocks",frames:1<<62,fps:2 },draw);
}
