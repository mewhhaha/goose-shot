// Changing a link alters the IK solution and can make a target unreachable.
// It must not change a preset's clock, spinal movement or requested swing.
import shot from "../src";

fn same_profile(base: quad::Shape, fitted: quad::Shape, density: f32) {
    var a = rig::Skeleton {};
    var b = rig::Skeleton {};
    let ids,error = quad::build(a,base);
    let other,issue = quad::build(b,fitted);
    assert(error == "" && issue == "" && ids == other);
    let h = base.fore.height;
    let effort = gait::Effort { impact:0.6,hit_time:0 };
    let pose = gait::pose(b,ids,fitted,0.07,gait::walk(fitted));
    let hit = gait::absorb(b,ids,fitted,pose,0.07,effort);
    assert(hit.message == "" && hit.mass == density*h*h*h && hit.impulse > 0);
    assert(gait::walk(fitted) == gait::walk(base) && gait::trot(fitted) == gait::trot(base));
    for mode in 4 {
        let run = gait::gallop(base,mode == 3);
        assert(gait::gallop(fitted,mode == 3) == run);
        let m = if mode == 0 { gait::walk(base) } else { gait::trot(base) };
        let period = if mode < 2 { m.period } else { run.period };
        for key in 16 {
            let time = key*period/16;
            let x = if mode < 2 { gait::pose(a,ids,base,time,m) } else { gait::run(a,ids,base,time,run) };
            let y = if mode < 2 { gait::pose(b,ids,fitted,time,m) } else { gait::run(b,ids,fitted,time,run) };
            assert(x.message == "" && y.message == "");
            for j in 9 { assert(a.joints[j].world == b.joints[j].world); }
            for foot,i in x.feet {
                let actual = y.feet[i];
                assert(actual.planted == foot.planted && actual.ground == foot.ground);
                assert(actual.target == foot.target && actual.rotation == foot.rotation);
                let ratio = gait::swing_leg(base,i,foot).ratio;
                let leg = gait::swing_leg(fitted,i,actual);
                // A loaded paw keeps its slope, so its ratio follows the links.
                assert(foot.coupling != gait::AUTO_COUPLING || leg.ratio == ratio);
                assert(gait::hinges_match(b,ids.legs[i],leg,i < 2));
            }
        }
    }
}

fn main() {
    let cat = quad::cat();
    let dog = quad::dog();
    assert(cat.paw_profile == quad::PawProfile.Feline && dog.paw_profile == quad::PawProfile.Canine);
    for fraction in [0.18 as f32,0.19,0.20] {
        var long_cat = cat;
        var short_dog = dog;
        long_cat.fore.distal = fraction*cat.fore.height;
        short_dog.fore.distal = fraction*dog.fore.height;
        assert(quad::feline(long_cat) && !quad::feline(short_dog));
        same_profile(cat,long_cat,200);
        same_profile(dog,short_dog,120);

        // A pre-profile positional literal still infers the family. Exactly
        // 19% belongs to the canine side, and either choice can be overridden.
        var custom = quad::Shape { dog.length,dog.arch,short_dog.fore,dog.hind,
                                   dog.neck,dog.head,dog.tail,false,dog.origin };
        assert(custom.paw_profile == quad::PawProfile.Auto);
        let automatic = fraction < 0.19;
        assert(quad::feline(custom) == automatic);
        let expected = if automatic { quad::cat(dog.fore.height) } else { dog };
        assert(gait::walk(custom) == gait::walk(expected) && gait::gallop(custom) == gait::gallop(expected));
        custom.paw_profile = quad::PawProfile.Feline;
        assert(quad::feline(custom) && gait::trot(custom) == gait::trot(quad::cat(dog.fore.height)));
        custom.paw_profile = quad::PawProfile.Canine;
        assert(!quad::feline(custom) && gait::walk(custom) == gait::walk(dog));
    }
    var hoof = quad::horse();
    hoof.paw_profile = quad::PawProfile.Feline;
    assert(!quad::feline(hoof));
    same_profile(quad::horse(),hoof,160);
    let manual = gait::reaction(hoof,0,gait::Effort { mass:38 });
    assert(manual.message == "" && manual.mass == 38);
    print("paw profile checks passed");
}
