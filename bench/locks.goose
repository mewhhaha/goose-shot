import shot from "../src";
import locks from "../studies";
import os;

fn check(n: i64) {
    var s = groom::State {};
    var d = groom::Driver {};
    var m = groom::Motion {};
    locks::build(s,d,m,n);
    var peak = groom::Report {};
    var last_fast = locks::STOP-1;
    var time: f64 = 0;
    for i in locks::LAST+1 {
        let start = clock_ns();
        let r = groom::seek(s,d,m,i*1.0/locks::HZ);
        time += (clock_ns()-start)*1e-6;
        assert(r.status == groom::Status.Ok && !r.truncated);
        peak.drift = max(peak.drift,r.drift);
        peak.stretch = max(peak.stretch,r.stretch);
        peak.penetration = max(peak.penetration,r.penetration);
        peak.contacts = max(peak.contacts,r.contacts);
        peak.checked = max(peak.checked,r.checked);
        peak.speed = max(peak.speed,r.speed);
        if r.speed > 0.03 { last_fast = max(last_fast,i); }
    }
    let settle: f32 = if last_fast == locks::LAST { -1.0 } else { (last_fast+1-locks::STOP)*1.0/locks::HZ };
    print(n," guides  ms/tick ",time/(locks::LAST+1),"  bytes ",groom::bytes(s,d,m),
        "  max pairs ",peak.checked,"  max pushes ",peak.contacts,"  drift mm ",peak.drift*1000,
        "  stretch ",peak.stretch,"  depth mm ",peak.penetration*1000,
        "  speed m/s ",peak.speed,"  settle s ",settle);
}

fn main() {
    check(24);
    check(48);
    check(96);
}
