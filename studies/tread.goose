namespace tread;
import shot from "../src";

fn sole(p: granular::Plan&) {
    // Rounded toe box, waist and heel. The lower rubber bars project
    // through the smooth outsole and leave grooves between them.
    p.pads.push(granular::Pad { float2 { 0,-0.064 },float2 { 0.056,0.076 },0.046,0.009 });
    p.pads.push(granular::Pad { float2 { 0,0.035 },float2 { 0.042,0.060 },0.025,0.019 });
    p.pads.push(granular::Pad { float2 { 0,0.092 },float2 { 0.045,0.048 },0.029,0.007 });
    for i in 5 {
        let x: f32 = if i == 0 { 0.043 } else { 0.053 };
        p.pads.push(granular::Pad { float2 { 0,-0.112+0.026*i },float2 { x,0.008 },0.005 });
    }
    for i in 3 {
        p.pads.push(granular::Pad { float2 { 0,0.065+0.026*i },float2 { 0.041,0.008 },0.005 });
    }
}

fn build(p: granular::Plan&, compact: bool, heap: bool, fine: bool = false) -> granular::Settings {
    let n: i64 = if fine { 121 } else { 81 };
    let h: f32 = 0.4/n;
    let start = -0.2+0.5*h;
    let grid = terrain::Grid { n,n,v(start,0,start),float2 { h,h },2.5 };
    let material = if compact { granular::snow() } else { granular::sand() };
    if heap {
        p.pours.push(granular::Pour { float2_0,0.018,0.001,0.05,0.8 });
    } else {
        sole(p);
        p.keys.push(granular::Key { 0,v(-0.015,0.19,-0.014),-0.18 });
        p.keys.push(granular::Key { 0.36,v(-0.004,0.065,-0.004),-0.09 });
        p.keys.push(granular::Key { 0.56,v(0,0.027,0),-0.06 });
        p.keys.push(granular::Key { 0.82,v(0,0.027,0),-0.06 });
        p.keys.push(granular::Key { 1.1,v(0,0.12,0),-0.06 });
        p.keys.push(granular::Key { 1.65,v(0.055,0.42,0.50),0.05 });
    }
    granular::Settings { grid:grid,material:material }
}

// Fit visible height against radial distance through the central
// 65 percent of the pile's relief, excluding the apex and the toe.
fn angle(s: const granular::State&, r: granular::Report) -> f64 {
    let g .= s.settings.grid;
    var sum: f64 = 0;
    var height: f64 = 0;
    var square: f64 = 0;
    var product: f64 = 0;
    var n: i64 = 0;
    for &cell,i in s.cells {
        let y = cell.depth-s.settings.depth;
        if y < 0.15*r.rise || y > 0.8*r.rise { continue; }
        let dx: f64 = terrain::coordinate(g.origin.x,g.spacing.x,i%g.columns);
        let dz: f64 = terrain::coordinate(g.origin.z,g.spacing.y,i/g.columns);
        let x = sqrt(dx*dx+dz*dz);
        sum += x;
        height += y;
        square += x*x;
        product += x*y;
        n++;
    }
    if n < 2 || square*n <= sum*sum { return 0; }
    let grade = (sum*height-product*n)/(square*n-sum*sum);
    trig::atan2(grade,1.0)*57.295779513
}
