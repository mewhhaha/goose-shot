import shot from "../src";

fn ridges(s: Scene&) {
    var f = terrain::Field {};
    let g = terrain::Grid { 145,101,v(-72,-1,-104) };
    let r = terrain::Relief { seed: 861, amplitude: 1.8, wavelength: 9, octaves: 5 };
    assert(terrain::build(f,g,r) == "");
    for &h,i in f.heights {
        let x: f32 = i%145-72;
        let z: f32 = i/145-104;
        let west = (x+11)*0.065;
        let east = (x-21)*0.035;
        let near = (z+24)*0.083;
        let far = (z+65)*0.052;
        let peaks = 5.2*trig::exp2(-west*west-near*near)+12*trig::exp2(-east*east-far*far);
        h += peaks;
        if z > -12 { h = -1; }
    }
    var hill = Mesh {};
    assert(terrain::tile(hill,f,0,0,g.columns,g.rows) == "");
    instance(s,add_mesh(s,hill),Transform {},Material { albedo: v(0.13,0.22,0.15), roughness: 0.96 });
}

fn marker(s: Scene&) {
    let gold = Material { albedo: v(0.93,0.54,0.19), roughness: 0.28, metallic: 0.89 };
    let slate = Material { albedo: v(0.13,0.17,0.21), roughness: 0.7 };
    var disk = Mesh {};
    cylinder(disk,1.44,0.14,64,true);
    instance(s,add_mesh(s,disk),at(v(-1.9,0.07,0.7)),slate);
    var rim = Mesh {};
    ring(rim,1.27,1.3,0.025,0,64);
    instance(s,add_mesh(s,rim),at(v(-1.9,0.15,0.7)),gold);
    var tick = Mesh {};
    box(tick,v(0.035,0.035,0.18));
    let line = add_mesh(s,tick);
    let metal = add_material(s,gold);
    for i in 12 {
        let a: f32 = 6.2831853*i/12;
        let rotation = spin(v(0,1,0),a);
        let point = v(-1.9,0.15,0.7)+rotate(rotation,v(0,0,1.14));
        instance(s,line,Transform { point,rotation },metal);
    }
    var pole = Mesh {};
    sweep(pole,[SweepPoint { v(0,0,0),0.18 },SweepPoint { v(0,2.4,0),0.055 }],12,true);
    instance(s,add_mesh(s,pole),at(v(-1.9,0.14,0.7)),gold);
    var cap = Mesh {};
    uv_sphere(cap,0.115,24,12);
    instance(s,add_mesh(s,cap),at(v(-1.9,2.54,0.7)),gold);
}

fn main() {
    var s = Scene {};
    var ground = Mesh {};
    plane(ground,180,160);
    instance(s,add_mesh(s,ground),at(v(0,0,-55)),Material { albedo: v(0.42,0.34,0.26), roughness: 0.87 });
    ridges(s);
    marker(s);
    var orb = Mesh {};
    uv_sphere(orb,1.15,64,32);
    instance(s,add_mesh(s,orb),at(v(1.7,1.15,0.45)),Material {
        albedo: v(0.87,0.89,0.94), roughness: 0.09, metallic: 0.97,
    });
    s.camera = Camera { eye: v(0,2.25,8.5), aim: v(0,1.75,-10), fov: 43 };
    assert(save_scene(s,"build/daylight.glb") == "");
    let cfg = Render { width: 480, height: 270, spp: 48, bounces: 2, jobs: 2 };
    let p = daylight::Cycle { arc: 64, radius: 1.25, haze: 0.44 };
    let fog = daylight::Haze { half_distance: 41, clear_distance: 6, half_height: 9 };
    var rig = daylight::Rig {};
    var pixels: float3[>..] = [];
    for hour,i in [6.55 as f32,12.0,17.45] {
        assert(daylight::setup(s,rig,p,hour,512) == "");
        assert(daylight::render(s,rig,cfg,pixels,fog) == "");
        let path = str("build/daylight-",i);
        assert(daylight::save(s,rig,path,fog) == "");
        let grade = Grade { exposure: 0.92, bloom: 0.015, denoise: 0.6 };
        assert(save_frame(str(path,".png"),cfg,grade,pixels) == "");
        print("Saved ",path);
    }
}
