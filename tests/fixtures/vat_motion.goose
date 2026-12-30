import shot from "../../src";

fn draw(s: Scene&, f: Frame) {
    var mesh = Mesh {};
    plane(mesh,1,1);
    for uv in mesh.uvs { mesh.uvs1.push(uv*0.5); }
    if f.number == 2 { swap(mesh.uvs[1],mesh.uvs[3]); }
    if f.number == 3 { swap(mesh.faces[0].x,mesh.faces[0].y); }
    if f.number == 4 { assert(add_mesh(s,mesh) == 0); }
    if f.time > 0.25 && f.time < 0.5 { mesh.uvs1[2].x += 0.25; }
    instance(s,add_mesh(s,mesh),at(v(f.time,0,0)),Material {});
}

fn main() {
    film(Film { title:"Moving plane",frames:5,fps:4 },draw);
}
