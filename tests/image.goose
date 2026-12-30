import image from "../src";

// Compare the packed row operation and Paeth tie breaks to scalar PNG rules.
fn check_predictors() {
    var row: u8[263] = [0;263];
    var prev: u8[263] = [0;263];
    var delta: u8[263] = [0;263];
    for a in 256 {
        for b in 263 {
            row[b] = a as u8;
            prev[b] = b as! u8;
        }
        png::delta(delta, row, prev);
        for v,b in delta { assert(v == row[b]-prev[b]); }
        for b in 256 {
            for c in [0, (a+b)/2, (2*a+b)/3, (a+2*b)/3, 127, 255] {
                let p = a+b-c;
                let da = abs(p-a);
                let db = abs(p-b);
                let dc = abs(p-c);
                let expected = if da <= db && da <= dc { a } else if db <= dc { b } else { c };
                assert(png::paeth(a as u8,b as u8,c as u8) == expected);
            }
        }
    }
}

fn check_png() {
    let table = png::crc_table();
    assert(png::crc32("123456789", table) == 0xcbf43926);
    assert(png::adler("Wikipedia") == 0x11e60398);
    var bytes: u8[>..] = [];
    assert(read_file("build/sample.png", bytes));
    let signature: u8[8] = [137,80,78,71,13,10,26,10];
    assert(bytes[..8] == signature);
    assert(bytes[12..16] == "IHDR");
    assert(binary::u32be(bytes, 16) == 3 && binary::u32be(bytes, 20) == 2);
    assert(bytes[24] == 8 && bytes[25] == 2);
    assert(bytes[37..41] == "sRGB" && bytes[50..54] == "IDAT");
    assert(bytes[bytes.len - 8..bytes.len - 4] == "IEND");

    var flat: u8[>..] = [];
    flat.resize(257 * 120 * 3, 10);
    assert(save_rgb("build/solid.png", 257, 120, flat) == "");
    bytes.clear();
    assert(read_file("build/solid.png", bytes));
    assert(bytes.len < 2000 && (bytes[56] & 7) == 3);
    var state: u32 = 123456;
    for &byte in flat {
        state ^= state << 13;
        state ^= state >> 17;
        state ^= state << 5;
        byte = state as! u8;
    }
    assert(save_rgb("build/noise.png", 257, 120, flat) == "");
    bytes.clear();
    assert(read_file("build/noise.png", bytes));
    // The random frame needs two stored blocks.
    assert(bytes[56] == 0 && binary::u16le(bytes, 57) == 65535);
    assert(bytes[61 + 65535] == 1);
}

fn check_linear() {
    var bytes: u8[>..] = [];
    assert(read_file("build/sample.exr", bytes));
    assert(binary::u32le(bytes, 0) == 20000630 && binary::u32le(bytes, 4) == 2);
    let offset = bytes.len - 2 * (8 + 8 + 3 * 12);
    let first = binary::u64le(bytes, offset) as i64;
    let second = binary::u64le(bytes, offset + 8) as i64;
    assert(first == offset + 16 && second == first + 44);
    assert(binary::u32le(bytes, first) == 0 && binary::u32le(bytes, first + 4) == 36);
    assert(binary::u32le(bytes, second) == 1 && binary::u32le(bytes, second + 4) == 36);
    // Planar B, G, R in scanline order. HDR and negative values survive.
    assert(binary::f32_of_bits(binary::u32le(bytes, first + 16)) == 8.0);
    assert(binary::f32_of_bits(binary::u32le(bytes, first + 24)) == 4.0);
    assert(binary::f32_of_bits(binary::u32le(bytes, first + 32)) == 2.0);
    assert(binary::f32_of_bits(binary::u32le(bytes, second + 36)) == -0.5);
    bytes.clear();
    assert(read_file("build/sample.pfm", bytes));
    assert(bytes[..12] == "PF\n3 2\n-1.0\n" && bytes.len == 84);
    assert(binary::f32_of_bits(binary::u32le(bytes, 12)) == 0.125);
    assert(binary::f32_of_bits(binary::u32le(bytes, 48)) == 2.0);
}

fn main() {
    let rgb: u8[18] = [255, 0, 0, 0, 255, 0, 0, 0, 255, 1, 2, 3, 0, 0, 0, 255, 255, 255];
    let hdr = [float3 { 2.0, 0.0, 0.0 }, float3 { 0.0, 4.0, 0.0 }, float3 { 0.0, 0.0, 8.0 },
               float3 { 0.125, 0.25, 0.5 }, float3 { -0.5, 0.0, 0.0 }, float3_1];
    assert(save_rgb("build/sample.png", 3, 2, rgb) == "");
    assert(save_rgb("build/sample.ppm", 3, 2, rgb) == "");
    assert(save_linear("build/sample.exr", 3, 2, hdr) == "");
    assert(save_linear("build/sample.pfm", 3, 2, hdr) == "");
    assert(save_rgb("build/sample.png", 0, 2, rgb) != "");
    assert(save_rgb("build/sample.png", 3, 2, rgb[..17]) != "");
    assert(save_rgb("build/sample.bmp", 3, 2, rgb) != "");
    assert(save_linear("build/sample.exr", 2, 2, hdr) != "");
    assert(save_linear("build/sample.jpg", 3, 2, hdr) != "");
    check_predictors();
    check_png();
    check_linear();
    var ppm: u8[>..] = [];
    assert(read_file("build/sample.ppm", ppm));
    assert(ppm[..11] == "P6\n3 2\n255\n" && ppm[11..] == rgb);
    print("image tests passed");
}
