import shot from "../src";
import binary;

fn pool() -> water::Pool {
    water::Pool { center:v(0.35,0.64,-0.23),width:3.5,depth:3.6,columns:191,rows:201,
        mean_depth:0.11,damping:2.1,hz:120,drops:[water::Drop { 0.125,float2 { 0.35,-0.23 },0.235,-1.72 }] }
}

fn settings() -> water::Splash {
    water::Splash { burst:155,launch:1.55,decay:1.32 }
}

fn still() {
    var p = pool();
    let c = settings();
    var w = water::Whitewater {};
    var s = water::State {};
    p.drops.clear();
    let quiet = water::splash(w,s,p,c,0.56);
    assert(quiet.status == water::SplashStatus.Ok && quiet.impacts == 0 && quiet.peak == 0 && w.droplets.len == 0);
    p = pool();
    p.drops[0].speed = -c.threshold;
    assert(water::splash(w,s,p,c,0.25).impacts == 0 && w.droplets.len == 0);
    p.drops[0].speed = 2;
    p.barriers.push(water::Barrier { p.drops[0].center,float2 { 0.38,0.21 } });
    assert(water::splash(w,s,p,c,0.25).impacts == 0 && w.droplets.len == 0);
    p.barriers[0].center.x += 0.4;
    assert(water::splash(w,s,p,c,0.51).impacts == 1 && w.droplets.len > 0);
    for wet,i in s.wet { if !wet { assert(w.mask[i] == 0); } }
    for d in w.droplets { assert(water::open(p,d.position.x,d.position.z)); }
    p.drops[0].radius = 0.0001;
    assert(water::splash(w,s,p,c,0.28).impacts == 0);
}

fn appearance() {
    let p = pool();
    let c = settings();
    var w = water::Whitewater {};
    var s = water::State {};
    var plain = Mesh {};
    var sheet = Mesh {};
    assert(water::surface(plain,p,0.164));
    let r = water::splash_surface(sheet,w,s,p,c,0.164);
    assert(r.status == water::SplashStatus.Ok && r.emitted == 155 && r.clipped == 0 && r.peak > 0.72);
    assert(sheet.positions == plain.positions && sheet.normals == plain.normals && sheet.uvs == plain.uvs);
    assert(sheet.faces == plain.faces && sheet.colors.len == w.mask.len);
    var height: f32 = 0;
    var active: i64 = 0;
    var id: i64 = -1;
    for rgba,i in sheet.colors {
        let mask = w.mask[i];
        assert(mask >= 0 && mask <= 1 && rgba == (float4 { 1,1,1,mask }));
        if mask == 0 { continue; }
        height = max(height,abs(sheet.positions[i].y-p.center.y));
        active++;
        if mask > 0.2 && mask < 0.8 { id = i; }
    }
    assert(height > 0.012 && active > 80 && id >= 0);
    var scene = Scene {};
    let base = Material { albedo:v(0,0.11,0.16),roughness:0.18 };
    let foam = Material { albedo:v(0.76,0.96,1),roughness:0.75 };
    instance(scene,add_mesh(scene,sheet),Transform {},base);
    let exposed = add_material(scene,foam);
    assert(wear::bind(scene,0,exposed,wear::Mask { vertex:true,channel:ScalarChannel.Alpha }) == "");
    let n = sheet.normals[id];
    let pt = SamplePoint { sheet.positions[id],n,sheet.uvs[id],n,true,float2_0,sheet.colors[id] };
    let actual = sample_material(scene,scene.materials[scene.instances[0].material],pt);
    assert(distance(actual.albedo,lerp(base.albedo,foam.albedo,w.mask[id])) < 1e-6);
    assert(abs(actual.roughness-lerp(base.roughness,foam.roughness,w.mask[id])) < 1e-6);
    var disabled = Mesh {};
    var off = c;
    off.enabled = false;
    assert(water::splash_surface(disabled,w,s,p,off,0.164).status == water::SplashStatus.Ok);
    assert(disabled.positions == plain.positions && disabled.normals == plain.normals && disabled.uvs == plain.uvs);
    assert(disabled.faces == plain.faces && disabled.colors.len == 0 && w.mask.len == 0 && w.droplets.len == 0);
    var append = Mesh {};
    panel(append);
    let keep = float4 { 0.17,0.54,0.23,0.55 };
    assert(paint_vertex(append,0,keep));
    assert(water::splash_surface(append,w,s,p,c,0.164).status == water::SplashStatus.Ok);
    assert(append.colors[0] == keep && append.colors[id+4].w == sheet.colors[id].w);
}

fn replay() {
    let p = pool();
    let c = settings();
    var w = water::Whitewater {};
    var s = water::State {};
    let source = p.drops[0];
    let early = water::splash(w,s,p,c,source.time-0.0001);
    assert(early.impacts == 0 && early.peak == 0 && w.droplets.len == 0);
    let first = water::splash(w,s,p,c,source.time);
    assert(first.impacts == 1 && w.droplets.len == 155 && first.peak > 0.9);
    for d in w.droplets {
        let xz = float2 { d.position.x,d.position.z };
        assert(distance(xz,source.center) <= source.radius && d.position.y > p.center.y);
        assert(d.velocity.y > 0 && d.age == 0);
    }
    let initial = w.droplets[0];
    let fraction: f32 = 0.0061;
    let rise = water::splash(w,s,p,c,source.time+fraction);
    assert(rise.emitted == first.emitted && w.droplets[0].id == initial.id);
    let ballistic = initial.position+initial.velocity*fraction-v(0,0.5*p.gravity*fraction*fraction,0);
    assert(distance(w.droplets[0].position,ballistic) < 1e-6);
    var last: f32 = 1;
    var drops: i64 = 0;
    for tick in 17..181 {
        let t: f32 = tick*1.0/120;
        let r = water::splash(w,s,p,c,t);
        assert(r.status == water::SplashStatus.Ok && r.clipped == 0 && r.impacts == 1);
        assert(w.droplets.len+r.landed == r.emitted);
        for d in w.droplets {
            let y,wet = water::height(s,float2 { d.position.x,d.position.z });
            assert(wet && d.position.y-d.radius >= y-0.000001 && d.age < c.lifetime);
        }
        if w.droplets.len > 0 { drops = tick; }
        if t >= 0.93 { assert(r.peak <= last+1e-6); last = r.peak; }
        if t >= source.time+c.foam_lifetime { assert(r.peak == 0 && r.landed == 155); }
        if tick == 53 || tick == 122 || tick == 174 {
            let query = t+0.0025;
            let sequential = water::splash(w,s,p,c,query);
            var fresh = water::Whitewater {};
            var outside = water::State {};
            let direct = water::splash(fresh,outside,p,c,query);
            assert(direct == sequential && fresh.droplets == w.droplets && fresh.mask == w.mask);
            assert(outside.even == s.even && outside.odd == s.odd && outside.blend == s.blend);
            assert(water::splash(w,s,p,c,query) == direct && fresh.droplets == w.droplets && fresh.mask == w.mask);
        }
    }
    assert(drops > 80 && drops < 100);
    assert(water::splash(w,s,p,c,source.time) == first && w.droplets[0] == initial);
    var other = c;
    other.seed++;
    assert(water::splash(w,s,p,other,source.time).impacts == 1 && w.droplets[0] != initial);
    assert(water::splash(w,s,p,c,source.time) == first && w.droplets[0] == initial);
    print("last airborne tick ",drops," at ",s.hz," Hz, 155/155 landed, end mask ",last);
}

fn boundaries() {
    let c = water::Splash { burst:1 };
    var w = water::Whitewater {};
    var s = water::State {};
    var p = water::Pool { width:3,depth:3,columns:11,rows:11,hz:100,
        drops:[water::Drop { 0.15,float2_0,0.6,-1.7 }] };
    // Multiplying by the rate in f32 moves this exact tick forward,
    // and rounds the next float after 0.03 back to tick three.
    assert(water::splash(w,s,p,c,0.15).impacts == 1 && s.tick == 15 && s.first_drop == 15);
    p.drops[0].time = binary::f32_of_bits(binary::bits_of_f32(0.03)+1);
    assert(water::splash(w,s,p,c,0.03).impacts == 0 && s.tick == 3 && s.first_drop == 4);
    assert(water::splash(w,s,p,c,0.04).impacts == 1);

    p = water::Pool { columns:43,rows:43,mean_depth:0.11,damping:2.1,hz:120,
        drops:[water::Drop { 0.125,float2_0,0.235,-1.72 }] };
    let cfg = settings();
    assert(water::splash(w,s,p,cfg,1).landed == cfg.burst);
    var samples: f32[>..] = [];
    for spot in w.spots { samples.push(spot.start); }
    assert(samples.len == cfg.burst);
    for hit in samples {
        let previous = binary::f32_of_bits(binary::bits_of_f32(hit)-1);
        let before = water::splash(w,s,p,cfg,previous);
        assert(w.droplets.len+before.landed == before.emitted);
        let at = water::splash(w,s,p,cfg,hit);
        assert(w.droplets.len+at.landed == at.emitted && at.landed > before.landed);
    }
}

fn limits() {
    var p = pool();
    var c = settings();
    var w = water::Whitewater {};
    var s = water::State {};
    c.budget = 9;
    c.burst = 15;
    c.lifetime = 0.072;
    // Authored out of order. Concurrent impacts share live slots, and
    // the later one can reuse them after the first droplets expire.
    p.drops.push(water::Drop { 0.32,float2 { 0,0.21 },0.2,0.9 });
    p.drops.push(water::Drop { 0.13,float2 { 0,-0.42 },0.25,1.1 });
    let clipped = water::splash(w,s,p,c,0.15);
    assert(clipped.impacts == 2 && clipped.emitted == 9 && clipped.clipped == 21 && w.droplets.len == 9);
    let late = water::splash(w,s,p,c,0.34);
    assert(late.impacts == 3 && late.emitted == 18 && late.clipped == 27 && w.droplets.len == 9);
    for d in w.droplets { assert(d.source == 1); }
    c.budget = 0;
    let foam = water::splash(w,s,p,c,0.14);
    assert(foam.peak > 0 && w.droplets.len == 0 && foam.clipped == 30);
    c.budget = 65537;
    assert(water::splash(w,s,p,c,0.14).status == water::SplashStatus.Limit);
    c.budget = 8;
    c.decay = -1;
    var m = Mesh {};
    assert(water::splash_surface(m,w,s,p,c,0.14).status == water::SplashStatus.BadSettings);
    assert(m.positions.len == 0 && !water::coat(m,w));
    p.columns = 99999;
    assert(water::splash(w,s,p,settings(),0.14).status == water::SplashStatus.Limit);
    p.columns = 0;
    assert(water::splash(w,s,p,settings(),0.14).status == water::SplashStatus.BadPool);
}

fn main() {
    still();
    appearance();
    replay();
    boundaries();
    limits();
}
