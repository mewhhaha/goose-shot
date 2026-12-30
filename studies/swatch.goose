namespace swatch;
import shot from "../src";
import .swing;

// Two fixtures cut from the same 32 x 8 cm swatch. One pulls a free
// lower hem, the other loads the middle of a strip suspended at both ends.
fn prepare(s: garment::State&, cuts: i64, bridge: bool, direction: float3, fabric: garment::Weave,
           kg: f32, hz: i64 = 120, iterations: i64 = 12) {
    var mesh = Mesh {};
    let down = if bridge { v(0.32,0,0) } else { v(0,-0.32,0) };
    let across = v(0,0,0.08);
    let stride = (cuts+1) as i32;
    var pins: i32[>..] = [];
    var load: i32[>..] = [];
    for i in cuts*4+1 {
        let w: f32 = i*1.0/(4*cuts);
        for j in cuts+1 {
            let u: f32 = j*1.0/cuts;
            let a = mesh.positions.len as i32;
            mesh.positions.push(down*w+across*u);
            mesh.normals.push(normalize(cross(across,down)));
            mesh.uvs.push(float2 { u*0.08,w*0.32 });
            if i == 0 || (bridge && i == cuts*4) { pins.push(a); }
            if (bridge && i == 2*cuts) || (!bridge && i == 4*cuts) { load.push(a); }
            if i < cuts*4 && j < cuts {
                mesh.faces.push(int3 { a,a+1,a+stride });
                mesh.faces.push(int3 { a+1,a+1+stride,a+stride });
            }
        }
    }
    let settings = garment::Settings { hz:hz,iterations:iterations };
    assert(garment::bind(s,mesh,settings,[],[],pins[..]).status == garment::Status.Ok);
    assert(garment::weave(s,fabric,garment::Grain { direction:direction }).status == garment::Status.Ok);
    assert(garment::add_load(s,load[..],kg).status == garment::Status.Ok);
}

fn displacement(s: const garment::State&, cuts: i64, bridge: bool) -> f32 {
    let first = if bridge { 2*cuts*(cuts+1) } else { 4*cuts*(cuts+1) };
    var y: f32 = 0;
    for p in s.sample[first..first+cuts+1] { y -= p.y; }
    y/(cuts+1)
}

fn measure(cuts: i64, bridge: bool, direction: float3, fabric: garment::Weave, seconds: f32 = 2.0) -> f32 {
    var s = garment::State {};
    // Scale frequency with inverse spacing so a load impulse moves a
    // similar fraction of one cell at either sampling density.
    prepare(s,cuts,bridge,direction,fabric,0.024,960*cuts,2);
    assert(garment::solve(s,seconds).status == garment::Status.Ok);
    let y = displacement(s,cuts,bridge);
    if bridge { y } else { y/0.32-1 }
}

fn dress(s: garment::State&, d: garment::Driver&, m: garment::Motion&, pattern: garment::Pattern&,
         fabric: garment::Weave) {
    swing::create(s,d,m,pattern);
    assert(garment::weave(s,fabric).status == garment::Status.Ok);
}
