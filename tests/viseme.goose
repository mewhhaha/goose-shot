import shot from "../src";

fn ok(d: viseme::Diagnostic) { assert(d.message.len == 0); }

fn sample(w: f32[:], line: const viseme::Performance&, t: f32,
          timing: viseme::Timing = viseme::Timing {}) -> f32 {
    let jaw,err = viseme::sample(w,line,t,timing);
    assert(err.len == 0);
    jaw
}

fn close(a: f32,b: f32) { assert(abs(a-b) < 1e-5); }

fn check_dialogue() {
    var cues = viseme::Track {};
    ok(viseme::load(cues,"examples/rig/dialogue.cues"));
    assert(cues.cues.len == 7 && cues.cues[1].name[..] == "A" && cues.cues[1].line == 4);
    var face = viseme::Performance {};
    let rules = [viseme::Rule { "M","press" },viseme::Rule { "A","open",1,0.3 },
                 viseme::Rule { "A","cheek",0.25 },viseme::Rule { "O","purse" },
                 viseme::Rule { "SIL" }];
    let targets = ["press","open","purse","blink","cheek"];
    ok(viseme::bind(face,cues,rules,targets));
    var other = viseme::Performance {};
    let localized = [viseme::Rule { "M","lips" },viseme::Rule { "A","wide",0.6 },
                     viseme::Rule { "O","round" },viseme::Rule { "SIL" }];
    ok(viseme::bind(other,cues,localized,["round","lips","wide"]));
    var w: f32[5] = [0,0,0,0.72,0];
    var w2: f32[3] = [0,0,0];
    close(sample(w,face,0.1),0);
    assert(w[0] == 1 && w[1] == 0 && w[3] == 0.72);
    close(sample(w,face,0.35),0.24);
    close(w[1],0.8);
    close(w[4],0.2);
    close(sample(w2,other,0.35),0);
    close(w2[2],0.48);
    close(sample(w,face,0.7),0);
    for value,i in w { if i != 3 { assert(value == 0); } }
    assert(w[3] == 0.72);
    sample(w2,other,1);
    assert(w2[0] == 1 && w2[2] == 0);
    // Compare exact random access against a sequentially sampled line.
    var direct: f32[5] = [1,1,1,0.72,1];
    let direct_jaw = sample(direct,face,1.15);
    var jaw: f32 = 0;
    for frame in 116 { jaw = sample(w,face,frame/100.0); }
    assert(w == direct && jaw == direct_jaw);
    close(w[1],0.5);
    close(w[2],0.5);
    var rig0 = rig::Skeleton {};
    let head = rig::joint(rig0,-1,float3_0);
    let mandible = rig::joint(rig0,head,v(0,-0.1,0));
    rig0.joints[head].delta.translation = v(1,2,3);
    assert(viseme::drive(rig0,mandible,v(1,0,0),w,face,0.35).len == 0);
    assert(abs(dot(rig0.joints[mandible].delta.rotation,spin(v(1,0,0),0.24))) > 0.99999);
    assert(rig0.joints[head].world.translation == v(1,2,3));
    assert(viseme::drive(rig0,mandible,v(1,0,0),w,face,0.7).len == 0);
    assert(rig0.joints[mandible].delta.rotation == floatq_identity);
    assert(viseme::drive(rig0,-1,v(1,0,0),w,face,0.5).len > 0);
    // A take consisting only of silence still clears all its assigned controls.
    ok(viseme::parse(cues,"0 1 SIL"));
    ok(viseme::bind(face,cues,rules,targets));
    sample(direct,face,0.1);
    for value,i in direct { if i != 3 { assert(value == 0); } }
    assert(direct[3] == 0.72);
}

fn check_timing() {
    var cues = viseme::Track {};
    ok(viseme::parse(cues,"# optional phoneme\r\n 0 0.25 ?breath # intro\r\n1 2 A 0.75\n"));
    var line = viseme::Performance {};
    ok(viseme::bind(line,cues,[viseme::Rule { "A","vowel" }],["vowel"]));
    var w: f32[1] = [0];
    let timing = viseme::Timing { lead:0.25,transition:0.5,release:0.25 };
    sample(w,line,0.5,timing);
    close(w[0],0.375);
    sample(w,line,0.75,timing);
    close(w[0],0.75);
    sample(w,line,1.875,timing);
    close(w[0],0.375);
    sample(w,line,2,timing);
    assert(w[0] == 0);
    let gate = viseme::Timing { transition:0,release:0 };
    sample(w,line,1,gate);
    assert(w[0] == 0.75);
    sample(w,line,2,gate);
    assert(w[0] == 0);
    let _,bad = viseme::sample(w,line,0,viseme::Timing { transition:-1 });
    assert(bad.len > 0);
    var jaw = viseme::Performance {};
    ok(viseme::bind(jaw,cues,[viseme::Rule { cue:"A",jaw:-0.4 }]));
    var empty: f32[>..] = [];
    close(sample(empty[..],jaw,1.5),-0.3);
}

fn check_errors() {
    var cues = viseme::Track {};
    ok(viseme::parse(cues,"# note\n0 0.5 AA\n  0.5 1 ZZ"));
    var line = viseme::Performance {};
    ok(viseme::bind(line,cues,[viseme::Rule { "AA" },viseme::Rule { "ZZ" }]));
    let missing = viseme::bind(line,cues,[viseme::Rule { "AA" }]);
    assert(missing.message.len > 0 && missing.line == 3 && missing.column == 9);
    let unknown = viseme::bind(line,cues,[viseme::Rule { "AA","smile" }],["mouth"]);
    assert(unknown.message.len > 0 && unknown.line == 2 && unknown.column == 7);
    let duplicate = viseme::bind(line,cues,[viseme::Rule { "AA","smile" }],["smile","smile"]);
    assert(duplicate.message.len > 0 && line.segments.len == 2);
    let reversed = viseme::parse(cues,"# intro\n  1  0.5 M");
    assert(reversed.message.len > 0 && reversed.line == 2 && reversed.column == 6);
    // At one hour these two overlapping boundaries round to one float32.
    let overlap = viseme::parse(cues,"3599 3600.0001 M\n  3600.00005 3601 A");
    assert(overlap.message.len > 0 && overlap.line == 2 && overlap.column == 3);
    for text in ["1 1 E","-0.1 1 A","0 1 A\n0.5 2 A","0 1","0 1 ?","0 1 A 2",
                 "one 1 A","0 1e100 A","0 1 A 1 extra","0 1 A -0.5"] {
        let d = viseme::parse(cues,text);
        assert(d.message.len > 0 && d.line > 0 && d.column > 0);
        assert(cues.cues.len == 2 && cues.cues[1].name[..] == "ZZ");
    }
}

fn oval(m: Mesh&, center: float3, radius: float3) {
    let first = m.positions.len;
    uv_sphere(m,1,16,8);
    for &p in m.positions[first..] { p = center+p*radius; }
    for &n in m.normals[first..] { n = normalize(n/radius); }
}

fn features(m: Mesh&, mouth: float2, blink: f32) {
    oval(m,v(0,-0.128,0.222),v(mouth.x,mouth.y,0.025));
    for i in 2 {
        let x: f32 = if i == 0 { -0.176 } else { 0.176 };
        oval(m,v(x,0.09,0.222),v(0.042,0.08-0.068*blink,0.04));
    }
}

fn capture(out: rig::Delta[>..]&, base: const Mesh&, width: f32, height: f32, blink: f32 = 0) {
    var shape = Mesh {};
    features(shape,float2 { width,height },blink);
    assert(rig::capture(base,shape,out));
}

fn save_dialogue() {
    var cues = viseme::Track {};
    ok(viseme::load(cues,"examples/rig/dialogue.cues"));
    var speech = viseme::Performance {};
    let rules = [viseme::Rule { "M","press" },viseme::Rule { "A","open" },
                 viseme::Rule { "O","purse" },viseme::Rule { "SIL" }];
    ok(viseme::bind(speech,cues,rules,["press","open","purse","blink"]));
    var face = Mesh {};
    features(face,float2 { 0.104,0.023 },0);
    var press: rig::Delta[>..] = [];
    var open: rig::Delta[>..] = [];
    var purse: rig::Delta[>..] = [];
    var blink: rig::Delta[>..] = [];
    capture(press,face,0.106,0.007);
    capture(open,face,0.091,0.09);
    capture(purse,face,0.05,0.065);
    capture(blink,face,0.104,0.023,1);
    let shapes = [MorphTarget { "press",press[..] },MorphTarget { "open",open[..] },
                  MorphTarget { "purse",purse[..] },MorphTarget { "blink",blink[..] }];
    var scene = Scene {};
    let mesh = add_mesh(scene,face);
    instance(scene,mesh,Transform {},Material { albedo:v(0.016,0.021,0.042) });
    var head = Mesh {};
    rounded_box(head,v(0.91,0.72,0.44),0.17,6);
    instance(scene,add_mesh(scene,head),Transform {},Material { albedo:v(0.91,0.83,0.64) });
    var times: f32[>..] = [];
    var values: f32[>..] = [];
    for frame in 121 {
        let t: f32 = frame/60.0;
        var weights: f32[4] = [0,0,0,max(0.0,1.0-abs(t-0.7)/0.08)];
        sample(weights,speech,t);
        times.push(t);
        values.append(weights);
    }
    let curves = [CurveTrack { 0,"weights",times[..],values[..] }];
    let err,index = save_morphs(scene,"build/dialogue.glb",mesh,shapes,[],curves,"Dialogue");
    assert(err.len == 0);
}

fn main() {
    save_dialogue();
    check_dialogue();
    check_timing();
    check_errors();
    print("dialogue cue tests passed");
}
