import shot from "../src";
import swatch from "../studies";
import binary;

fn affine(dir: float3, explicit: bool) -> garment::Strain {
    var mesh = Mesh {};
    plane(mesh,0.2,0.2);
    if explicit { mesh.uvs.clear(); }
    var s = garment::State {};
    assert(garment::bind(s,mesh).status == garment::Status.Ok);
    let grain = if explicit { garment::Grain { garment::GrainSpace.Model,dir } }
                else { garment::Grain { direction:dir } };
    assert(garment::weave(s,garment::woven(),grain).status == garment::Status.Ok);
    let rest,ok = garment::strain(s,0);
    assert(ok && abs(rest.warp)+abs(rest.weft)+abs(rest.shear) < 1e-6);
    let q = spin(v(0.3,1,0.24),0.66);
    for &p in s.sample {
        p = rotate(q,v(1.04*p.x+0.20*p.z,0,1.15*p.z))+v(0.1,0.4,-0.2);
    }
    let report,valid = garment::strain(s,0);
    assert(valid);
    return report;
}

fn coordinates() {
    let v0 = affine(v(0,1,0),false);
    let u0 = affine(v(1,0,0),false);
    let explicit = affine(v(0,0.1,-1),true);
    for scale in [1.0e-27 as f32,1.0e27] {
        assert(affine(v(0,scale,0),false) == v0);
        assert(affine(v(scale,0,0),true) == u0);
    }
    assert(abs(v0.warp-(sqrt(1.15*1.15+0.2*0.2)-1)) < 1e-5);
    assert(abs(v0.weft-0.04) < 1e-5 && abs(abs(v0.shear)-0.208) < 1e-5);
    assert(abs(v0.weft-u0.warp) < 1e-5 && abs(v0.warp-u0.weft) < 1e-5);
    assert(abs(v0.warp-explicit.warp)+abs(v0.weft-explicit.weft) < 1e-5);

    var mesh = Mesh {};
    plane(mesh,0.2,0.2);
    var s = garment::State {};
    assert(garment::bind(s,mesh).status == garment::Status.Ok);
    let vgrain = garment::Grain {};
    let ugrain = garment::Grain { direction:v(1,0,0) };
    assert(garment::weave(s,garment::denim(),vgrain,[ugrain,vgrain]).status == garment::Status.Ok);
    assert(s.threads.len == 2 && s.hinges.len == 1 && abs(s.mass-0.0164) < 1e-6);
    let previous = s.mass;
    let base = s.generation;
    let bad = garment::Grain { garment::GrainSpace.Model,v(0,1,0) };
    let failed = garment::weave(s,garment::knit(),vgrain,[ugrain,bad]);
    assert(failed.status == garment::Status.BadGrain && failed.face == 1);
    assert(garment::weave(s,garment::knit(),vgrain,[vgrain]).status == garment::Status.BadGrain);
    var broken = garment::knit();
    broken.shear = binary::f32_of_bits(0x7fc00000);
    assert(garment::weave(s,broken).status == garment::Status.BadFabric);
    assert(s.mass == previous && s.generation == base);
    let repeated: i32[2] = [0,0];
    assert(garment::add_load(s,repeated,0.1).status == garment::Status.BadPin && s.mass == previous);
    let payload: i32[2] = [1,2];
    let mass = s.particles[1].mass;
    assert(garment::add_load(s,payload,1e-12).status == garment::Status.BadMotion);
    assert(s.mass == previous && s.particles[1].mass == mass && s.generation == base);
    assert(garment::add_load(s,payload,0.1).status == garment::Status.Ok);
    assert(abs(s.particles[1].mass-mass-0.05) < 1e-6 && abs(s.mass-previous-0.1) < 1e-6);
    assert(garment::step(s).status == garment::Status.Ok);
    assert(garment::add_load(s,payload,0.1).status == garment::Status.BadMotion);

    // Rebinding selects the original isotropic solver. A collapsed UV
    // triangle can still use an explicit axis projected in model space.
    mesh.uvs[3] = mesh.uvs[2];
    assert(garment::bind(s,mesh).status == garment::Status.Ok && s.threads.len == 0 && s.hinges.len == 0);
    let wrong = garment::weave(s,garment::woven());
    assert(wrong.status == garment::Status.BadGrain && wrong.face == 1);
    assert(garment::weave(s,garment::woven(),garment::Grain { garment::GrainSpace.Model,v(1,0,0) }).status == garment::Status.Ok);
}

fn bending() {
    var mesh = Mesh {};
    plane(mesh,0.08,0.08);
    let fixed: i32[3] = [0,1,2];
    for angle in [-0.6,0.6] {
        var s = garment::State {};
        assert(garment::bind(s,mesh,garment::Settings {},[],[],fixed).status == garment::Status.Ok);
        var fabric = garment::denim();
        fabric.bend = 0.02;
        assert(garment::weave(s,fabric).status == garment::Status.Ok && s.hinges.len == 1);
        let x = mesh.positions[1];
        let turn = spin(normalize(mesh.positions[2]-x),angle as f32);
        garment::predict(s);
        s.work[3] = x+rotate(turn,mesh.positions[3]-x);
        let start = distance(s.work[3],mesh.positions[3]);
        garment::relax(s,0);
        assert(distance(s.work[3],mesh.positions[3]) < start*0.93);
        for id in fixed { assert(s.work[id] == mesh.positions[id]); }
    }
}

fn rates() {
    var changed = garment::State {};
    var fresh = garment::State {};
    let fabric = garment::woven();
    let grain = v(0,1,0);
    swatch::prepare(changed,2,true,grain,fabric,0.024,120);
    swatch::prepare(fresh,2,true,grain,fabric,0.024,240);
    assert(garment::step(changed).status == garment::Status.Ok);
    garment::reset(changed);
    changed.settings.hz = 240;
    assert(garment::solve(changed,0.25).status == garment::Status.Ok);
    assert(garment::solve(fresh,0.25).status == garment::Status.Ok);
    assert(changed.mass == fresh.mass && changed.sample == fresh.sample);
}

fn loads() {
    let fabric = garment::woven();
    var swapped = fabric;
    swap(swapped.warp,swapped.weft);
    let u = v(1,0,0);
    let w = v(0,1,0);
    for bridge in [false,true] {
        let axial = swatch::measure(2,bridge,w,fabric,1.0);
        let across = swatch::measure(2,bridge,u,fabric,1.0);
        let bias = swatch::measure(2,bridge,v(1,1,0),fabric,1.0);
        let rotated = swatch::measure(2,bridge,w,swapped,1.0);
        print("bridge ",bridge," along ",axial," across ",across," bias ",bias," rotated ",rotated);
        assert(axial > 0 && axial < across && across < bias);
        assert(abs(rotated-across) < 0.0007);
    }
}

fn sweep() {
    var fingerprints: u64[..3] = [];
    for fabric in [garment::woven(),garment::denim(),garment::knit()] {
        var m = garment::Motion {};
        var s = garment::State {};
        var d = garment::Driver {};
        var pattern = garment::Pattern {};
        swatch::dress(s,d,m,pattern,fabric);
        assert(s.settings.fabric.damping == fabric.damping && s.settings.fabric.density == fabric.density);
        let r = garment::seek(s,d,m,0.25);
        assert(r.status == garment::Status.Ok && r.tracking < 1e-6 && r.penetration < 1e-5);
        let digest = ::hash(bytes_of(s.sample[..]));
        for previous in fingerprints { assert(previous != digest); }
        fingerprints.push(digest);
        if fabric.warp == garment::woven().warp {
            assert(garment::seek(s,d,m,0.1).status == garment::Status.Ok);
            assert(garment::seek(s,d,m,0.25).status == garment::Status.Ok);
            assert(digest == ::hash(bytes_of(s.sample[..])));
        }
    }
}

fn main() {
    coordinates();
    bending();
    rates();
    loads();
    sweep();
    print("woven garment tests passed");
}
