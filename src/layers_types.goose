namespace layers;
import .window;
import .types;

struct Passes {
    beauty: bool = true, depth: bool = true, normal: bool = true, emission: bool = true,
    object: bool = true, material: bool = true, pairs: i64 = 3,
}

// All arrays cover the data window only. For each kind of matte, the
// contiguous ranks of one pixel are float2 { converted ID, coverage }.
root struct Frame {
    width: i64 = 0, height: i64 = 0, area: Window = Window {},
    passes: Passes = Passes {}, transparent: bool = false,
    beauty: float3[>..] = [], depth: f32[>..] = [], normal: float3[>..] = [], emission: float3[>..] = [],
    coverage: f32[>..] = [],
    object_ranks: i64 = 0, material_ranks: i64 = 0,
    objects: float2[>..] = [], materials: float2[>..] = [],
    object_manifest: u8[>..] = [], material_manifest: u8[>..] = [],
}

fn single_matte(p: Passes) -> bool {
    p.object != p.material && !p.beauty && !p.depth && !p.normal && !p.emission
}

fn channels(p: Passes) -> i64 {
    var count = 0;
    if p.beauty { count += 4; }
    if p.depth { count++; }
    if p.normal { count += 3; }
    if p.emission { count += 3; }
    if p.object { count += 4*p.pairs; }
    if p.material { count += 4*p.pairs; }
    count
}

fn check(width: i64, height: i64, area: Window, p: Passes) -> const u8[:] {
    if width <= 0 || height <= 0 || width > 32768 || height > 32768 ||
       width*height > 33554432 || !valid_window(area,width,height) {
        return "invalid multilayer resolution or crop";
    }
    if p.pairs < 1 || p.pairs > 8 { return "expected 1 to 8 Cryptomatte pairs"; }
    let count = channels(p);
    if count == 0 { return "choose at least one layer"; }
    if count*area.width*area.height*4 > 536870912 {
        return "EXR exceeds 512 MiB of channels. Choose a crop, fewer layers or fewer matte pairs";
    }
    ""
}
