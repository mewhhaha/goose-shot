namespace grooves;
import shot from "../src";

fn panel(s: Scene&) {
    var mask: float3[>..] = [];
    var ridges: float3[>..] = [];
    for j in 128 {
        for i in 1024 {
            let sign: f32 = if i%2 == 0 { -1 } else { 1 };
            mask.push(v(1,0.77+sign*0.087,1));
            ridges.push(v(0.5+sign*0.057,0.5,0.997));
        }
    }
    let n,e = texture_linear(s,1024,128,ridges);
    let data,t = texture_linear(s,1024,128,mask);
    assert(e == "" && t == "");
    var plate = Mesh {};
    rectangle(plate,float3_0,v(3,0,0),v(0,1.67,0));
    let m = Material { albedo:v(0.926,0.43,0.177),roughness:0.54,metallic:0.95,
        normal_texture:n,metallic_roughness_texture:data };
    instance(s,add_mesh(s,plate),Transform {},m);
    point_light(s,v(-0.15,0.068,1.11),v(0.38,0.41,0.44));
    s.environment = v(0.029,0.044,0.071);
}

fn move(s: Scene&, i: i64, close: bool) {
    // Every step crosses 0.39 source texels. Keep the point source and
    // surface fixed, revealing changes due to the projected footprint.
    let x: f32 = (i-8)*0.39*3/1024;
    s.camera = Camera { eye:v(x,0,2.4),aim:v(x,0,0),
        ortho_height:if close { 0.063 } else { 1.53 } };
}
