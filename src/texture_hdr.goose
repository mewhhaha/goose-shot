namespace texture_file;
import .format_path;
import binary;
import vec;

// PPM and PFM share a token-based ASCII header. Comments are allowed before
// tokens. Only consume one separator at the boundary with binary pixels.
fn word(data: const u8[:], at: i64&) -> const u8[:] {
    while at < data.len {
        if data[at] == '#' {
            while at < data.len && data[at] != '\n' && data[at] != '\r' { at++; }
        } else if is_space(data[at]) { at++; }
        else { break; }
    }
    let start = at;
    while at < data.len && !is_space(data[at]) && data[at] != '#' { at++; }
    return data[start..at];
}

fn separator(data: const u8[:], at: i64&) -> bool {
    if at >= data.len || !is_space(data[at]) { return false; }
    if data[at] == '\r' && at + 1 < data.len && data[at + 1] == '\n' { at++; }
    at++;
    return true;
}

fn ppm(data: const u8[:], pixels: u8[>..]&) -> i64, i64, const u8[:] {
    var at = 0;
    if word(data, at) != "P6" { return 0,0,"expected a binary P6 PPM"; }
    let w, ow = parse_int(word(data, at));
    let h, oh = parse_int(word(data, at));
    let peak, op = parse_int(word(data, at));
    if !ow || !oh || !op || !file_format::texture_size(w,h) ||
       peak < 1 || peak > 65535 || !separator(data, at) {
        return 0,0,"invalid PPM header or dimensions";
    }
    let step = if peak <= 255 { 1 } else { 2 };
    if data.len - at != 3 * step * w * h { return 0,0,"invalid PPM payload length"; }
    if peak == 255 { pixels.append(data[at..]); }
    else {
        for i in 3 * w * h {
            let value: i64 = if step == 1 { data[at] } else { binary::u16be(data, at) };
            if value > peak { return 0,0,"PPM sample exceeds the declared maximum"; }
            pixels.push(((value * 255 + peak / 2) / peak) as u8);
            at += step;
        }
    }
    return w,h,"";
}

fn read_sample(data: const u8[:], at: i64, little: bool) -> f32 {
    let bits = if little { binary::u32le(data, at) } else { binary::u32be(data, at) };
    return binary::f32_of_bits(bits);
}

fn pfm(data: const u8[:], pixels: float3[>..]&) -> i64, i64, const u8[:] {
    var at = 0;
    let kind = word(data, at);
    if kind != "PF" && kind != "Pf" { return 0,0,"expected a PF or Pf header"; }
    let w, ow = parse_int(word(data, at));
    let h, oh = parse_int(word(data, at));
    let scale, os = parse_flt(word(data, at));
    if !ow || !oh || !os || !file_format::texture_size(w,h) || !is_finite(scale) ||
       scale == 0.0 || abs(scale) > 3.4028234663852886e38 || !separator(data, at) {
        return 0,0,"invalid PFM header or dimensions";
    }
    let step = if kind == "PF" { 12 } else { 4 };
    if data.len - at != w * h * step { return 0,0,"invalid PFM payload length"; }
    let little = scale < 0.0;
    let factor = abs(scale) as f32;
    if factor == 0.0 { return 0,0,"PFM scale is below the float32 range"; }
    for y in h {
        var i = at + (h - 1 - y) * w * step;
        for x in w {
            let r = read_sample(data, i, little);
            let g = if step == 4 { r } else { read_sample(data, i + 4, little) };
            let b = if step == 4 { r } else { read_sample(data, i + 8, little) };
            let color = float3 { r,g,b } * factor;
            if !is_finite(color.x) || !is_finite(color.y) || !is_finite(color.z) {
                return 0,0,"non-finite PFM pixel";
            }
            pixels.push(color);
            i += step;
        }
    }
    return w,h,"";
}

fn line(data: const u8[:], at: i64&) -> const u8[:] {
    let start = at;
    while at < data.len && data[at] != '\n' && data[at] != '\r' { at++; }
    let result = data[start..at];
    if at < data.len { separator(data, at); }
    return result;
}

fn axis(tag: const u8[:]) -> bool {
    tag == "-Y" || tag == "+Y" || tag == "-X" || tag == "+X"
}

// Old Radiance files stored RGBE quadruples directly. A (1,1,1,N) token
// repeats the previous pixel and successive tokens contribute higher bytes.
fn legacy_row(data: const u8[:], at: i64&, row: u8[:]) -> bool {
    var i = 0;
    var shift = 0;
    while i < row.len {
        if at + 4 > data.len { return false; }
        if data[at] == 1 && data[at + 1] == 1 && data[at + 2] == 1 {
            if i == 0 || shift > 24 { return false; }
            let count = (data[at + 3] as i64) << shift;
            if count > (row.len - i) / 4 { return false; }
            for j in count {
                for k in 4 { row[i + k] = row[i - 4 + k]; }
                i += 4;
            }
            shift += 8;
        } else {
            for k in 4 { row[i + k] = data[at + k]; }
            shift = 0;
            i += 4;
        }
        at += 4;
    }
    return true;
}

fn rgbe_row(data: const u8[:], at: i64&, row: u8[:]) -> bool {
    let width = row.len / 4;
    if at + 4 > data.len { return false; }
    if width < 8 || width > 32767 || data[at] != 2 || data[at + 1] != 2 || data[at + 2] >= 128 {
        return legacy_row(data, at, row);
    }
    if binary::u16be(data, at + 2) != width { return false; }
    at += 4;
    for c in 4 {
        var x = 0;
        while x < width {
            if at >= data.len { return false; }
            let code: i64 = data[at];
            at++;
            let count = if code > 128 { code - 128 } else { code };
            if count == 0 || x + count > width { return false; }
            if code > 128 {
                if at >= data.len { return false; }
                let value = data[at];
                at++;
                for i in count { row[(x + i) * 4 + c] = value; }
            } else {
                if at + count > data.len { return false; }
                for i in count { row[(x + i) * 4 + c] = data[at + i]; }
                at += count;
            }
            x += count;
        }
    }
    return true;
}

fn radiance(data: const u8[:], pixels: float3[>..]&) -> i64, i64, const u8[:] {
    var at = 0;
    let magic = line(data, at);
    if magic != "#?RADIANCE" && magic != "#?RGBE" { return 0,0,"invalid Radiance HDR signature"; }
    var rgbe = false;
    loop {
        if at >= data.len { return 0,0,"incomplete Radiance HDR header"; }
        let entry = line(data, at);
        if entry.len == 0 { break; }
        if starts_with(entry, "FORMAT=") { rgbe = entry == "FORMAT=32-bit_rle_rgbe"; }
    }
    if !rgbe { return 0,0,"expected Radiance 32-bit_rle_rgbe"; }
    let size = line(data, at);
    var index = 0;
    let major = word(size, index);
    let lines, ol = parse_int(word(size, index));
    let minor = word(size, index);
    let length, os = parse_int(word(size, index));
    if !axis(major) || !axis(minor) || major[1] == minor[1] || !ol || !os ||
       word(size, index).len != 0 || !file_format::texture_size(lines, length) {
        return 0,0,"invalid Radiance HDR resolution";
    }
    let vertical = major[1] == 'Y';
    let w = if vertical { length } else { lines };
    let h = if vertical { lines } else { length };
    let reverse_x = major == "-X" || minor == "-X";
    let reverse_y = major == "+Y" || minor == "+Y";
    if data.len - at < lines * 4 { return 0,0,"incomplete Radiance HDR scanlines"; }
    var row: u8[>..] = [];
    row.resize(4 * length, 0);
    pixels.resize(w * h, float3_0);
    for a in lines {
        if !rgbe_row(data, at, row) { return 0,0,"invalid Radiance HDR scanline"; }
        for b in length {
            let i = b * 4;
            let e: u64 = row[i + 3];
            if e == 0 { continue; }
            // RGBE components use a shared scale of 2^(E - 128 - 8).
            let factor = binary::f64_of_bits((e + 887) << 52) as f32;
            var x = if vertical { b } else { a };
            var y = if vertical { a } else { b };
            if reverse_x { x = w - 1 - x; }
            if reverse_y { y = h - 1 - y; }
            pixels[y * w + x] = float3 { row[i], row[i + 1], row[i + 2] } * factor;
        }
    }
    if at != data.len { return 0,0,"trailing Radiance HDR data"; }
    return w,h,"";
}
