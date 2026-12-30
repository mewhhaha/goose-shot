import texture_io from "../src";

fn check_fixed_block() {
    var raw: u8[>..] = [];
    var stream: u8[>..] = [];
    var decoded: u8[>..] = [];
    // Vary the final bit count with 9-bit literals, overlapping copies and
    // suffixes either side of the 258-byte maximum match length.
    for n in 525 {
        stream.clear();
        decoded.clear();
        stream.append([0x78,0x01]);
        png::fixed(stream,raw);
        binary::write_u32be(stream,png::adler(raw));
        assert(png::inflate(stream,decoded,n));
        assert(raw == decoded);
        raw.push((150 + n%3 + n/260) as u8);
    }
}

fn check_inflate() {
    // Independent zlib level-9 encoding of (i % 7 * i % 5 + 1), i in 0..1800.
    // This uses a dynamic Huffman alphabet, unlike our fixed-code PNG writer.
    let z: u8[46] = [
        120,218,237,202,193,9,0,48,12,195,64,228,216,251,175,92,2,153,162,248,163,135,56,
        148,8,97,19,12,163,225,58,123,118,151,148,148,148,148,148,252,74,30,25,125,17,23,
    ];
    var result: u8[>..] = [];
    assert(png::inflate(z, result, 1800));
    for b,i in result { assert(b == (i % 7 * i % 5 + 1)); }
    result.clear();
    assert(!png::inflate(z, result, 1799));
    for n in z.len {
        result.clear();
        assert(!png::inflate(z[..n], result, 1800));
    }
}

fn check_png() {
    let path = "build/texture.png";
    var source: u8[>..] = [];
    var image: u8[>..] = [];
    var pixels: u8[>..] = [];
    for y in 128 {
        for x in 257 {
            source.push(x as! u8);
            source.push(y as! u8);
            source.push((x + y) as! u8);
        }
    }
    png::encode(image, 257, 128, source);
    assert(write_file(path, image));
    let w,h,error = load_rgb(path, pixels);
    assert(w == 257 && h == 128 && error == "" && pixels == source);
    image[52] ^= 1;
    assert(write_file(path, image));
    let bw,bh,bad = load_rgb(path, pixels);
    assert(bw == 0 && bh == 0 && bad != "" && pixels == source);

    // Hand-built Adam7 RGBA8, 2 by 2. The only occupied passes are
    // 1 (top left), 6 (top right), and 7 (the last row).
    let raw: u8[19] = [0,1,2,3,4,0,5,6,7,8,0,9,10,11,12,13,14,15,16];
    var z: u8[>..] = [120,1];
    png::stored(z, raw);
    binary::write_u32be(z, png::adler(raw));
    let table = png::crc_table();
    image.resize(8);
    png::chunk(image, table, "IHDR", [0,0,0,2,0,0,0,2,8,6,0,0,1]);
    png::chunk(image, table, "IDAT", z[..6]);
    png::chunk(image, table, "IDAT", z[6..]);
    png::chunk(image, table, "IEND", "");
    assert(write_file(path, image));
    let iw,ih,msg = load_rgb(path, pixels);
    assert(iw == 2 && ih == 2 && msg == "");
    let expected: u8[12] = [1,2,3,5,6,7,9,10,11,13,14,15];
    assert(pixels == expected);
    var rgba: u8[>..] = [];
    let rw,rh,issue = png::decode(image,rgba,true);
    assert(rw == 2 && rh == 2 && issue == "" && rgba.len == 16);
    for channel,i in rgba { assert(channel == i+1); }
    image.resize(8);
    png::chunk(image, table, "IHDR", [0,1,0,0,0,1,0,0,8,2,0,0,0]);
    assert(write_file(path, image));
    let ow,oh,oversized = load_rgb(path, pixels);
    assert(ow == 0 && oh == 0 && oversized != "" && pixels.len == 12);
}

// A two-pixel row. Check transparency separately from RGB conversion.
fn check_alpha(depth: u8, color: u8, raw: const u8[:], key: const u8[:], a: u8, b: u8) {
    var image: u8[>..] = [137,80,78,71,13,10,26,10];
    var z: u8[>..] = [120,1];
    png::stored(z,raw);
    binary::write_u32be(z,png::adler(raw));
    let table = png::crc_table();
    png::chunk(image,table,"IHDR",[0,0,0,2,0,0,0,1,depth,color,0,0,0]);
    if color == 3 { png::chunk(image,table,"PLTE",[120,130,140,150,160,170]); }
    if key.len > 0 { png::chunk(image,table,"tRNS",key); }
    png::chunk(image,table,"IDAT",z);
    png::chunk(image,table,"IEND","");
    var rgba: u8[>..] = [];
    let w,h,issue = png::decode(image,rgba,true);
    assert(issue == "" && w == 2 && h == 1 && rgba.len == 8);
    assert(rgba[3] == a && rgba[7] == b);
}

fn check_pnm() {
    let path = "build/texture.ppm";
    var data: u8[>..] = [];
    data.append("P6\n# test\n1 1\n65535\n");
    data.append([255,255,128,0,0,0]);
    assert(write_file(path, data));
    var pixels: u8[>..] = [];
    let w,h,error = load_rgb(path, pixels);
    let expected: u8[3] = [255,128,0];
    assert(w == 1 && h == 1 && error == "" && pixels == expected);
    assert(write_file(path, "P6\n1 1\n255\n\n #"));
    let tw,th,msg = load_rgb(path, pixels);
    assert(tw == 1 && th == 1 && msg == "" && pixels == "\n #");
    assert(write_file(path, "P6\n2 1\n255\n\n #"));
    let bw,bh,bad = load_rgb(path, pixels);
    assert(bw == 0 && bh == 0 && bad != "" && pixels == "\n #");

    var linear: float3[>..] = [];
    let pfm = "build/texture.pfm";
    data.clear();
    data.append("Pf\n1 2\n2.0\n");
    binary::write_f32be(data, 0.125);
    binary::write_f32be(data, 2.0);
    assert(write_file(pfm, data));
    let pw,ph,pm = load_hdr(pfm, linear);
    assert(pw == 1 && ph == 2 && pm == "");
    assert(linear[0] == float3_1 * 4.0 && linear[1] == float3_1 * 0.25);
    data.clear();
    data.append("PF\n1 1\n-1.0\n");
    binary::write_f32le(data, -0.5);
    binary::write_f32le(data, 0.125);
    binary::write_f32le(data, 4.0);
    assert(write_file(pfm, data));
    let lw,lh,lm = load_hdr(pfm, linear);
    assert(lw == 1 && lh == 1 && lm == "" && linear[0] == float3 { -0.5, 0.125, 4.0 });
    data[data.len - 1] = 0xff;
    data[data.len - 2] = 0xff;
    assert(write_file(pfm, data));
    let fw,fh,fm = load_hdr(pfm, linear);
    assert(fw == 0 && fh == 0 && fm != "" && linear.len == 1);
}

fn check_rgbe() {
    let path = "build/texture.hdr";
    var pixels: float3[>..] = [];
    var data: u8[>..] = [];
    data.append("#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y 1 +X 8\n");
    data.append([2,2,0,8, 136,128, 136,64, 8,0,32,64,96,128,160,192,224, 136,129]);
    assert(write_file(path, data));
    let w,h,error = load_hdr(path, pixels);
    assert(w == 8 && h == 1 && error == "");
    for p,i in pixels { assert(p == float3 { 1.0, 0.5, i * 0.25 }); }
    data[data.len - 2] = 137;
    assert(write_file(path, data));
    let bw,bh,bad = load_hdr(path, pixels);
    assert(bw == 0 && bh == 0 && bad != "" && pixels.len == 8);

    // Legacy RLE and nonstandard orientation.
    data.clear();
    data.append("#?RGBE\r\nFORMAT=32-bit_rle_rgbe\r\n\r\n-X 2 +Y 2\r\n");
    data.append([128,0,0,129, 1,1,1,1, 0,128,0,129, 0,0,128,130]);
    assert(write_file(path, data));
    let lw,lh,msg = load_hdr(path, pixels);
    assert(lw == 2 && lh == 2 && msg == "");
    assert(pixels[0] == float3 { 0,0,2 } && pixels[1] == float3 { 1,0,0 });
    assert(pixels[2] == float3 { 0,1,0 } && pixels[3] == float3 { 1,0,0 });
}

fn main() {
    check_inflate();
    check_fixed_block();
    check_png();
    check_alpha(1,3,[0,64],[91],91,255); // omitted palette alpha defaults to opaque
    check_alpha(2,0,[0,96],[0,2],255,0); // compare before expanding grayscale
    check_alpha(16,4,[0,5,8,7,9,1,0,230,4],[],7,230);
    // Both colors share their high bytes. A tRNS match needs all 16 bits.
    check_alpha(16,2,[0,1,2,3,4,5,6,1,2,3,4,5,7],[1,2,3,4,5,6],0,255);
    check_pnm();
    check_rgbe();
    print("texture input tests passed");
}
