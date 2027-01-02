import shot from "../src";

fn close(a: float3, b: float3, tolerance: f32 = 0.000004) {
    if distance(a,b) >= tolerance { print("got ",a," expected ",b); }
    assert(distance(a,b) < tolerance);
}

fn center(s: const Scene&, bounces: i64 = 3) -> float3 {
    var pixels: float3[>..] = [];
    render(s,Render { width:33,height:33,spp:1,bounces:bounces },pixels);
    pixels[pixels.len/2]
}

fn pane(s: Scene&) {
    s.camera = Camera { eye:v(0,0,3),aim:float3_0,ortho_height:1 };
    s.environment = float3_1;
    var slab = Mesh {};
    box(slab,v(3.2,2,1));
    slab.uvs1.resize(slab.uvs.len,float2_0);
    let m = Material { albedo:float3_1,ior:1,transmission:1,
                       thickness:1,attenuation_color:v(1,0.25,0.0625),attenuation_distance:1 };
    instance(s,add_mesh(s,slab),Transform {},m);
}

fn distances() {
    var s = Scene {};
    pane(s);
    let tint = v(1,0.25,0.0625);
    close(center(s),tint);
    s.materials[0].alpha_blend = true;
    for both in [false,true] {
        s.materials[0].double_sided = both;
        close(center(s),tint);
    }
    s.materials[0].alpha_blend = false;
    s.instances[0].transform.scale = v(-1,1,2);
    close(center(s),tint*tint);
    s.instances[0].transform.scale = v(1,1,0.5);
    close(center(s),v(1,0.5,0.25));
    s.instances[0].transform.scale = float3_1;
    // At 3:4 the ray travels 1.25 units inside the slab.
    s.camera = Camera { eye:v(3,0,4),aim:float3_0 };
    close(center(s),v(1,0.176776695,0.03125),0.000012);
    s.materials[0].attenuation_distance = 0;
    close(center(s),float3_1);
    s.materials[0].attenuation_distance = 1.25;
    s.materials[0].attenuation_color = v(0,1,0.5);
    close(center(s),v(0,1,0.5),0.00001);
    s.materials[0].thickness = 0;
    close(center(s),float3_1);
    let a = Absorption { v(1,0,0.5),1e-37 };
    close(transmittance(a,0),float3_1);
    close(transmittance(a,1000),v(1,0,0));
    // (1-2^-24)^(2^24) approaches exp(-1), even though rounding
    // the logarithm prematurely produces values as low as 0.125.
    assert(abs(beer_channel(0.99999994,16777216)-0.36787943) < 0.000001);
    assert(abs(beer_channel(1.40129846e-45,1.0/149)-0.5) < 0.000001);
}

fn scaled_boundaries() {
    var s = Scene {};
    s.environment = float3_1;
    var mesh = Mesh {};
    box(mesh,v(0.04,0.04,1));
    let m = Material { albedo:float3_1,ior:1,transmission:1,
                       thickness:1,attenuation_color:rgb(0.25),attenuation_distance:1 };
    instance(s,add_mesh(s,mesh),Transform {},m);
    // At normal incidence the ray hits the diagonal of both faces.
    // Rotating the slab exercises rounding on both shared triangles.
    for angle in [0.0 as f32,0.21,0.37,0.69,1.71,2.4] {
        let q = spin(v(0.1,1,0.2),angle);
        s.instances[0].transform.rotation = q;
        for sin in [0.0 as f32,0.6,0.8] {
            let cos = sqrt(1-sin*sin);
            s.camera = Camera { eye:rotate(q,v(sin,0,cos))*0.1,aim:float3_0,ortho_height:0.005 };
            let expected = trig::pow(0.25,1.0/cos);
            for depth in [0.003 as f32,0.001,0.0001,0.00002,0.00001,0.000005,0.000001] {
                s.instances[0].transform.scale.z = depth;
                s.materials[0] = m;
                s.materials[0].attenuation_distance = depth;
                let tolerance: f32 = if angle == 0 { 0.000001 } else { 0.002 };
                close(center(s),rgb(expected),tolerance);
                // Clear glass still needs the exit to cancel eta².
                s.materials[0].attenuation_color = float3_1;
                s.materials[0].ior = 1.5;
                s.materials[0].specular = 0;
                close(center(s),float3_1);
            }
        }
    }
}

fn inside() {
    var s = Scene {};
    pane(s);
    // A ray in glass first reflects at z=.5 above the critical
    // angle, then exits at x=1.6. Total travel is exactly two.
    s.camera = Camera { eye:float3_0,aim:v(0.8,0,0.6) };
    s.materials[0].ior = 1.5;
    s.materials[0].specular = 0;
    let tint = s.materials[0].attenuation_color;
    close(center(s),tint*tint*2.25,0.00002);
    // The camera is half an interval from the emitting boundary.
    s.camera.aim = v(0,0,1);
    s.materials[0].transmission = 0;
    s.materials[0].ior = 1;
    s.materials[0].emission = float3_1;
    close(center(s,1),v(1,0.5,0.25));
    s.materials[0].emission = float3_0;
    // Add a half interval between a point source and the receiver.
    point_light(s,float3_0,rgb(0.7853981634));
    close(center(s,1),tint);
    // A panel inside the glass emits toward an exterior camera.
    var room = Scene {};
    pane(room);
    area_light(room,float3_0,v(0,0,1),v(0,1,0),1,1,rgb(3.14159265),false,true);
    close(center(room),v(1,0.5,0.25));
}

fn sheet() {
    var lut = Energy {};
    prepare_energy(lut);
    let n = v(0,0,1);
    let wo = v(0.8,0,0.6);
    var seed: u32 = 42;
    let tint = v(0.7,0.4,1);
    var m = Material { albedo:tint,roughness:0.3,ior:1.6,transmission:1,specular:0,thickness:0 };
    let f = finish(m);
    let lobes = sampled_lobes(f,wo.z,0,1);
    for front in [true,false] {
        let t = scatter(m,f,lut,lobes,n,wo,front,tint,seed);
        close(t.wi,-wo);
        close(t.weight,tint);
    }
    m.rough_transmission = true;
    let rough = finish(m);
    let view = view_terms(rough,lut,wo,wo.z);
    let frame = basis(n);
    var passed = 0;
    for i in 1024 {
        let p = unit_disk(seed);
        let a = rough_interface(m,rough,view,n,true,tint,p);
        let b = rough_interface(m,rough,view,n,false,tint,p);
        assert(a == b && finite3(a.weight) && nonnegative(a.weight));
        if a.weight == float3_0 { continue; }
        assert(a.wi.z < 0);
        let h = base_facet(rough,frame,wo,p);
        close(normalize(wo+a.wi-n*(2*dot(n,a.wi))),h);
        passed++;
    }
    assert(passed > 800);
}

fn check_maps(s: const Scene&) {
    let m .= s.materials[0];
    assert(m.thickness == 2 && m.uv_sets.thickness == 1 && m.thickness_texture >= 0);
    let pt = SamplePoint { float3_0,v(0,0,1),float2_0,v(0,0,1),true,float2 { 0.5,0 } };
    assert(abs(material_thickness(s,m,pt)-2.0*96/255) < 0.000002);
    // UV1 on the slab selects a zero green texel. The factor and
    // image are hints for rasterizers, not ray lengths.
    close(center(s),v(1,0.25,0.0625));
}

fn maps() {
    var s = Scene {};
    pane(s);
    let image,issue = texture_rgb(s,2,1,[255,0,255,255,96,0],false);
    assert(issue == "");
    s.materials[0].thickness = 2;
    s.materials[0].thickness_texture = image;
    s.materials[0].uv_sets.thickness = 1;
    s.materials[0].uv_offset = float2 { 0.25,0 };
    check_maps(s);
    for path in ["build/volume.gltf","build/volume.glb"] {
        assert(save_scene(s,path) == "");
        var copy = Scene {};
        let sky,err = texture_rgb(copy,1,1,[255,255,255]);
        assert(sky == 0 && err == "");
        copy.environment_texture = sky;
        assert(load_scene(copy,path) == "");
        assert(copy.materials[0].thickness_texture == 1);
        copy.camera = s.camera;
        copy.environment = s.environment;
        check_maps(copy);
    }
    let good = s.materials[0];
    for i in 7 {
        s.materials[0] = good;
        if i == 0 { s.materials[0].attenuation_distance = -1; }
        if i == 1 { s.materials[0].attenuation_color.x = 1.1; }
        if i == 2 { s.materials[0].thickness = -0.5; }
        if i == 3 { s.materials[0].thickness = -1; }
        if i == 4 { s.materials[0].thickness_texture = 33; }
        if i == 5 { s.materials[0].unlit_base = true; }
        if i == 6 {
            let id = pattern_texture(s,Pattern { kind:PatternKind.Checker });
            s.materials[0].thickness_texture = id;
        }
        assert(validate(s) != "" && save_scene(s,"build/bad-volume.glb") != "");
    }
}

fn fixture() {
    var s = Scene {};
    var ball = Mesh {};
    sphere(ball,0.57,4);
    let mesh = add_mesh(s,ball);
    for interval,i in [0.0,1.8,0.9,0.45] {
        let glass = Material { albedo:float3_1,roughness:0.16,ior:1.46,transmission:1,
            thickness:1.14,attenuation_color:v(0.95,0.38,0.051),attenuation_distance:interval as f32 };
        instance(s,mesh,at(v((i-1.5)*1.32,0,0)),glass);
    }
    // A striped emitter gives the clear control and the refracted
    // image a visible edge against the environment.
    let edges: f32[6] = [-0.85,-0.18,-0.09,-0.03,0.075,0.85];
    let colors = [v(0.17,0.23,0.30),v(0.96,0.89,0.73),v(0.17,0.23,0.30),
                  v(0.26,0.41,0.54),v(0.96,0.89,0.73)];
    for c,i in colors {
        var strip = Mesh {};
        let mid = (edges[i]+edges[i+1])*0.5;
        rectangle(strip,v(-0.15,mid,-0.75),v(5.8,0,0),v(0,edges[i+1]-edges[i],0));
        instance(s,add_mesh(s,strip),Transform {},Material { albedo:float3_0,emission:c,ior:1 });
    }
    assert(save_scene(s,"build/absorption.glb") == "");
}

fn inside_light(s: Scene&, f: Frame) {
    pane(s);
    s.camera = Camera { eye:float3_0,aim:v(0,0,1) };
    s.materials[0].transmission = 0;
    point_light(s,float3_0,rgb(0.7853981634));
}

fn main() {
    if args().len > 1 { film(Film { title:"Inside",frames:1 },inside_light); return; }
    distances();
    scaled_boundaries();
    inside();
    sheet();
    maps();
    fixture();
    print("path lengths, internal reflection, sheet transmission, volume maps and reload passed");
}
