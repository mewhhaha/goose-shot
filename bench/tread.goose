import shot from "../src";
import tread from "../studies";
import os;

fn case0(snow: bool, heap: bool, fine: bool) {
    var p = granular::Plan {};
    let c = tread::build(p,snow,heap,fine);
    var s = granular::State {};
    var worst: f64 = 0;
    var elapsed: f64 = 0;
    var r = granular::Report {};
    for tick in c.hz*6+1 {
        let start = clock_ns();
        r = granular::solve(s,p,c,tick*1.0/c.hz);
        elapsed += (clock_ns()-start)*1e-6;
        assert(r.status == granular::Status.Ok);
        worst = max(worst,r.error);
    }
    print("snow ",snow,"  heap ",heap,"  grid ",c.grid.columns,"  ms ",elapsed,"  steps ",r.steps,
          "  bytes ",s.layout.bytes,"  mass kg ",r.mass,"  error kg ",worst,"  flow mL ",r.flow*1e6,
          "  depth mm ",r.depth*1000,"  rim mm ",r.rise*1000,"  void mL ",r.packed*1e6,
          "  deficit mL ",r.deficit*1e6,"  raised mL ",r.raised*1e6,"  slope deg ",if heap { tread::angle(s,r) } else { 0.0 });
}

fn main() {
    for fine in [false,true] {
        for heap in [true,false] { for snow in [false,true] { case0(snow,heap,fine); } }
    }
}
