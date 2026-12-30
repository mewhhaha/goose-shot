// A synthetic line of timed mouth cues with an independent blink.
import shot from "../../src";

var speech = viseme::Performance {};

fn oval(m: Mesh&, center: float3, radius: float3) {
    uv_sphere(m,1,32,16);
    for &p in m.positions { p = center+p*radius; }
    for &n in m.normals { n = normalize(n/radius); }
}

fn mouth(m: Mesh&, width: f32, height: f32) {
    oval(m,v(0,0.952,0.222),v(width,height,0.025));
}

fn shape(out: rig::Delta[>..]&, base: const Mesh&, width: f32, height: f32) {
    var target = Mesh {};
    mouth(target,width,height);
    assert(rig::capture(base,target,out));
}

fn draw(s: Scene&, f: Frame) {
    let ink = Material { albedo:v(0.016,0.021,0.042),roughness:0.31 };
    let amber = Material { albedo:v(0.91,0.24,0.028),roughness:0.36 };
    var head = Mesh {};
    rounded_box(head,v(0.91,0.72,0.44),0.17,8);
    instance(s,add_mesh(s,head),at(v(0,1.08,0)),Material { albedo:v(0.91,0.83,0.64) });
    var body = Mesh {};
    rounded_box(body,v(0.73,0.7,0.38),0.14,6);
    instance(s,add_mesh(s,body),at(v(0,0.35,0)),amber);
    var ear = Mesh {};
    oval(ear,float3_0,v(0.11,0.17,0.15));
    let ears = add_mesh(s,ear);
    let blink = max(0.0,1.0-abs(f.time-0.7)/0.08);
    var weights: f32[4] = [0,0,0,blink];
    let timing = viseme::Timing { lead:0.02,transition:0.055,release:0.075 };
    let jaw,err = viseme::sample(weights,speech,f.time,timing);
    assert(err.len == 0);
    for i in 2 {
        let side: f32 = if i == 0 { -1 } else { 1 };
        instance(s,ears,at(v(0.438*side,1.09,0)),amber);
        let eye = Transform { translation:v(0.176*side,1.17,0.222),
                              scale:v(0.38,0.47-0.4*weights[3],0.27) };
        instance(s,ears,eye,ink);
    }
    var rest = Mesh {};
    mouth(rest,0.104,0.023);
    var closed: rig::Delta[>..] = [];
    var open: rig::Delta[>..] = [];
    var round: rig::Delta[>..] = [];
    shape(closed,rest,0.106,0.007);
    shape(open,rest,0.091,0.09);
    shape(round,rest,0.05,0.065);
    var live = Mesh {};
    rig::morph(live,rest,[rig::Morph { closed[..],weights[0] },
                          rig::Morph { open[..],weights[1] },
                          rig::Morph { round[..],weights[2] }]);
    instance(s,add_mesh(s,live),Transform {},ink);
    var wall = Mesh {};
    cyclorama(wall,12,6,-3,1.4,6);
    instance(s,add_mesh(s,wall),Transform {},Material { albedo:v(0.04,0.17,0.25) });
    let focus = v(0,1.065,0.16);
    let eye = v(0.47,1.23,2.95);
    s.camera = Camera { eye:eye,aim:focus,fov:24,focus:distance(eye,focus) };
    area_light(s,v(-2,3,2),focus,v(0,1,0),2,2,v(58,54,49));
    area_light(s,v(2,2,-1),focus,v(0,1,0),1.8,1.8,v(23,29,33));
}

fn check(d: viseme::Diagnostic) {
    if d.message.len > 0 {
        print("dialogue.cues line ",d.line," column ",d.column);
        fail(d.message);
    }
}

fn main() {
    var track = viseme::Track {};
    check(viseme::load(track,"examples/rig/dialogue.cues"));
    let rules = [viseme::Rule { "M","press" },viseme::Rule { "A","open" },
                 viseme::Rule { "O","purse" },viseme::Rule { "SIL" }];
    check(viseme::bind(speech,track,rules,["press","open","purse","blink"]));
    film(Film { title:"Dialogue",frames:60,fps:30 },draw);
}
