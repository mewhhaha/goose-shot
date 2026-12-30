import shot from "../src";
import swatch from "../studies";
import os;

fn strips(cuts: i64) {
    var percent: f32[3] = [0;3];
    var mm: f32[3] = [0;3];
    let w = garment::woven();
    for dir,i in [v(0,1,0),v(1,0,0),v(1,1,0)] {
        percent[i] = 100*swatch::measure(cuts,false,dir,w);
        mm[i] = 1000*swatch::measure(cuts,true,dir,w);
    }
    assert(percent[0] < percent[1] && percent[1] < percent[2]);
    assert(mm[0] < mm[1] && mm[1] < mm[2]);
    print(4*cuts,"x",cuts," ",cuts*960," Hz / elongation % ",percent[0]," ",percent[1]," ",percent[2],
          " / sag mm ",mm[0]," ",mm[1]," ",mm[2]);
}

fn arm(fabric: garment::Weave) {
    var m = garment::Motion {};
    var s = garment::State {};
    var d = garment::Driver {};
    var pattern = garment::Pattern {};
    swatch::dress(s,d,m,pattern,fabric);
    var rig0 = rig::Skeleton {};
    var peak: f32 = 0;
    var intrude: f32 = 0;
    var speed: f32 = 0;
    var shear: f64 = 0;
    let start = clock_ns();
    for frame in 61 {
        let q = garment::seek(s,d,m,frame/30.0);
        assert(q.status == garment::Status.Ok && q.tracking < 1e-6);
        assert(garment::pose(rig0,m,frame/30.0));
        let z,ok = garment::intrusion(s,d,rig0);
        assert(ok);
        intrude = max(intrude,z);
        peak = max(peak,q.max_stretch);
        for i in s.threads.len {
            let e,valid = garment::strain(s,i);
            assert(valid);
            shear += e.shear*e.shear;
        }
        if frame > 45 { for &p in s.particles { speed = max(speed,length(p.velocity)); } }
    }
    assert(intrude < 0.0001 && peak < 0.25);
    print("density ",fabric.density," mass ",s.mass," peak edge strain ",peak,
          " RMS shear ",sqrt(shear/(61*s.threads.len))," body intrusion ",intrude,
          " speed after stop ",speed," m/s / ms ",(clock_ns()-start)*1e-6);
}

fn main() {
    strips(2);
    strips(4);
    for w in [garment::woven(),garment::denim(),garment::knit()] { arm(w); }
}
