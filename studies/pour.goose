namespace pour;
import shot from "../src";

fn build(p: liquid::Plan&, fine: bool, viscosity: f32) -> liquid::Settings {
    let h: f32 = if fine { 0.0075 } else { 0.01 };
    let n: i64 = if fine { 4 } else { 3 };
    let count: i64 = if fine { 1024 } else { 432 };
    let c = liquid::Settings { spacing:h,viscosity:viscosity };
    p.inlets.push(liquid::Inlet { 0.05,0.8,v(-0.08,0.206,0),v(0,-0.6,0),n,n,count });
    for i in 25 {
        let t: f32 = i/24.0;
        let amount = ease(t,Ease.Smooth);
        let pose = rig::Pose { v(-0.08,0.108,0),spin(v(0,0,1),-1.68*amount) };
        p.keys.push(liquid::Key { 1.6+0.6*t,pose });
    }
    c
}
