import shot from "../src";

fn carrier(t: f32) -> Transform {
    let a = 2*t-1;
    Transform { v(0.8*a,-0.15*a,0),spin(v(0,1,0),0.27*a) }
}

fn crane() {
    var s = Scene {};
    var m = Mesh {};
    box(m,float3_1);
    instance(s,add_mesh(s,m),Transform {},Material {});
    add_node(s,-1,Transform {},"Mark",0);
    let pivot = add_node(s,-1,carrier(0),"Carrier");
    let eye = add_node(s,pivot,at(v(0,0,5)),"View");
    let spot = add_node(s,pivot,at(v(0.3,0.25,4.4)),"Follow");
    let point = add_node(s,-1,at(v(-2,1.8,1.5)),"Fill");
    let sun = add_node(s,-1,Transform { rotation: spin(v(1,0,0),-0.8) },"Sky");
    let plan = add_node(s,-1,at(v(0,0,7)),"Plan");
    let lens = cutscene::Lens { 0.7,16.0/9,0.05,35 };
    let ortho = cutscene::Lens { near: 0,far: 22,xmag: 3,ymag: 1.5 };
    assert(cutscene::camera(s,eye,lens,"Key \"wide\"") == "");
    assert(cutscene::camera(s,plan,ortho,"Elevation") == "");
    let cone = cutscene::Lamp { cutscene::Kind.Spot,v(0.98,0.38,0.06),12000,12,0.15,0.37 };
    assert(cutscene::light(s,spot,cone,"Follow lamp") == "");
    assert(cutscene::light(s,point,cutscene::Lamp { cutscene::Kind.Point,v(0.31,0.52,1),683 },"Fill lamp") == "");
    assert(cutscene::light(s,sun,cutscene::Lamp { cutscene::Kind.Directional,float3_1,1366 },"Rim") == "");
    assert(cutscene::camera(s,eye,lens) != "" && cutscene::light(s,point,cone) != "");
    assert(cutscene::camera(s,point,cutscene::Lens { 0.6,1,0.05,0.04 }) != "");
    assert(cutscene::light(s,eye,cutscene::Lamp { cutscene::Kind.Spot,float3_1,1,2,0.4,0.2 }) != "");
    assert(add_variant(s,"Night") == "");
    assert(bind_variant(s,0,"Night",add_material(s,Material { albedo: v(0.02,0.03,0.09) })) == "");
    s.require_punctual = true;
    var keys: Transform[>..] = [];
    append_pose(keys,s);
    s.nodes[pivot].local = carrier(1);
    append_pose(keys,s);
    s.nodes[pivot].local = carrier(0);
    let path = "build/tests/crane.glb";
    assert(save_animation(s,path,[0,1],keys,"Crane") == "");
    assert(save_scene(s,"build/tests/crane.gltf") == "");
    var snapshot: u8[>..] = [];
    snapshot.push('[');
    for t,i in [0.0 as f32,0.5,1.0] {
        var scene = Scene {};
        let prior = Camera { eye: v(-10,1,3),aim: float3_0,fov: 63 };
        scene.camera = prior;
        point_light(scene,v(1,1,1),rgb(2));
        assert(load_scene_at(scene,path,0,t) == "");
        assert(scene.camera == prior && scene.lights.len == 1 && scene.lights[0].intensity == rgb(2));
        assert(scene.cameras == s.cameras && scene.punctual == s.punctual && scene.rig_text == s.rig_text);
        assert(scene.require_punctual && variant_name(scene,0) == "Night");
        let index = find_node(scene,"View");
        assert(cutscene::activate(scene,index,true) == "");
        assert(scene.lights.len == 2 && scene.suns.len == 1 && scene.suns[0].irradiance == rgb(2));
        assert(scene.camera.far == 35 && scene.camera.near == 0.05 && scene.camera.aspect == lens.aspect);
        var flashlight = -1;
        for l,k in scene.lights {
            if l.beam.direction != float3_0 { flashlight = k; }
            else { assert(l.intensity == v(0.31,0.52,1)); }
        }
        assert(flashlight >= 0);
        let lamp = scene.lights[flashlight];
        let xf = carrier(t);
        let axis = rotate(xf.rotation,v(0,0,-1));
        assert(length(lamp.beam.direction-axis) < 0.000002);
        assert(length(scene.camera.eye-(xf.translation-axis*5)) < 0.000002);
        assert(length(lamp.center-(xf.translation+rotate(xf.rotation,v(0.3,0.25,4.4)))) < 0.000002);
        assert(lamp.beam.range == 12 && lamp.beam.inner == 0.15 && lamp.beam.outer == 0.37);
        let frame = view(scene.camera,960,540);
        let p = project(frame,float3_0);
        let x = (p.x+0.5)/960;
        let y = (p.y+0.5)/540;
        let a = 2*t-1;
        let d = 5+xf.translation.x*trig::sin(0.27*a);
        let half = d*trig::tan(0.35);
        assert(abs(p.z-d) < 0.000002);
        assert(abs(x-(0.5-xf.translation.x*trig::cos(0.27*a)/(2*half*lens.aspect))) < 0.000002);
        assert(abs(y-(0.5+xf.translation.y/(2*half))) < 0.000002);
        if i > 0 { snapshot.push(','); }
        format(snapshot,"{\"seconds\":",t,",\"target\":[",x,",",y,",",p.z,"]");
        inspect::vector(snapshot,"direction",lamp.beam.direction);
        inspect::vector(snapshot,"center",lamp.center);
        snapshot.push('}');
        assert(cutscene::activate(scene,find_node(scene,"Plan")) == "");
        let v0 = view(scene.camera,600,300);
        let corner = project(v0,v(3,1.5,0));
        assert(corner == v(599.5,-0.5,7) && scene.lights.len == 2);
        // A narrower viewport adds vertical overscan while retaining width.
        let gate = view(scene.camera,600,600);
        let square = project(gate,v(3,1.5,0));
        assert(square == v(599.5,149.5,7));
    }
    snapshot.push(']');
    assert(write_file_atomic("build/tests/crane-samples.json",snapshot));
    s.nodes[eye].camera = 2;
    assert(save_scene(s,path) == "glTF camera index out of bounds");
    clear_scene(s);
    assert(s.nodes.len+s.cameras.len+s.punctual.len+s.rig_text.len == 0 && !s.require_punctual);
}

fn falloff() {
    var s = Scene {};
    var m = Mesh {};
    rectangle(m,float3_0,v(4,0,0),v(0,4,0));
    instance(s,add_mesh(s,m),Transform {},Material { albedo: float3_1,ior: 1 });
    let eye = add_node(s,-1,at(v(0,0,4)));
    let lamp = add_node(s,-1,at(v(0,0,2)));
    assert(cutscene::camera(s,eye,cutscene::Lens { near: 0.01,far: 6,xmag: 2,ymag: 2 }) == "");
    let cone = cutscene::Lamp { cutscene::Kind.Spot,float3_1,2732,0,0.12,0.42 };
    assert(cutscene::light(s,lamp,cone) == "");
    var pixels: float3[>..] = [];
    var cfg = Render { width: 65,height: 65,spp: 1,bounces: 1,jobs: 1 };
    let center = 65*32+32;
    assert(cutscene::activate(s,eye,true) == "");
    assert(validate(s) == "");
    render(s,cfg,pixels);
    let value = pixels[center].x;
    assert(abs(value-1/PI) < 0.00001);
    assert(pixels[center+23] == float3_0 && pixels[center+9].x > 0 && pixels[center+9].x < value);
    let bulb = emitter(s.lights[0]);
    let c = 0.5*(trig::cos(cone.inner)+trig::cos(cone.outer));
    assert(abs(beam_weight(bulb,v(sqrt(1-c*c),0,c),2)-0.5) < 0.00001);
    s.punctual[0].range = 4;
    assert(cutscene::activate(s,eye,true) == "");
    render(s,cfg,pixels);
    assert(abs(pixels[center].x/value-0.9375) < 0.00001);
    s.punctual[0] = cutscene::Lamp { cutscene::Kind.Point,float3_1,2732,2 };
    assert(cutscene::activate(s,eye,true) == "");
    render(s,cfg,pixels);
    assert(pixels[center] == float3_0);
    s.punctual[0].range = 0;
    assert(cutscene::activate(s,eye,true) == "");
    render(s,cfg,pixels);
    assert(abs(pixels[center].x-value) < 0.00001 && pixels[center+23].x > 0);
    cfg.pass = Pass.Depth;
    for height in [4.0 as f32,0] {
        s.camera.ortho_height = height;
        s.camera.far = 4;
        render(s,cfg,pixels);
        assert(pixels[center].x == 4);
        s.camera.far = 3.9;
        assert(!pin_subject(s.camera,float3_0,65,65,0.5,0.5));
        render(s,cfg,pixels);
        assert(pixels[center] == float3_0);
    }
}

fn distant() {
    var s = Scene {};
    let node = add_node(s,-1,Transform {});
    assert(cutscene::camera(s,node,cutscene::Lens {}) == "");
    let q = spin(unit(v(0.25,1,0.07)),0.81);
    for magnitude in [1.0 as f32,10000,1000000,10000000] {
        s.nodes[node].local = Transform { rgb(magnitude),q };
        assert(cutscene::activate(s,node) == "");
        let frame = view(s.camera,1920,1080);
        assert(distance(frame.forward,rotate(q,v(0,0,-1))) < 0.000002);
        assert(distance(frame.up,rotate(q,v(0,1,0))) < 0.000002);
    }
    let prior = s.camera;
    s.nodes[node].local.translation = rgb(1e29);
    assert(cutscene::activate(s,node) == "camera exceeds renderer precision" && s.camera == prior);
}

fn authored() {
    var s = Scene {};
    let before = Camera { eye: v(1,2,5),aim: v(0.3,0.4,0),up: v(0.1,1,0),fov: 44,far: 80 };
    s.camera = before;
    point_light(s,v(0,3,2),v(6,7,10));
    directional(s,v(-1,-1,1),0,v(0.64,1,0.31));
    area_light(s,v(-3,4,2),float3_0,v(0,1,0),1,2,rgb(20));
    assert(cutscene::capture(s) == "KHR_lights_punctual cannot represent an area light");
    assert(s.nodes.len+s.cameras.len+s.punctual.len == 0);
    s.lights.pop();
    assert(cutscene::capture(s,true,true,1.5) == "");
    assert(s.nodes.len == 3 && s.punctual.len == 2 && s.cameras.len == 1);
    assert(cutscene::activate(s,0,true) == "");
    let v0 = view(before,480,320);
    let current = view(s.camera,480,320);
    assert(distance(current.forward,v0.forward) < 0.000001 && distance(current.right,v0.right) < 0.000001);
    assert(abs(current.focal-v0.focal) < 0.0001 && current.far == 80);
    assert(length(s.lights[0].intensity-v(6,7,10)) < 0.000002);
    assert(length(s.suns[0].direction-unit(v(-1,-1,1))) < 0.000002);
    assert(length(s.suns[0].irradiance-v(0.64,1,0.31)) < 0.000002);
}

fn main() {
    crane();
    falloff();
    distant();
    authored();
}
