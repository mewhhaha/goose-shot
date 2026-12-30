import shot from "../src";
import pour from "../studies";
import os;

fn trial(fine: bool, viscosity: f32) {
    var p = liquid::Plan {};
    let c = pour::build(p,fine,viscosity);
    var s = liquid::State {};
    var elapsed: f64 = 0;
    var error: f64 = 0;
    var peak: i64 = 0;
    var final = liquid::Report {};
    print("Cordial  mm ",1000*c.spacing,"  viscosity ",viscosity,"  Hz ",c.hz);
    for tick in 697 {
        let start = clock_ns();
        let r = liquid::solve(s,p,c,tick*1.0/c.hz);
        elapsed += (clock_ns()-start)*1e-6;
        assert(r.status == liquid::Status.Ok && r.tick == tick);
        error = max(error,r.error);
        peak = max(peak,liquid::bytes(s));
        if tick == 192 || tick == 384 || tick == 528 || tick == 696 {
            print("  s ",tick*1.0/c.hz,"  RMS m/s ",r.rms,"  in mL ",r.inflow*1e6,
                  "  retained ",r.retained*1e6,"  airborne ",r.airborne*1e6,
                  "  spilled ",r.spilled*1e6,"  escaped ",r.escaped*1e6);
        }
        final = r;
    }
    print("  solver ms ",elapsed,"  peak bytes ",peak,"  budget ",s.grid.bytes,
          "  pairs ",final.peak_pairs,"  steps ",final.steps,"  depth mm ",
          1000*final.penetration,"  max error mL ",error*1e6);
}

fn main() {
    trial(false,0.000001);
    trial(true,0.000001);
    trial(false,0.004);
    trial(true,0.004);
}
