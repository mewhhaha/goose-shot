// Compare subpixel camera motion at identical exposure and count only
// the central specular region. Time full frames with a retained cache.
import shot from "../src";
import grooves from "../studies";
import os;

fn median(var samples: f64[17]) -> f64 {
    for i in 1..samples.len {
        var j = i;
        while j > 0 && samples[j] < samples[j-1] {
            swap(samples[j],samples[j-1]);
            j--;
        }
    }
    samples[8]
}

fn probe(s: Scene&, filtered: bool, samples: i64) -> f64,f64 {
    var world = World {};
    var tree = Tree {};
    var grid = ShadowGrid {};
    var shaders = Shading {};
    var state = frame_cache::State { world,tree,grid,shaders };
    var pixels: float3[>..] = [];
    var previous: f32[>..] = [];
    let cfg = Render { width:192,height:108,spp:samples,jobs:1,filter_gloss:filtered };
    grooves::move(s,0,false);
    let crop = if samples > 1 { Window { 64,36,64,36 } } else { Window {} };
    render_sample(state,s,cfg,pixels,crop,true,false);
    var values: f64[17] = [0;17];
    var mean: f64 = 0;
    var difference: f64 = 0;
    for frame in 17 {
        grooves::move(s,frame,false);
        let start = clock_ns();
        render_sample(state,s,cfg,pixels,crop,true,false);
        values[frame] = (clock_ns()-start)*1e-6;
        if filtered { assert(shaders.mip_report.reused); }
        for y in 36 {
            for x in 64 {
                let k = y*64+x;
                let id = if samples > 1 { k } else { (y+36)*192+64+x };
                let power = luminance(pixels[id]);
                mean += power;
                if frame == 0 { previous.push(power); }
                else {
                    difference += sq(power-previous[k]);
                    previous[k] = power;
                }
            }
        }
    }
    let brightness = mean/(17*64*36);
    let flicker = sqrt(difference/(16*64*36));
    let label = if filtered { "filtered" } else if samples == 1 { "bilinear" } else { "64 spp reference crop" };
    print(label," mean ",brightness," temporal RMS ",flicker," median ms ",median(values));
    return brightness,flicker;
}

fn main() {
    var s = Scene {};
    grooves::panel(s);
    var times: f64[17] = [0;17];
    var warm: f64[17] = [0;17];
    for i in 17 {
        var shaders = Shading {};
        let start = clock_ns();
        let stats = gloss::prepare(shaders,s);
        times[i] = (clock_ns()-start)*1e-6;
        let second = clock_ns();
        assert(gloss::prepare(shaders,s).reused);
        warm[i] = (clock_ns()-second)*1e-6;
        if i == 0 { print("mip chains ",stats.images," levels ",stats.levels," bytes ",stats.bytes); }
    }
    print("median build ms ",median(times)," verify ms ",median(warm));
    let reference,motion = probe(s,false,64);
    let old,raw = probe(s,false,1);
    let current,filtered = probe(s,true,1);
    assert(abs(current/reference-1) < 0.12 && filtered < raw*0.2 && filtered < motion+0.02);
}
