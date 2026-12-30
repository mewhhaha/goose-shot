import shot from "../../src";
import os;

fn draw(s: Scene&, f: Frame) {
    var m = Mesh {};
    panel(m);
    instance(s,add_mesh(s,m),Transform {},Material { emission:rgb(0.1) });
    s.camera = Camera { eye:v(0,0,2),aim:float3_0,ortho_height:0.7 };
    let mode = f.param("mode");
    if mode == 1 || (mode == 4 && f.time > 0.35) { s.screen_passes.push(screen::Stage { "missing" }); return; }
    if mode == 2 { s.screen_passes.push(screen::Stage { "clock",[screen::toggle("gain",true)] }); return; }
    if mode == 3 { s.screen_passes.push(screen::Stage { "unhandled" }); return; }
    var raw: u8[>..] = [];
    let gain: f32 = if read_file("build/probe-gain.bin",raw) && raw.len == 1 { raw[0] } else { 1 };
    s.screen_passes.push(screen::Stage { "clock",[screen::scalar("gain",gain)] });
}

fn shade(p: const screen::Pixel&, e: const screen::Effect&) -> float3,bool {
    if e.name != "clock" { return float3_0,false; }
    let u: f32 = (p.x+0.5)/p.width;
    let v0: f32 = (p.y+0.5)/p.height;
    return v(u,v0,p.seconds*e.inputs[0].value.x),true;
}

fn main() {
    let effects = [screen::Effect { "clock",[screen::scalar("gain",1)] },screen::Effect { "unhandled" }];
    film_with_passes(Film { title:"Probe",frames:12,fps:10,render:Render { width:32,height:18,spp:1 },
                            params:[Param { "mode",0,0,4 }] },effects,draw,shade);
}
