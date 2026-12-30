import shot from "../src";
import binary;

fn plate(s: Scene&) {
    var m = Mesh {};
    rectangle(m,float3_0,v(2,0,0),v(0,2,0));
    // Give this mesh a nonzero vertex and face base.
    add_mesh(s,m);
    instance(s,add_mesh(s,m),Transform {},Material { albedo: rgb(0.7),roughness: 0.9 });
    s.camera = Camera { eye: v(0,0,3),aim: float3_0,ortho_height: 2 };
}

fn wet() -> marks::Brush {
    let paint = decal::Paint { color: rgb(0.1),color_mix: 1,roughness: 0.1,roughness_mix: 1 };
    marks::Brush {
        projector: decal::Projector { receiver: 0, size: float2 { 0.5,0.5 },paint: paint },
        color: marks::Fade { 0.25,1 }, roughness: marks::Fade { 0.25,0.5 },
    }
}

fn close(a: float3, b: float3) { assert(distance(a,b) < 0.000002); }

fn pixel(s: const Scene&, pass: Pass, x: i64 = 20, y: i64 = 20) -> float3 {
    var image: float3[>..] = [];
    let cfg = Render { width: 41,height: 41,spp: 1,pass: pass };
    render(s,cfg,image);
    image[41*y+x]
}

fn drying() {
    var s = Scene {};
    plate(s);
    var history = marks::Track {};
    var layer = marks::Layer {};
    var brush = wet();
    let dry = s.materials[0];
    let position = s.positions[4];
    let normal = s.normals[4];
    for i in 12 { assert(marks::stamp(history,s,8400000000,1,brush) == ""); }
    assert(history.events.len == 1 && history.samples.len == 1);
    assert(marks::stamp(history,s,8400000000,2,brush) != "");
    for t in [0.0,1.0,1.5,1.75,2.25,1.5,3.0,1.0,0.5] {
        let age = t-1;
        let result = marks::seek(s,layer,history,t as f32);
        assert(result.error == "" && result.discarded == 0 && result.active == s.decals.len);
        if age < 0 || age >= 1.25 {
            assert(result.active == 0 && result.future+result.expired == 1);
            assert(pixel(s,Pass.Albedo) == dry.albedo);
            assert(pixel(s,Pass.Roughness) == rgb(dry.roughness));
        } else {
            assert(result.active == 1 && layer.active[0].key.event == 8400000000);
            let color: f32 = if age == 0 { 0.1 } else if age == 0.5 { 0.19375 } else { 0.4 };
            let rough: f32 = if age == 0 { 0.1 } else if age == 0.5 { 0.5 } else { 0.9 };
            close(pixel(s,Pass.Albedo),rgb(color));
            close(pixel(s,Pass.Roughness),rgb(rough));
            close(pixel(s,Pass.Albedo,26),dry.albedo);
        }
        assert(s.materials[0] == dry && s.positions[4] == position && s.normals[4] == normal);
    }
    brush.projector.paint.metallic_mix = 0.8;
    brush.projector.paint.emission_mix = 0.4;
    brush.projector.paint.normal_mix = 0.7;
    brush.detail = marks::Fade { 1.5,0 };
    assert(marks::stamp(history,s,3,4,brush) == "");
    assert(marks::seek(s,layer,history,5.25).active == 1);
    let paint = s.decals[0].paint;
    assert(paint.color_mix == 0 && paint.roughness_mix == 0 && paint.normal_mix == 0.7 &&
           paint.metallic_mix == 0.8 && paint.emission_mix == 0.4);
    assert(marks::seek(s,layer,history,5.5).expired == 2);
}

fn boundaries() {
    var s = Scene {};
    plate(s);
    // Decimal steps can fall on either side of the mathematically exact
    // endpoint. A pause must neither shift nor duplicate the contact.
    let path = [marks::Knot { 0,float3_0 },marks::Knot { 1,v(1,0,0) },
                marks::Knot { 3,v(1,0,0) },marks::Knot { 4,v(1,1,0) }];
    for n in [10,100] {
        var track = marks::Track {};
        assert(marks::stroke(track,s,1,wet(),path,1.0/n) == "");
        assert(track.samples.len == 2*n+1);
        assert(track.samples[n].knot.time == 1 && track.samples[n].knot.center == path[1].center);
        assert(track.samples[2*n].knot.time == 4 && track.samples[2*n].knot.center == path[3].center);
    }

    // A hard cut is inclusive at birth and exclusive at its end. Check
    // the immediately preceding f32 timestamp in both rounding directions.
    for interval in [float2 { 1,0.3 },float2 { 0.12,0.13 }] {
        var track = marks::Track {};
        var layer = marks::Layer {};
        var brush = wet();
        brush.color = marks::Fade { interval.y,0 };
        brush.roughness = brush.color;
        let end = interval.x+interval.y;
        let prev = binary::f32_of_bits(binary::bits_of_f32(end)-1);
        assert(marks::stamp(track,s,1,1e9,brush) == "invalid mark lifetime");
        assert(marks::stamp(track,s,1,interval.x,brush) == "");
        assert(marks::seek(s,layer,track,prev).active == 1);
        assert(marks::seek(s,layer,track,end).expired == 1);
    }
}

fn budgets() {
    var s = Scene {};
    plate(s);
    var track = marks::Track { first_id: 500 };
    var layer = marks::Layer {};
    let brush = wet();
    var authored = brush.projector;
    authored.id = 19;
    assert(decal::place(s,authored) == "");
    for t,id in [0.25,0.75,0.125,0.5,0.5] {
        assert(marks::stamp(track,s,id,t as f32,brush) == "");
    }
    let report = marks::seek(s,layer,track,1,2);
    assert(report.error == "" && report.active == 2 && report.discarded == 3 && report.expired == 0);
    assert(layer.active[0].key.event == 1 && layer.active[1].key.event == 4);
    assert(layer.discarded == [marks::Key { 3,0 },marks::Key { 0,0 },marks::Key { 2,0 }]);
    assert(s.decals.len == 3 && s.decals[0] == authored && s.decals[1].id == 501 && s.decals[2].id == 504);
    assert(marks::seek(s,layer,track,0.125,1).active == 1 && s.decals[1].id == 502);
    assert(marks::seek(s,layer,track,0.75,0).discarded == 5 && s.decals == [authored]);
    // The conflict is last in the batch. Roll back earlier placements too.
    var other = authored;
    other.id = 501;
    assert(decal::place(s,other) == "");
    assert(marks::seek(s,layer,track,0.125,1).active == 1);
    let old = s.decals[2];
    let conflict = marks::seek(s,layer,track,1);
    assert(conflict.error != "" && conflict.failed.event == 1 && s.decals == [authored,other,old]);
    assert(layer.active.len == 1 && layer.active[0].key.event == 2);
    s.decals[2].opacity = 0.2;
    assert(marks::seek(s,layer,track,0).error != "" && s.decals[2].opacity == 0.2);
    s.decals[2] = old;
    assert(marks::clear(s,layer).error == "" && s.decals == [authored,other]);
    assert(marks::seek(s,layer,track,-1).error != "");
    assert(marks::seek(s,layer,track,0,1025).error != "");
    var tiny = marks::Track { first_id: 2147483647 };
    assert(marks::stamp(tiny,s,1,0,brush) == "");
    assert(marks::stamp(tiny,s,2,1,brush) != "");
    assert(marks::seek(s,layer,tiny,0).active == 1 && s.decals[2].id == 2147483647);
}

fn full_layer() {
    var s = Scene {};
    plate(s);
    instance(s,1,Transform {},Material {});
    var track = marks::Track {};
    var layer = marks::Layer {};
    var brush = wet();
    // The same projector ID on another receiver is independent.
    var manual = brush.projector;
    manual.receiver = 1;
    manual.id = track.first_id;
    assert(decal::place(s,manual) == "");
    for i in 1024 {
        brush.projector.receiver = (i%2) as i32;
        brush.projector.order = ((i*827)%251-125) as i32;
        assert(marks::stamp(track,s,i,0,brush) == "");
    }
    for limit in [1024,73,1024,0] {
        let r = marks::seek(s,layer,track,0.4,limit);
        assert(r.error == "" && r.active == limit && r.discarded == 1024-limit);
        assert(s.decals.len == limit+1 && decal::validate_stack(s) == "");
        assert(s.decals[decal::find(s,1,manual.id)] == manual);
    }
}

fn bind() {
    var s = Scene {};
    plate(s);
    var track = marks::Track {};
    var layer = marks::Layer {};
    var brush = wet();
    let w = v(0.25,0.5,0.25);
    for weights in [v(0,0,0),v(-1,1,1),v(1,1,1)] {
        assert(marks::pin(track,s,10,0,brush,0,weights) != "");
    }
    assert(marks::pin(track,s,10,0,brush,2,w) != "");
    assert(marks::pin(track,s,10,0,brush,0,w) == "");
    brush.follow = true;
    brush.projector.center = v(0,-0.5,0.04);
    assert(marks::stamp(track,s,11,0,brush) == "");
    assert(marks::seek(s,layer,track,0).active == 2);
    for p in s.decals { close(p.center,v(0,-0.5,0)); }
    close(pixel(s,Pass.Albedo,20,30),rgb(0.1));
    // Pull one corner up and towards the camera. The anchor follows
    // barycentric coordinates, the up vector follows the long edge.
    s.positions[6] += v(0.8,0.4,0.5);
    s.instances[0].transform = at(v(0.25,0.5,0));
    assert(marks::seek(s,layer,track,0.1).active == 2);
    for p in s.decals {
        close(p.center,v(0.2,-0.4,0.125));
        close(p.outward,unit(v(0,-0.5,2.4)));
        close(p.up,unit(v(0.8,2.4,0.5)));
    }
    close(pixel(s,Pass.Albedo,29,18),rgb(0.1));
    close(pixel(s,Pass.Albedo,20,30),rgb(0.7));
    let before = s.decals[0];
    let face = s.faces[2];
    s.faces[2] = int3 { face.y,face.z,face.x };
    let failed = marks::seek(s,layer,track,0.5);
    assert(failed.error == "mark receiver changed triangle binding" && failed.failed.event == 11);
    assert(s.decals[0] == before && layer.active.len == 2);
    s.faces[2] = int3 { -2147483648,face.y,face.z };
    assert(marks::seek(s,layer,track,0.5).error != "");
    s.faces[2] = face;
    s.instances[0].mesh = 0;
    assert(marks::seek(s,layer,track,0.5).error != "");
    s.instances[0].mesh = 1;
    s.positions[6] = s.positions[4];
    assert(marks::seek(s,layer,track,0.5).error != "");
}

fn slide() {
    var s = Scene {};
    plate(s);
    var track = marks::Track {};
    var dense = marks::Track {};
    var layer = marks::Layer {};
    var brush = wet();
    brush.follow = true;
    brush.color = marks::Fade { 4,0 };
    brush.projector.size = float2 { 0.25,0.25 };
    let a = marks::Knot { 0,v(-0.75,0,0),1 };
    let b = marks::Knot { 1,v(0.75,0,0),0.5 };
    let row = [a,b];
    assert(marks::stroke(track,s,10,brush,row,0.125) == "");
    assert(marks::stroke(track,s,10,brush,row,0.125) == "");
    var keys: marks::Knot[>..] = [];
    for i in 49 {
        let t: f32 = i/48.0;
        keys.push(marks::Knot { t,v(1.5*t-0.75,0,0),1-0.5*t });
    }
    assert(marks::stroke(dense,s,10,brush,keys,0.125) == "");
    assert(track.events.len == 1 && track.samples.len == 13 && dense.samples.len == track.samples.len);
    for sample,i in track.samples {
        let k = dense.samples[i].knot;
        close(sample.knot.center,k.center);
        assert(abs(k.time-sample.knot.time) < 1e-6 && abs(k.intensity-sample.knot.intensity) < 1e-6);
        if i > 0 { assert(distance(sample.knot.center,track.samples[i-1].knot.center) == 0.125); }
    }
    assert(track.samples[0].binding.face == 0 && track.samples[12].binding.face == 1);
    assert(marks::seek(s,layer,track,0.5).active == 7 && s.decals[6].opacity == 0.75);
    assert(marks::seek(s,layer,track,1).active == 13);
    var pixels: float3[>..] = [];
    let cfg = Render { width: 81,height: 81,spp: 1,pass: Pass.Albedo };
    render(s,cfg,pixels);
    for i in 10..71 { assert(pixels[40*81+i].x < 0.5); }
    // A turn and a pause do not reset the accumulated distance.
    let corner = [a,marks::Knot { 0.1,v(-0.6875,0,0) },marks::Knot { 0.6,v(-0.6875,0,0) },
                  marks::Knot { 0.8,v(-0.6875,0.25,0),1,v(0,0,1),v(1,0,0) }];
    assert(marks::stroke(track,s,1,brush,corner,0.125) == "");
    assert(track.samples.len == 17);
    close(track.samples[14].knot.center,v(-0.6875,0.0625,0));
    close(track.samples[14].knot.up,unit(v(1,3,0)));
    assert(abs(track.samples[14].knot.time-0.65) < 1e-6);
    close(track.samples[16].knot.center,corner[3].center);
    for j in 1..track.timeline.len { assert(marks::earlier(track,track.timeline[j-1],track.timeline[j])); }
    for spacing in [-1.0,0.126,1e-9] { assert(marks::stroke(track,s,11,brush,row,spacing as f32) != ""); }
    assert(marks::stroke(track,s,11,brush,[a,a]) != "");
    assert(marks::stroke(track,s,11,brush,[a,marks::Knot { 1,v(1.2,0,0) }]) != "");
    assert(marks::stroke(track,s,11,brush,[a,marks::Knot { 1,b.center,2 }]) != "");
    assert(marks::stroke(track,s,11,brush,[a,marks::Knot { 1,b.center,1,v(0,0,-1) }],0.125) != "");
    assert(marks::stroke(track,s,10,brush,keys,0.125) != "");
    brush.color = marks::Fade { 0,0 };
    assert(marks::stamp(track,s,11,0,brush) != "");
    assert(track.samples.len == 17 && track.events.len == 2);
}

fn contacts() {
    var state = rigid::State {};
    let ball = rigid::Body { shape: rigid::Shape.Sphere { 0.25 },position: v(0.5,0.25,0) };
    assert(rigid::solve(state,[ball],rigid::Config {},1.0/120));
    assert(state.contacts.len == 1);
    let hit,error = marks::touch(state,0,1,0,99,v(0,0,-1),0.8);
    assert(error == "" && hit.normal == v(0,1,0) && hit.time == 1.0/120);
    close(hit.position,v(0.5,0,0));
    let opposite,e = marks::touch(state,0,0,0,10,v(0,0,-1));
    assert(e == "" && opposite.normal == -hit.normal);
    let invalid,bad = marks::touch(state,0,2,0,99,v(0,0,-1));
    assert(bad != "");
    var s = Scene {};
    var mesh = Mesh {};
    plane(mesh,3,3);
    instance(s,add_mesh(s,mesh),Transform { scale: v(2,1,1) },Material {});
    var track = marks::Track {};
    var layer = marks::Layer {};
    let brush = wet();
    assert(marks::contact(track,s,hit,brush) == "");
    assert(marks::contact(track,s,hit,brush) == "");
    s.instances[0].transform.translation = v(-1,0,0);
    assert(marks::seek(s,layer,track,0).future == 1);
    assert(marks::seek(s,layer,track,hit.time).active == 1);
    let p = s.decals[0];
    close(p.center,v(0.25,0,0));
    assert(p.up == v(0,0,-1) && p.opacity == 0.8);
}

var fixture = marks::Track {};
var managed = marks::Layer {};

// Replay registrations even on shutter subsamples. Both the local
// positions and instance pose vary over the exposure.
fn draw(s: Scene&, f: Frame) {
    plate(s);
    var brush = wet();
    brush.follow = true;
    assert(marks::stamp(fixture,s,10,0.125,brush) == "");
    assert(fixture.samples.len == 1 && fixture.events.len == 1);
    for &p in s.positions[4..] { p.x += f.time*(0.25+0.125*p.y); }
    s.instances[0].transform.translation.y = f.time*0.25;
    let report = marks::seek(s,managed,fixture,f.time);
    assert(report.error == "" && report.active == s.decals.len);
}

// The CLI keeps output frame numbers increasing. Scrub backwards within
// one process too, including a return to the same subframe.
fn rewind() {
    var s = Scene {};
    var pixels: float3[>..] = [];
    var reference: float3[>..] = [];
    let cfg = Render { width: 41,height: 41,spp: 1,pass: Pass.Albedo };
    for pass in 2 {
        for j in 32 {
            let i = if pass == 0 { j } else { 31-j };
            clear_scene(s);
            draw(s,Frame { i/4,(i+0.5)/16,4,8,[] });
            render(s,cfg,pixels);
            if pass == 0 { reference.append(pixels); }
            else { assert(reference[i*pixels.len..(i+1)*pixels.len] == pixels); }
        }
    }
}

fn main() {
    if args().len > 1 { film(Film { title: "Wet print",frames: 8,fps: 4 },draw); return; }
    drying();
    boundaries();
    budgets();
    full_layer();
    bind();
    slide();
    contacts();
    rewind();
    print("contact marks, drying, budgets, receiver bindings and stroke spacing passed");
}
