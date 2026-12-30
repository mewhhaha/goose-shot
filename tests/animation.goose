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

fn test_composition() {
    let c = Camera { eye: v(0,0,3), aim: float3_0, focus: 3, aperture: 0.13 };
    for z in [0.05,0.001,0.000002,0.0000001,0.0] {
        let crane = Camera { eye: v(0,1,z as! f32), aim: float3_0, fov: 90 };
        let cam = view(crane,101,101);
        assert(cam.right.x > 0.99999);
        let corner = project(cam,v(0.25,0,-0.25));
        assert(corner.x > 62 && corner.y < 38);
        let truck = move_camera(crane,CameraMove { truck: 0.25 });
        assert(truck.eye.x > 0.24999 && truck.aim.x > 0.24999);
    }
    let move = CameraMove { truck: 1, pedestal: 2, dolly: 0.5, pan_deg: 90, roll_deg: 90 };
    let turned = move_camera(c,move);
    let cam = view(turned,10,10);
    assert(turned.eye == v(1,2,2.5) && distance(turned.aim,v(4,2,2.5)) < 0.00001);
    assert(distance(cam.right,v(0,-1,0)) < 0.00001 && distance(cam.up,v(0,0,1)) < 0.00001);
    let upward = move_camera(c,CameraMove { tilt_deg: 90 });
    assert(distance(upward.aim,v(0,3,3)) < 0.00001);

    // Both even and odd dimensions, portrait, landscape, off-frame
    // targets and banked shots. Lens samples meet at the focus plane.
    for i in 512 {
        let angle: f32 = i;
        let original = move_camera(c,CameraMove { roll_deg: angle, pan_deg: angle*0.5, tilt_deg: angle*0.3 });
        let width = if i%2 == 0 { 1920 } else { 183 };
        let height = if i%2 == 0 { 1080 } else { 257 };
        let before = view(original,width,height);
        let point = original.aim + before.right*trig::sin(angle) + before.up*trig::cos(angle);
        let x = 0.5 + 0.6*trig::cos(angle*0.15);
        let y = 0.5 + 0.5*trig::sin(angle*0.3);
        var rig = original;
        assert(pin_subject(rig,point,width,height,x,y));
        assert(rig.focus == c.focus && rig.aperture == c.aperture && rig.fov == c.fov && rig.up == original.up);
        let after = view(rig,width,height,float2 { 0.5,0.5 },lens_sample(i,512,191));
        assert(distance(after.forward,before.forward) < 0.000001 && distance(after.right,before.right) < 0.000001);
        let q = project(after,point);
        assert(abs((q.x+0.5)/width-x) < 0.000002 && abs((q.y+0.5)/height-y) < 0.000002);
        assert(abs(q.z-original.focus) < 0.00001);
    }
    var unchanged = c;
    for p in [c.eye,v(1,1,2.9999),v(0,0,4),v(1.0e30,0,0),v(NAN,0,1)] {
        assert(!pin_subject(unchanged,p,720,480,0.3,0.5) && unchanged == c);
    }
    assert(!pin_subject(unchanged,float3_0,0,480,0.3,0.5));
    assert(!pin_subject(unchanged,float3_0,720,480,NAN,0.5));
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
    test_composition();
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
