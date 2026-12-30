import shot from "../src";

fn pixel(s: const Scene&, spp: i64, bounces: i64) -> float3 {
    var out: float3[>..] = [];
    render(s,Render { width: 1, height: 1, spp: spp, bounces: bounces },out);
    out[0]
}

fn direct_and_gloss() {
    var s = Scene {};
    var wall = Mesh {};
    panel(wall);
    s.camera = Camera { eye: v(0,0,0.2), aim: float3_0, fov: 0.02 };
    s.environment = float3_0;
    let id = add_mesh(s,wall);
    let matte = Material { albedo: float3_1, ior: 1 };
    instance(s,id,Transform {},matte);

    // Tilt the incident beam by arccos(0.8). Doubling the vector length
    // and translating the receiver must leave its irradiance unchanged.
    let color = v(1.0,0.8,0.4);
    directional(s,v(3,0,-4),0,color*3.14159265);
    assert(validate(s) == "");
    assert(distance(pixel(s,1,1),color*0.8) < 1.0e-5);
    s.suns[0].direction *= 2.0;
    s.instances[0].transform = at(v(0,0,-22.0));
    assert(distance(pixel(s,1,1),color*0.8) < 1.0e-5);
    s.suns[0].direction *= -1.0;
    assert(pixel(s,1,1) == float3_0);
    s.instances[0].transform = Transform {};
    s.suns[0].direction = v(0,0,-1);
    // Integrate over disks with different angular extents. A normal
    // Lambertian receiver gives irradiance/pi for every disk radius.
    for angle in [0.266,15.0,40.0,90.0] {
        s.suns[0].radius_deg = angle as f32;
        assert(distance(pixel(s,2048,1),color) < 0.001);
        assert(distance(pixel(s,8192,2),color) < 0.015);
    }
    // A mirror sees radiance E/(pi*sin(radius)^2), four times the
    // diffuse value at 30 degrees. Test both MIS paths.
    s.materials[0] = Material { metallic: 1, albedo: float3_1, roughness: 0.04 };
    s.suns[0].radius_deg = 30;
    for b in [1,2] { assert(distance(pixel(s,512,b),color*4.0) < 0.12); }
    // A blocker behind the camera hides the source from both estimators.
    instance(s,id,at(v(0,0,0.4)),matte);
    for b in [1,2] { assert(pixel(s,128,b) == float3_0); }
    s.materials[0] = matte;
    // The blocker now hides half the light disk.
    s.instances[1].transform = at(v(0.5,0,0.4));
    assert(distance(pixel(s,2048,1),color*0.5) < 0.005);
}

fn mixed_lights() {
    var s = Scene {};
    var wall = Mesh {};
    panel(wall);
    s.camera = Camera { eye: v(0,0,2), aim: float3_0 };
    s.environment = float3_0;
    instance(s,add_mesh(s,wall),Transform {},Material { albedo: float3_1, ior: 1 });
    directional(s,v(0,0,-1),0,v(3.14159265,0,0));
    directional(s,v(0,0,-1),0,v(0,3.14159265,0));
    point_light(s,v(0,0,1),v(0,0,3.14159265));
    assert(distance(pixel(s,1,1),float3_1) < 0.00001);
    s.suns[0].radius_deg = 2;
    var a: float3[>..] = [];
    var b: float3[>..] = [];
    var cfg = Render { width: 73, height: 51, spp: 4, bounces: 2 };
    render(s,cfg,a);
    cfg.jobs = 4;
    render(s,cfg,b);
    assert(a == b);
    s.suns[0].direction = float3_0;
    assert(validate(s) != "");
    s.suns[0].direction = v(1,0,0);
    for angle in [-1.0,91.0] {
        s.suns[0].radius_deg = angle as f32;
        assert(validate(s) != "");
    }
    s.suns[0].radius_deg = 1;
    s.suns[0].irradiance.x = -1;
    assert(validate(s) != "");
    clear_scene(s);
    assert(s.suns.len == 0);
}

fn main() {
    direct_and_gloss();
    mixed_lights();
    print("directional lighting tests passed");
}
