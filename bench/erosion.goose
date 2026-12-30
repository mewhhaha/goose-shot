import shot from "../src";
import os;

fn initialize(f: terrain::Field&, size: i64) {
    let step: f32 = 128.0/(size-1);
    let g = terrain::Grid { size,size,float3_0,float2 { step,step } };
    let r = terrain::Relief { seed: 351, amplitude: 12, wavelength: 32, octaves: 4 };
    assert(terrain::build(f,g,r) == "");
    for &h,i in f.heights { h += 0.1*step*(size-1-i/size); }
}

fn measure(f: terrain::Field&, samples: erosion::Sample[>..]&, size: i64, tile: i64) -> f64 {
    let p = erosion::Model { seed: 284, steps: 24, thermal_steps: 6, rain: 0.03 };
    var times: f64[3] = [0;3];
    for run in 4 {
        initialize(f,size);
        let start = clock_ns();
        let stats,err = erosion::solve(f,samples,p,[],tile);
        let elapsed = (clock_ns()-start)/1000000.0;
        assert(err == "" && stats.eroded > 0 && (tile == 0 || stats.exchanged > 0));
        if run > 0 { times[run-1] = elapsed; }
    }
    if times[1] < times[0] { swap(times[1],times[0]); }
    if times[2] < times[1] { swap(times[2],times[1]); }
    return max(times[0],times[1]);
}

fn main() {
    let a = args();
    let size = if a.len > 1 && a[1] == "257" { 257 } else { 129 };
    var whole = terrain::Field {};
    var tiles = terrain::Field {};
    var first: erosion::Sample[>..] = [];
    var second: erosion::Sample[>..] = [];
    let global_ms = measure(whole,first,size,0);
    let tiled_ms = measure(tiles,second,size,32);
    var error: f32 = 0;
    for h,i in whole.heights {
        error = max(error,abs(h-tiles.heights[i]));
        assert(first[i] == second[i]);
    }
    print(size," square, ",erosion::bytes(size,size)," payload bytes, ",global_ms,
          " ms whole, ",tiled_ms," ms tiled, ",error," maximum height difference");
    assert(error == 0);
}
