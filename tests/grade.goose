import grade from "../src";

fn check_curves() {
    let patch = [float3 { -1.0, 0.0, 0.001 }, float3 { 0.0031308, 0.01, 0.05 },
                 float3 { 0.18, 0.5, 1.0 }, float3 { 2.0, 4.0, 8.0 }];
    let linear: u8[12] = [0,0,0, 1,3,13, 46,128,255, 255,255,255];
    let srgb: u8[12] = [0,0,3, 10,25,63, 118,188,255, 255,255,255];
    let aces: u8[12] = [0,0,1, 3,12,59, 141,206,232, 245,252,255];
    var out: u8[>..] = [];
    develop(patch, 4, 1, Grade {}, out);
    assert(out == aces);
    develop(patch, 2, 2, Grade { curve: Curve.SRGB }, out);
    assert(out == srgb);
    develop(patch, 1, 4, Grade { curve: Curve.Linear }, out);
    assert(out == linear);
    develop([float3 { 0.09, 0.25, 0.5 }], 1, 1, Grade { exposure: 2.0 }, out);
    assert(out == aces[6..9]);
    develop(patch, 4, 1, Grade { exposure: 0.0, bloom: 1.0 }, out);
    for byte in out { assert(byte == 0); }
}

// Test every byte transition on both sides, including the boundary
// between adjacent logarithmic lookup slots.
fn check_table() {
    var table: GradeStep[2048] = [GradeStep { 0.0, 0 }; 2048];
    for curve in [Curve.ACES, Curve.SRGB, Curve.Linear] {
        grade_table(curve, table);
        assert(grade_byte(-1.0, table) == 0 && grade_byte(65000.0, table) == 255);
        for i in 255 {
            let edge = grade_edge(i, curve);
            let before = binary::f32_of_bits(binary::bits_of_f32(edge)-1);
            assert(grade_byte(before, table) == i && grade_byte(edge, table) == i+1);
        }
    }
}

fn check_vignette() {
    var out: u8[>..] = [];
    let grade = Grade { curve: Curve.Linear, vignette: 0.5 };
    develop([float3_1; 9], 3, 3, grade, out);
    assert(out[0] == 128 && out[3] == 223 && out[12] == 255);
    for i in 27 { assert(out[i] == out[26-i]); }
    develop([float3_1], 1, 1, grade, out);
    assert(out[0] == 255);
}

fn check_bloom() {
    // A uniform colored frame stays uniform, including its borders.
    var out: u8[>..] = [];
    let field = [float3 { 0.8, 0.4, 0.2 }; 17*11];
    let grade = Grade { curve: Curve.Linear, exposure: 0.5, threshold: 0.1, bloom: 0.5 };
    develop(field, 17, 11, grade, out);
    for i in 17*11 {
        assert(out[3*i] == 140 && out[3*i+1] == 70 && out[3*i+2] == 35);
    }
    // A centered impulse produces a symmetric halo with no blue leak.
    var input = [float3_0; 21*17];
    let center = 8*21+10;
    input[center] = float3 { 8.0, 4.0, 0.0 };
    for radius in [4.0, 12.0, 60.0] {
        develop(input, 21, 17, Grade { curve: Curve.Linear, bloom: 1.0, bloom_radius: radius as f32 }, out);
        let x = 3*(center+1);
        assert(out[x] > 0 && out[x] >= out[x+1] && out[x+2] == 0);
        assert(out[x] >= out[x+3] && out[x+3] >= out[x+6]);
        for i in input.len { assert(out[3*i] == out[3*(input.len-i-1)]); }
    }
    assert(input[center] == float3 { 8.0, 4.0, 0.0 } && input[center+1] == float3_0);
    develop(input, 21, 17, Grade { threshold: 8.0, bloom: 2.0 }, out);
    assert(out[3*(center+1)] == 0);
    develop(input, 21, 17, Grade { bloom_radius: 0.0, bloom: 2.0 }, out);
    assert(out[3*(center+1)] == 0);
    develop([float3_1], 1, 1, grade, out);
    assert(out[0] == 179);
}

fn check_denoise() {
    var out: u8[>..] = [];
    var input = [float3_0; 7*5];
    for &p, i in input {
        p = if i%7 < 4 { float3_1 * (if i%2 == 0 { 0.47 } else { 0.53 }) }
            else { float3 { 0.0, 0.5, 1.0 } };
    }
    let grade = Grade { curve: Curve.Linear, denoise: 1.0 };
    develop(input, 7, 5, grade, out);
    for i in input.len {
        let p = 3*i;
        if i%7 < 4 {
            assert(out[p] > 120 && out[p] < 135);
            assert(out[p] == out[p+1] && out[p+1] == out[p+2]);
        } else {
            assert(out[p] == 0 && out[p+1] == 128 && out[p+2] == 255);
        }
    }
    develop(input, 7, 5, Grade { curve: Curve.Linear, denoise: 1.0, denoise_range: 0.0 }, out);
    assert(out[0] == 120 && out[3] == 135);
    var firefly = [float3_0; 9];
    firefly[4] = float3_1;
    develop(firefly, 3, 3, grade, out);
    assert(out[12] == 0);
    develop(firefly, 3, 3, Grade { denoise: 1.0, curve: Curve.Linear, despeckle: false }, out);
    assert(out[12] == 255);
    firefly[5] = float3_1;
    develop(firefly, 3, 3, grade, out);
    assert(out[12] == 255 && out[15] == 255);
    // A red impulse has too little total energy to stand out in the
    // brightness test. Preserve it when an adjacent pixel supports it.
    var red = [float3 { 0.25, 0.25, 0.25 }; 9];
    red[4].x = 0.59;
    develop(red, 3, 3, grade, out);
    assert(out[12] == 64 && out[13] == 64 && out[14] == 64);
    red[5].x = 0.59;
    develop(red, 3, 3, grade, out);
    assert(out[12] == 150 && out[15] == 150);
    // A single-channel peak along an edge must not pick up a halo.
    red[5] = float3_0;
    develop(red, 3, 3, grade, out);
    assert(out[12] == 150 && out[13] == 64 && out[14] == 64);
    develop([float3 { 0.0, 0.5, 1.0 }], 1, 1, grade, out);
    assert(out[0] == 0 && out[1] == 128 && out[2] == 255);
}

fn check_multiscale() {
    // Both sides of the split have equal energy and different chroma.
    // Set the split near the middle of a worker's strip.
    let w = 517;
    let h = 515;
    var src: float3[>..] = [];
    for i in w*h {
        let value: f32 = if i%2 == 0 { 0.43 } else { 0.57 };
        let p = if i%w < 281 { float3 { value,0,0 } } else { float3 { 0,value,0 } };
        src.push(p);
    }
    let single = Grade { curve: Curve.Linear, denoise: 0.95, denoise_range: 0.3 };
    var look = single;
    var a: u8[>..] = [];
    var b: u8[>..] = [];
    develop(src,w,h,single,a);
    develop(src,w,h,single,b,4);
    assert(a == b);
    let initial = abs((a[0] as i64)-128);
    look.denoise_passes = 3;
    develop(src,w,h,look,a);
    develop(src,w,h,look,b,4);
    assert(a == b && abs((a[0] as i64)-128) < initial);
    for i in w*h {
        let other = if i%w < 281 { 1 } else { 0 };
        assert(a[3*i+other] == 0 && a[3*i+2] == 0);
    }
    // A taller lattice than the image and a dark impulse on a smooth
    // background. Preserve a matching pair and respect the opt-out.
    look.denoise_passes = 5;
    develop([float3_1],1,1,look,a,4);
    assert(a == [255 as u8,255,255]);
    var spot = [float3_1; 25];
    spot[12] = float3_0;
    develop(spot,5,5,look,a);
    assert(a[36] >= 253 && spot[12] == float3_0);
    look.despeckle = false;
    develop(spot,5,5,look,a);
    assert(a[36] == 0);
    look.despeckle = true;
    spot[13] = float3_0;
    develop(spot,5,5,look,a);
    assert(a[36] == 0 && a[39] == 0);
    // Reuse a shared allocation after changing dimensions.
    look.denoise_passes = 2;
    develop(src,w,h,look,a,4);
    develop(src,w,h,look,b);
    assert(a == b);
    // Odd-height strips cross the sparse 4x4 filter lattice. Include
    // isolated bright pixels along the boundaries to exercise every pass.
    for &p,i in src {
        let v: f32 = ((i*271)%113)*0.004;
        p = float3 { v,0.5*v,1.0-v };
        if (i%287) == 0 { p.y = 3.0; }
    }
    let small = src[..331*177];
    for passes in [4,5] {
        look.denoise_passes = passes;
        develop(small,331,177,look,a,1,4);
        develop(small,331,177,look,b,4,4);
        assert(a == b);
    }
}

fn check_display_workers() {
    // Change the shared extent in both directions. Odd dimensions put
    // worker boundaries inside a page, including for a cropped frame.
    var src: float3[>..] = [];
    var serial: u8[>..] = [];
    var parallel: u8[>..] = [];
    for width in [527,1031,521] {
        let height = 509;
        src.clear();
        for i in width*height {
            let gain: f32 = (i%37)*0.041;
            src.push(float3 { gain, 0.9*gain, 0.2*gain });
        }
        let area = Window { 23,47,width,height };
        for look in [Grade { curve: Curve.SRGB }, Grade { vignette: 0.28 },
                     Grade { exposure: 1.4, bloom: 0.045, threshold: 1.15, vignette: 0.16 }] {
            develop(src,width,height,look,serial,1,1,area,width+40,height+60);
            develop(src,width,height,look,parallel,4,1,area,width+40,height+60);
            assert(serial == parallel);
        }
    }
}

fn main() {
    check_display_workers();
    check_curves();
    check_table();
    check_vignette();
    check_bloom();
    check_denoise();
    check_multiscale();
    print("grade tests passed");
}
