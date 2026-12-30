import shot from "../src";
import .paw_form;

fn display(s: Scene&, p: paw::Settings, offset: float3) {
    var m = cage::Model {};
    paw::build(m,p);
    var mesh = Mesh {};
    var map = cage::RenderMap {};
    assert(cage::triangulate(mesh,map,m) == "");
    let colors = [v(0.54,0.196,0.066),v(0.87,0.48,0.165),v(0.095,0.04,0.035)];
    for tint,slot in colors {
        var part = Mesh {};
        part.positions.append(mesh.positions);
        part.normals.append(mesh.normals);
        part.uvs.append(mesh.uvs);
        part.uvs1.append(mesh.uvs1);
        for f,i in mesh.faces { if map.materials[i] == slot { part.faces.push(f); } }
        let mat = Material { albedo: tint,roughness: if slot < 2 { 0.76 } else { 0.3 } };
        instance(s,add_mesh(s,part),at(offset),mat);
    }
}

fn main() {
    var s = Scene {};
    display(s,paw::Settings { 0.32,0.47 },v(-1.78,0,0));
    display(s,paw::Settings { 0.76,1.18 },v(1.78,0,0));
    var floor = Mesh {};
    plane(floor,42,42);
    instance(s,add_mesh(s,floor),at(v(0,-0.24,0)),Material { albedo: v(0.145,0.226,0.242),roughness: 0.84 });
    let target = v(0,0.12,0.03);
    s.camera = Camera { eye: v(2.5,6.7,9),aim: target,ortho_height: 3.65 };
    s.environment = v(0.26,0.33,0.36);
    area_light(s,v(-3,4.5,4),target,v(0,1,0),2.2,2.8,v(104,95,85));
    area_light(s,v(3.2,4.9,-1.7),target,v(0,1,0),2.2,2.5,v(51,72,97));
    area_light(s,v(3.1,2.8,3),target,v(0,1,0),3,3,v(31,35,39));
    let cfg = Render { width: 720,height: 344,spp: 16,bounces: 1,jobs: 2 };
    var color: float3[>..] = [];
    render(s,cfg,color);
    assert(save_frame("build/paw.png",cfg,Grade { denoise: 0.6 },color) == "");
}
