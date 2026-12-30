import shot from "../src";

fn check_walk(clip: const events::Clip&, fps: i64) {
    var previous: i64 = -1;
    var counts: i64[3] = [0;3];
    var hits: events::Signal[>..] = [];
    // Absolute tick positions avoid drift from repeatedly rounding deltas.
    for step in (fps*5)+1 {
        let now = min(5*clip.duration-1,(step*clip.source.ticks_per_second)/fps);
        assert(events::poll(hits,clip,previous,now).len == 0);
        for hit in hits {
            assert(hit.tick > previous && hit.tick <= now);
            if hit.kind == events::Kind.Point {
                assert(hit.cycle == counts[hit.marker]);
                assert(hit.tick == hit.cycle*60+hit.marker*30);
                counts[hit.marker]++;
            }
            if hit.kind == events::Kind.Begin { counts[2]++; }
        }
        previous = now;
    }
    assert(counts == [5,5,5]);
}

fn save_walk(clip: const events::Clip&) {
    var scene = Scene {};
    var shoe = Mesh {};
    box(shoe,v(0.13,0.06,0.28));
    let mesh = add_mesh(scene,shoe);
    let steps = [at(v(-0.15,0,0)),at(v(0.15,0.2,0)),
                 at(v(-0.15,0.2,0)),at(v(0.15,0,0)),
                 at(v(-0.15,0,0)),at(v(0.15,0.2,0))];
    for i in 2 { instance(scene,mesh,steps[i],Material {}); }
    var times: f32[3] = [0.0;3];
    for t,i in [60,90,120] { times[i] = events::seconds(clip,t) as f32; }
    assert(times[0] == 0.0 && times[1] == 0.5 && times[2] == 1.0);
    assert(save_animation(scene,"build/walk.glb",times,steps,clip.name[..]).len == 0);
    assert(save_animation(scene,"build/walk.glb",times,steps,[0xff]).len > 0);
    assert(events::save(clip,"build/walk.events.json").len == 0);
}

fn check_tick(clip: const events::Clip&) {
    var hits: events::Signal[>..] = [];
    assert(events::poll(hits,clip,13,16).len == 0 && hits.len == 2);
    var enabled = false;
    for hit,i in hits {
        assert(hit.marker == 2 && hit.tick == i+14);
        if hit.kind == events::Kind.Begin { assert(!enabled); enabled = true; }
        if hit.kind == events::Kind.End { assert(enabled); enabled = false; }
    }
    assert(!enabled);
    // Inspect the frame in reverse order without dispatching more signals.
    assert(!events::active(clip,2,15) && events::active(clip,2,14));
    assert(!events::active(clip,2,13) && events::active(clip,2,74));
    assert(events::active(clip,0,60) && !events::active(clip,0,59));
    assert(hits.len == 2 && !enabled);
    assert(events::poll(hits,clip,60,60).len == 0 && hits.len == 0);
    assert(events::poll(hits,clip,59,180).len == 0 && hits.len == 9);
    assert(hits[0].cycle == 1 && hits[8].cycle == 3);
    assert(events::poll(hits,clip,59,180,8).len != 0 && hits.len == 0);
    assert(events::poll(hits,clip,18,11).len != 0);
    assert(events::poll(hits,clip,9007199254740990,9007199254740991).len == 0);
}

fn check_trim() {
    var clip = events::Clip {};
    let markers = [events::Marker { 20,"open",33 },events::Marker { 17,"ping" },
                   events::Marker { 4,"close",20 },events::Marker { 20,"bell" },
                   events::Marker { 20,"click" },events::Marker { 12,"invisible",17 },
                   events::Marker { 25,"out" },events::Marker { 26,"later" }];
    // The animation's first key is frame 17, the last frame 25.
    // Replaying the same keys at double rate halves the event times.
    let cut = events::Range { 17,25,24 };
    assert(events::bake(clip,"swing",markers,cut).len == 0);
    assert(events::seconds(clip,20) == 0.125);
    let fast = events::Range { 17,25,48 };
    assert(events::bake(clip,"swing",markers,fast).len == 0);
    assert(events::seconds(clip,20) == 0.0625 && clip.markers.len == 6);
    assert(clip.markers[0].end == 8 && clip.markers[2].tick == 0);
    var signals: events::Signal[>..] = [];
    assert(events::poll(signals,clip,-1,50).len == 0 && signals.len == 8);
    // Exits precede points, then entries. Ties within a kind use author order.
    let order = [1,2,2,3,4,0,0,5];
    for hit,i in signals { assert(hit.marker == order[i]); }
    assert(!events::active(clip,0,8) && events::active(clip,5,8));
    assert(events::poll(signals,clip,8,50).len == 0 && signals.len == 0);
    assert(events::bake(clip,"swing",markers,events::Range { 17,25,24,true }).len == 0);
    assert(events::poll(signals,clip,7,8).len == 0 && signals.len == 3);
    assert(signals[0].kind == events::Kind.End && signals[0].cycle == 0);
    assert(signals[1].kind == events::Kind.Point && signals[1].cycle == 1);
    assert(signals[2].kind == events::Kind.Begin && signals[2].cycle == 1);
    assert(events::bake(clip,"swing",markers,events::Range { 0,1,0 }).len != 0);
    assert(events::bake(clip,"swing",[events::Marker { 0,"bad",0 }],cut).len != 0);
    assert(events::bake(clip,"swing",[events::Marker { 0,"" }],cut).len != 0);
    let bad = events::Marker { 0,"bad",-1,[0xff] };
    assert(events::bake(clip,"swing",[bad],cut).len != 0);
    assert(clip.duration == 8 && clip.source.looping);
    assert(events::bake(clip,"empty",[],cut).len == 0);
    assert(events::poll(signals,clip,-1,1000000000).len == 0 && signals.len == 0);
}

fn main() {
    var clip = events::Clip {};
    let cues = [events::Marker { 60,"left" },events::Marker { 90,"right" },
                events::Marker { 74,"hit",75,"steel \"edge\"\n" },events::Marker { 120,"left" }];
    assert(events::bake(clip,"walk",cues,events::Range { 60,120,60,true }).len == 0);
    assert(clip.markers.len == 3);
    check_walk(clip,15);
    check_walk(clip,144);
    check_tick(clip);
    check_trim();
    save_walk(clip);
    print("animation event tests passed");
}
