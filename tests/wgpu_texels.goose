// Three 2048-square RGB maps use 144 MiB as float3. Their decoded
// channel values can be represented exactly by a small lookup table.
import shot from "../src";

fn large_maps() {
    var s = Scene {};
    for c in [v(0.25,0.5,0.75),v(0.5,0.5,1),v(0,0.32,0.18)] {
        let start = s.texels.len;
        s.textures.push(Texture.Image { start,2048,2048,false });
        s.texels.resize(start+2048*2048,c);
    }
    assert(validate_textures(s) == "");
    let cfg = Render { width: 80,height: 56,spp: 1,bounces: 1 };
    assert(gpu_preview::wgpu_limits(s,cfg,Window { 0,0,80,56 }) == "");
    var maps: float4[>..] = [];
    var pixels: float3[>..] = [];
    gpu_preview::wgpu_maps(s,maps,pixels);
    assert(maps.len == 12 && pixels.len*12 <= 134217728);
}

fn main() {
    large_maps();
    print("WebGPU large texture upload passed");
}
