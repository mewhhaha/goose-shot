import shot from "../src";
import flare from "../studies";
import os;

fn bake(effect: flare::Kind, path: const u8[:], still: const u8[:]) {
    let size = 128;
    let frames = 41;
    let fps = 20;
    var clip = volume::Clip {};
    assert(volume::begin(clip,size,size,frames,fps) == volume::Status.Ok);
    var field = volume::Field {};
    var image0 = volume::Layer {};
    var elapsed: f64 = 0;
    var max_bytes: i64 = 0;
    var samples: i64 = 0;
    var longest: i64 = 0;
    var light: f32 = 0;
    var transmittance: f32 = 1;
    var margin = size;
    for frame in frames {
        let start = clock_ns();
        let prep = flare::sample(field,effect,frame*1.0/fps);
        if prep.status != volume::Status.Ok { fail(volume::reason(prep.status)); }
        let r = volume::render(image0,field,flare::game_camera(),size,size);
        if r.status != volume::Status.Ok { fail(volume::reason(r.status)); }
        elapsed += (clock_ns()-start)*1e-6;
        max_bytes = max(max_bytes,r.bytes);
        samples = max(samples,r.samples);
        longest = max(longest,r.longest);
        for p,i in image0.pixels {
            let strength = max(p.x,max(p.y,p.z));
            light = max(light,strength);
            transmittance = min(transmittance,p.w);
            if frame == 0 || frame == frames-1 { assert(strength == 0 && p.w == 1); }
            if strength > 0.0001 || p.w < 0.9999 {
                let x = i%size;
                let y = i/size;
                margin = min(margin,min(min(x,size-1-x),min(y,size-1-y)));
            }
        }
        assert(volume::record(clip,image0) == volume::Status.Ok);
        if frame == 13 { assert(volume::save(still,image0) == ""); }
    }
    assert(light > 0 && transmittance < 1 && margin >= 2);
    assert(volume::save(path,clip) == "");
    print(path,"  ",elapsed/frames," ms/frame  samples ",samples,"  ray steps ",longest,
          "  field + layer bytes ",max_bytes,"  clip bytes ",clip.bytes.len,
          "  peak color ",light,"  minimum transmission ",transmittance,"  margin px ",margin);
}

fn main() {
    bake(flare::Kind.Smoke,"build/smoke.gsvol","build/smoke.exr");
    bake(flare::Kind.Flame,"build/flame.gsvol","build/flame.exr");
    bake(flare::Kind.Dust,"build/dust.gsvol","build/dust.exr");
}
