import shot from "../src";

fn test_curves() {
    let keys = [Key<f32> { time: 0, value: 1, curve: Ease.Hold },
                Key<f32> { time: 1, value: 4, curve: Ease.Linear },
                Key<f32> { time: 2, value: 2 }];
    assert(track(-1.0,keys) == 1 && track(0.99,keys) == 1 && track(1.0,keys) == 4);
    assert(track(1.25,keys) == 3.5 && track(2.5,keys) == 2);
    let vs = [Key<float3> { time: 2, value: v(0,1,2) }, Key<float3> { time: 6, value: v(4,3,2) }];
    assert(track(4.0,vs) == v(2,2,2));
    assert(blend(at(v(2,0,0)),at(v(4,0,2)),0.5).translation == v(3,0,1));
    for i in 101 {
        let t: f32 = i;
        let x = t * 0.01;
        assert(abs(bezier(x,0.0,0.0,1.0,1.0)-x) < 0.000002);
        assert(abs(bezier(x,0.2,0.1,0.8,0.9) + bezier(1.0-x,0.2,0.1,0.8,0.9) - 1.0) < 0.000002);
    }
    let params = [Param { "radius",1.3,1,3 }];
    let f = Frame { 10,0.5,20,21, params };
    assert(f.param("radius") == 1.3 && progress(f) == 0.5);
    assert(ramp(1.0,0.0,0.0) == 1.0 && ramp(0.9,1.0,1.0) == 0.0);
}

fn test_trig() {
    for i in -300..301 {
        let x: f32 = i;
        let a = x*0.328162;
        let c = trig::cos(a);
        let s = trig::sin(a);
        assert(abs(c*c+s*s-1.0) < 0.000001);
        let theta = trig::atan2(s,c);
        assert(abs(trig::cos(theta)-c) < 0.000001 && abs(trig::sin(theta)-s) < 0.000001);
        assert(abs(trig::log2(trig::exp2(x*0.25)) - x*0.25) < 0.00001);
    }
    assert(abs(trig::pow(0.5,2.4) - 0.18946457) < 0.000001);
}

fn test_camera() {
    let cam = photograph(v(-2,3,6),v(0,0,0),4,0.024,0.05,1.4);
    let pin = view(cam,201,101);
    let focus = pin.eye + camera_ray(pin,73,29)*cam.focus;
    for i in 17 {
        let lens = lens_sample(i,17,93);
        assert(length_sq(lens) <= 1.0);
        let moved = view(cam,201,101,float2 { 0.5,0.5 },lens);
        let pos = project(moved,focus);
        assert(distance(pos,v(73,29,4)) < 0.0001);
        assert(distance(moved.eye + camera_ray(moved,73,29)*cam.focus,focus) < 0.00001);
    }
    let c = orbit(v(1,2,3),4,0,0,45);
    assert(c.eye == v(1,2,7));
    for count in [1,4,7,33] {
        for i in count {
            let p = pixel_sample(i,count,71);
            assert(p.x >= 0.0 && p.x < 1.0 && p.y >= 0.0 && p.y < 1.0);
        }
    }
}

fn test_balanced_lens() {
    for k in 128 {
        let seed = k as u32;
        var center = float2_0;
        var second = float3_0;
        for i in 4 {
            let p = lens_sample(i,4,seed,true);
            assert(abs(length_sq(p)-0.5) < 0.000002);
            center += p;
            second += v(p.x*p.x,p.y*p.y,p.x*p.y);
        }
        assert(center == float2_0);
        assert(distance(second,v(1,1,0)) < 0.000002);
        for i in 5 { assert(lens_sample(i,5,seed,true) == lens_sample(i,5,seed)); }
    }
}

fn main() {
    let pw, ph = draft_size(1080,1920);
    assert(pw == 180 && ph == 320);
    let sw, sh = draft_size(201,151);
    assert(sw == 201 && sh == 151);
    let tw, th = draft_size(32768,1);
    assert(tw == 320 && th == 1);
    test_curves();
    test_trig();
    test_camera();
    test_balanced_lens();
    // The inner half of the aperture should see half the light samples
    // from the left side of a panel, even with a fixed pixel seed.
    for key in [0,1,191,326] {
        var quadrant = 0;
        for i in 4096 {
            let lens = lens_sample(i,4096,191);
            let emitter = panel_sample(i,4096,key as u32);
            if length_sq(lens) < 0.5 && emitter.x < 0.0 { quadrant += 1; }
        }
        assert(abs(quadrant-1024) < 12);
    }
    print("animation tests passed");
}
