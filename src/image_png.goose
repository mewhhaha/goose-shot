namespace png;
import binary;
import .image_deflate;

// The predictor is selected per row from a sample of its pixels.
fn paeth(a: u8, b: u8, c: u8) -> u8 {
    // Paeth picks the corner c when it lies strictly inside the
    // middle third of [a,b]. Otherwise pick the farther endpoint.
    let low = min(a, b);
    let high = max(a, b);
    let t = 3 * (c as i64) - a - b;
    if t <= low { return high; }
    return if t >= high { low } else { c };
}

fn cost(residual: u8) -> i64 {
    return abs((residual as! i8) as i64);
}

fn predictor(row: const u8[:], above: const u8[:], channels: i64 = 3) -> u8 {
    if above.len == 0 { return 1; }
    var sub = 0;
    var up = 0;
    var corner = 0;
    var i = channels;
    while i < row.len {
        let a = row[i - channels];
        let b = above[i];
        let x = row[i];
        // When the two neighbors agree, Paeth predicts that value too.
        if a != b || x != a {
            sub += cost(x - a);
            up += cost(x - b);
            corner += cost(x - paeth(a, b, above[i - channels]));
        }
        i += 17;
    }
    // Sub and Up are cheap. Only use Paeth for a large residual reduction.
    if up <= sub && up <= corner * 2 { return 2; }
    return if sub <= corner * 2 { 1 } else { 4 };
}

fn delta(out: u8[:], row: const u8[:], prev: const u8[:]) {
    var at = 0;
    // Subtract eight bytes together. Setting each lane's high bit
    // prevents a borrow from crossing a byte boundary. Restore the
    // original high-bit difference after subtracting the low bits.
    let high: u64 = 0x8080808080808080;
    while at + 8 <= out.len {
        let a = binary::u64le(row, at);
        let b = binary::u64le(prev, at);
        let word = ((a | high) - (b & ~high)) ^ ((a ^ ~b) & high);
        out[at..at + 8].move_from(bytes_of([word]));
        at += 8;
    }
    for i in at..out.len { out[i] = row[i] - prev[i]; }
}

fn filter(dst: u8[>..]&, width: i64, height: i64, rgb: const u8[:], channels: i64 = 3) {
    let stride = width * channels;
    dst.clear();
    for y in height {
        let start = y * stride;
        let row = rgb[start..start + stride];
        let above = rgb[max(start - stride, 0)..start];
        let kind = predictor(row, above, channels);
        dst.push(kind);
        // Grow in bulk and keep the first pixel unchanged for Sub.
        let at = dst.len;
        dst.append(row);
        let out = dst[at..];
        if kind == 1 {
            delta(out[channels..], row[channels..], row[..stride - channels]);
        } else if kind == 2 {
            delta(out, row, above);
        } else {
            for i in channels { out[i] = row[i] - above[i]; }
            for i in channels..stride { out[i] = row[i] - paeth(row[i - channels], above[i], above[i - channels]); }
        }
    }
}

// Slicing-by-eight CRC-32. Each successive table advances a byte's
// contribution through one more zero byte.
fn crc_table() -> u32[2048] {
    var table: u32[2048] = [0; 2048];
    for i in 256 {
        var c = i as u32;
        for bit in 8 {
            c = if (c & 1) == 1 { (c >> 1) ^ 0xedb88320 } else { c >> 1 };
        }
        table[i] = c;
    }
    for k in 1..8 {
        for i in 256 {
            let c = table[(k - 1) * 256 + i];
            table[k * 256 + i] = (c >> 8) ^ table[c & 255];
        }
    }
    return table;
}

fn crc32(data: const u8[:], table: const u32[:]) -> u32 {
    var crc: u32 = 0xffffffff;
    var at = 0;
    while at + 8 <= data.len {
        let a = binary::u32le(data, at) ^ crc;
        let b = binary::u32le(data, at + 4);
        crc = table[1792 + (a & 255)] ^ table[1536 + ((a >> 8) & 255)]
            ^ table[1280 + ((a >> 16) & 255)] ^ table[1024 + (a >> 24)]
            ^ table[768 + (b & 255)] ^ table[512 + ((b >> 8) & 255)]
            ^ table[256 + ((b >> 16) & 255)] ^ table[b >> 24];
        at += 8;
    }
    for b in data[at..] { crc = (crc >> 8) ^ table[(crc ^ b) & 255]; }
    return ~crc;
}

fn chunk(out: u8[>..]&, table: const u32[:], kind: const u8[:], bytes: const u8[:]) {
    binary::write_u32be(out, bytes.len as u32);
    let start = out.len;
    out.append(kind);
    out.append(bytes);
    binary::write_u32be(out, crc32(out[start..], table));
}

fn adler(data: const u8[:]) -> u32 {
    var a: u32 = 1;
    var b: u32 = 0;
    var at = 0;
    // 5552 is the largest block that keeps the sums within 32 bits.
    while at < data.len {
        let end = min(at + 5552, data.len);
        while at + 16 <= end {
            const for <i> in [0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15] {
                a += data[at + i];
                b += a;
            }
            at += 16;
        }
        for x in data[at..end] { a += x; b += a; }
        a = a % 65521;
        b = b % 65521;
        at = end;
    }
    return a | (b << 16);
}

fn stored(out: u8[>..]&, data: const u8[:]) {
    var at = 0;
    while at < data.len {
        let count = min(data.len - at, 65535);
        out.push(if at + count == data.len { 1 } else { 0 });
        binary::write_u16le(out, count as u16);
        binary::write_u16le(out, (65535 - count) as u16);
        out.append(data[at..at + count]);
        at += count;
    }
}

// Across a few windows, look for a repeated four-byte sequence. If
// none turns up, spending a full LZ77 pass on noisy pixels rarely helps.
fn repetitive(data: const u8[:]) -> bool {
    if data.len < 65536 { return true; }
    var seen: u32[4096] = [0; 4096];
    for section in 4 {
        let start = (data.len - 2052) * section / 3;
        for i in start..start + 2048 {
            let word = binary::u32le(data, i);
            let slot = hash4(word) & 4095;
            if seen[slot] == word { return true; }
            seen[slot] = word;
        }
    }
    return false;
}

fn encode(out: u8[>..]&, width: i64, height: i64, rgb: const u8[:], srgb: bool = true, rgba: bool = false) {
    var header: u8[>..] = [];
    binary::write_u32be(header, width as u32);
    binary::write_u32be(header, height as u32);
    header.append([8,if rgba { 6 } else { 2 },0,0,0]); // 8-bit RGB or RGBA
    let table = crc_table();
    out.append([137,80,78,71,13,10,26,10]);
    chunk(out, table, "IHDR", header);
    if srgb { chunk(out, table, "sRGB", [0]); }
    var data: u8[>..] = [];
    filter(data, width, height, rgb, if rgba { 4 } else { 3 });
    var z: u8[>..] = [0x78,0x01];
    if repetitive(data) { fixed(z, data); }
    // Flat regions compress well. Uncorrelated samples may be smaller as
    // stored blocks, each with a header and complementary 16-bit lengths.
    if z.len == 2 || z.len > 2 + data.len + 5 * ((data.len + 65534) / 65535) {
        z.resize(2);
        stored(z, data);
    }
    binary::write_u32be(z, adler(data));
    chunk(out, table, "IDAT", z);
    chunk(out, table, "IEND", "");
}
