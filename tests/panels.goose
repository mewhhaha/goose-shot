import shot from "../src";

fn receiver(s: Scene&) {
    var wall = Mesh {};
    panel(wall);
    instance(s,add_mesh(s,wall),Transform {}, Material { albedo: float3_1, ior: 1.0 });
    s.camera = Camera { eye: v(0,0,0.2), aim: float3_0, fov: 0.02 };
    s.environment = float3_0;
}

fn read(s: const Scene&, count: i64, bounces: i64) -> float3 {
    var out: float3[>..] = [];
    assert(validate(s) == "");
    render(s,Render { width: 1, height: 1, spp: count, bounces: bounces },out);
    out[0]
}

fn check_direct() {
    var s = Scene {};
    receiver(s);
    // Separately colored point, sun and panel behind one dark card.
    point_light(s,v(0,0,1.0),v(3.14159265,0,0));
    directional(s,v(0,0,-1),2.0,v(0,3.14159265,0));
    area_light(s,v(0,0,1),float3_0,v(0,1,0),0.4,0.4,v(0,0,9.87));
    let before = read(s,256,1);
    assert(before.x > 0.99 && before.y > 0.99 && before.z > 0.94);
    // Its back is dark but still stops shadow rays. At z=0.1 it lies
    // between the camera and receiver and stays invisible to the camera.
    area_light(s,v(0,0,0.1),v(0,0,1),v(0,1,0),2,2,rgb(2),false,true);
    assert(read(s,256,1) == float3_0);
    s.lights[2].cast_shadow = false;
    assert(read(s,256,1) == before);
    s.lights[2].cast_shadow = true;
    s.lights[2].center.z = 2;
    let behind = read(s,256,1);
    assert(behind.x == before.x && behind.y == 0.0 && behind.z == before.z);
    s.lights[2].center.x = 2;
    assert(read(s,256,1) == before);
}

fn check_mirror() {
    var s = Scene {};
    receiver(s);
    s.materials[0] = Material { albedo: float3_1, metallic: 1, roughness: 0.04 };
    // Opaque cards must emit and block the sky and any farther emitter.
    // The nearest card wins regardless of submission order.
    s.environment = v(0,1,0);
    directional(s,v(0,0,-1),30,v(0,0.5,0));
    area_light(s,v(0,0,1),float3_0,v(0,1,0),2,2,v(12.5663706,0,0),false,true);
    area_light(s,v(0,0,0.5),float3_0,v(0,1,0),2,2,v(0,0,12.5663706),false,true);
    for order in 2 {
        for b in [1,2] {
            let c = read(s,128,b);
            assert(abs(c.z-1) < 0.03 && c.x < 0.001 && c.y < 0.001);
        }
        swap(s.lights[0],s.lights[1]);
    }
    // A one-sided panel seen from behind cuts off the indirect path.
    s.lights[1].v *= -1.0;
    for b in [1,2] { assert(peak(read(s,128,b)) < 0.001); }
    s.lights[1].two_sided = true;
    assert(abs(read(s,128,2).z-1.0) < 0.03);
    // A mesh closer than the panel takes precedence.
    instance(s,0,at(v(0,0,0.3)),Material { albedo: float3_0, ior: 1, emission: v(0,0.5,0) });
    assert(peak(read(s,128,1)) < 0.001);
    let g = read(s,128,2);
    assert(abs(g.y-0.5) < 0.02 && g.x < 0.001 && g.z < 0.001);
}

fn main() {
    check_direct();
    check_mirror();
    print("panel visibility tests passed");
}
