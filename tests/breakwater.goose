import shot from "../src";
import breakwater from "../studies";

fn lens() {
    var s = Scene {};
    for t,i in [0.0 as f32,0.5,2.0] {
        let eyes = [v(1.30,2.38,3.81),v(0.93,1.49,2.88),v(-0.77,1.87,1.78)];
        let focus = [v(-0.29,0.91,0),v(0,0.221,0),v(0.234,0.046,0)];
        breakwater::dolly(s,t);
        assert(distance(s.camera.eye,eyes[i]) < 0.000002);
        assert(abs(s.camera.aspect-16.0/9) < 1e-6 && abs(s.camera.fov-29.107145) < 0.00002);
        let camera = view(s.camera,512,288);
        let subject = project(camera,focus[i]);
        assert(abs(subject.x-255.5) < 0.001 && abs(subject.y-143.5) < 0.001);
        assert(s.suns.len == 1 && s.lights.len == 2);
        assert(abs(s.suns[0].irradiance.x-2.5) < 1e-5);
        assert(abs(s.lights[1].center.x+0.88*trig::cos(PI*t*0.5)) < 0.000002);
    }
}

fn mattes(s: const Scene&) {
    var result = layers::Frame {};
    let cfg = Render { width:192,height:108,spp:4 };
    let passes = layers::Passes { normal:false,emission:false,beauty:false,pairs:2 };
    assert(layers::render(result,s,cfg,passes) == "");
    var buoy: f32 = 0;
    var mist: f32 = 0;
    var canvas: f32 = 0;
    var orange: f32 = 0;
    for rank,i in result.objects {
        if rank.x == layers::id("Lifebuoy") {
            buoy += rank.y;
            let z = result.depth[i/result.object_ranks];
            if rank.y == 1 { assert(z > 2.4 && z < 3.2); }
        }
        if rank.x == layers::id("Spray") { mist += rank.y; }
    }
    for rank in result.materials {
        if rank.x == layers::id("Tangerine") { orange += rank.y; }
        if rank.x == layers::id("Canvas") { canvas += rank.y; }
    }
    assert(buoy == orange+canvas && orange > 1000 && canvas > 500 && mist > 200);
}

fn main() {
    lens();
    var ocean = water::State {};
    var mist = water::Whitewater {};
    let t: f32 = 17.0/24;
    var impact = Scene {};
    breakwater::draw(impact,ocean,mist,t);
    assert(validate(impact) == "" && mist.droplets.len == 144);
    assert(impact.wear_layers.len == 1);
    mattes(impact);

    var parked = Scene {};
    breakwater::spray(parked,mist,true);
    assert(parked.instances.len == 144 && parked.meshes.len == 1);
    for drop,i in mist.droplets {
        assert(parked.instances[i].transform.translation == drop.position);
        assert(parked.nodes[i+1].local == parked.instances[i].transform);
    }
    var later = Scene {};
    breakwater::draw(later,ocean,mist,2.0);
    assert(mist.droplets.len == 0 && later.instances.len+144 == impact.instances.len);
    var dry = Scene {};
    breakwater::draw(dry,ocean,mist,t,breakwater::SEED,false);
    assert(dry.wear_layers.len == 0 && dry.instances.len == later.instances.len);
    var replay = Scene {};
    breakwater::draw(replay,ocean,mist,t);
    assert(impact.instances == replay.instances && impact.camera == replay.camera);
    assert(impact.positions == replay.positions && impact.normals == replay.normals && impact.colors == replay.colors);

    var clip = vat::Clip {};
    for f in [0,12,14,17,48] {
        var tube = Mesh {};
        var cloth = Mesh {};
        let time = (f as f32)/24;
        breakwater::buoy(tube,cloth,time);
        assert(vat::record(clip,tube,time).status == vat::Status.Ok);
        let width = distance(tube.positions[0],tube.positions[10]);
        if f == 14 { assert(width > 0.32); }
        if f < 14 { assert(abs(width-0.226) < 1e-5); }
        assert(tube.positions.len == 1701 && cloth.positions.len == 1797);
        assert(tube.positions[0] == tube.positions[20] && tube.positions[0] == tube.positions[80*21]);
    }
    var interpolated = Mesh {};
    assert(vat::sample(interpolated,clip,13.0/24));
    assert(interpolated.faces == clip.faces && interpolated.positions.len == clip.ids.len);
    print("Breakwater imported Blender optics, replayed spray, projected mattes and sampled the flexing tube");
}
