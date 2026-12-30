namespace png;
import .image_inflate;
import .format_path;

struct Header {
    w: i64,
    h: i64,
    depth: i64,
    color: i64,
    channels: i64,
    interlaced: bool,
}

struct Pass { x: i64, y: i64, dx: i64, dy: i64 }
let passes = [
    Pass { 0,0,1,1 }, // non-interlaced
    Pass { 0,0,8,8 }, Pass { 4,0,8,8 }, Pass { 0,4,4,8 }, Pass { 2,0,4,4 },
    Pass { 0,2,2,4 }, Pass { 1,0,2,2 }, Pass { 0,1,1,2 },
];

fn layout(header: Header, p: Pass) -> i64, i64, i64 {
    if p.x >= header.w || p.y >= header.h { return 0,0,0; }
    let columns = (header.w - p.x + p.dx - 1) / p.dx;
    let rows = (header.h - p.y + p.dy - 1) / p.dy;
    let stride = (columns * header.channels * header.depth + 7) / 8;
    return columns, rows, stride;
}

fn unfilter(row: u8[:], above: const u8[:], bpp: i64, kind: u8) -> bool {
    if kind == 0 { return true; }
    if kind > 4 { return false; }
    if kind == 1 {
        for i in bpp..row.len { row[i] += row[i - bpp]; }
    } else if kind == 2 {
        if above.len > 0 { for i in row.len { row[i] += above[i]; } }
    } else {
        for i in row.len {
            let a: u8 = if i >= bpp { row[i - bpp] } else { 0 };
            let b: u8 = if above.len > 0 { above[i] } else { 0 };
            if kind == 3 { row[i] += (((a as u16) + b) / 2) as u8; }
            else {
                let c: u8 = if i >= bpp && above.len > 0 { above[i - bpp] } else { 0 };
                row[i] += paeth(a, b, c);
            }
        }
    }
    return true;
}

fn unpack(h: Header, palette: const u8[:], row: const u8[:], out: u8[:],
          columns: i64, dx: i64, alpha: const u8[:], channels: i64) -> bool {
    if (h.color == 2 && channels == 3 || h.color == 6 && channels == 4) && h.depth == 8 && dx == 1 {
        out[..row.len].move_from(row);
        return true;
    }
    let step = if h.depth == 16 { 2 } else { 1 };
    let mask = (1 << h.depth) - 1;
    for i in columns {
        let dest = channels * dx * i;
        if channels == 4 { out[dest+3] = 255; }
        let src = h.channels * step * i;
        if h.color == 2 || h.color == 6 {
            out[dest] = row[src];
            out[dest + 1] = row[src + step];
            out[dest + 2] = row[src + 2 * step];
            if channels == 4 && h.color == 6 { out[dest+3] = row[src+3*step]; }
            if channels == 4 && alpha.len == 6 {
                var same = true;
                for c in 3 {
                    let p = src+c*step;
                    let raw = if step == 2 { binary::u16be(row,p) } else { row[p] as u16 };
                    if raw != binary::u16be(alpha,2*c) { same = false; }
                }
                if same { out[dest+3] = 0; }
            }
        } else {
            var value: i64 = 0;
            if h.depth >= 8 { value = row[src]; }
            else {
                let bit = i * h.depth;
                value = (row[bit / 8] >> (8 - h.depth - bit % 8)) & mask;
            }
            if h.color == 3 {
                let base = 3 * value;
                if base + 3 > palette.len { return false; }
                for c in 3 { out[dest + c] = palette[base + c]; }
                if channels == 4 && value < alpha.len { out[dest+3] = alpha[value]; }
            } else {
                if channels == 4 && h.color == 4 { out[dest+3] = row[src+step]; }
                if channels == 4 && alpha.len == 2 {
                    let raw = if step == 2 { binary::u16be(row,src) as i64 } else { value };
                    if raw == binary::u16be(alpha,0) { out[dest+3] = 0; }
                }
                if h.depth < 8 { value = value * 255 / mask; }
                for c in 3 { out[dest + c] = value as u8; }
            }
        }
    }
    return true;
}

fn scanlines(h: Header, palette: const u8[:], stream: const u8[:], pixels: u8[>..]&,
             alpha: const u8[:], channels: i64) -> bool {
    let first = if h.interlaced { 1 } else { 0 };
    let end = if h.interlaced { 8 } else { 1 };
    let bpp = (h.channels * h.depth + 7) / 8;
    var expected = 0;
    for p in passes[first..end] {
        let columns, rows, stride = layout(h, p);
        expected += (stride + 1) * rows;
    }
    var raw: u8[>..] = [];
    if !inflate(stream, raw, expected) { return false; }
    pixels.resize(h.w * h.h * channels, 0);
    var at = 0;
    for p in passes[first..end] {
        let columns, rows, stride = layout(h, p);
        for j in rows {
            let kind = raw[at];
            at++;
            let row = raw[at..at + stride];
            let above = if j > 0 { raw[at - 1 - stride..at - 1] } else { raw[..0] };
            if !unfilter(row, above, bpp, kind) { return false; }
            let start = channels * ((p.y + j * p.dy) * h.w + p.x);
            if !unpack(h, palette, row, pixels[start..], columns, p.dx, alpha, channels) { return false; }
            at += stride;
        }
    }
    return true;
}

fn valid_depth(color: i64, depth: i64) -> bool {
    if depth == 8 { return true; }
    if depth == 16 { return color != 3; }
    return (color == 0 || color == 3) && (depth == 1 || depth == 2 || depth == 4);
}

fn channel_count(color: i64) -> i64 {
    match color { 0,3 => 1, 2 => 3, 4 => 2, 6 => 4, _ => 0 }
}

fn decode(data: const u8[:], pixels: u8[>..]&, rgba: bool = false) -> i64, i64, const u8[:] {
    let signature: u8[8] = [137,80,78,71,13,10,26,10];
    if data.len < 33 || data[..8] != signature || binary::u32be(data, 8) != 13 ||
       data[12..16] != "IHDR" { return 0,0,"invalid PNG signature or header"; }
    let w: i64 = binary::u32be(data, 16);
    let h: i64 = binary::u32be(data, 20);
    let depth: i64 = data[24];
    let color: i64 = data[25];
    let channels = channel_count(color);
    if !file_format::texture_size(w, h) { return 0,0,"invalid or oversized PNG dimensions"; }
    if channels == 0 || !valid_depth(color, depth) || data[26] != 0 || data[27] != 0 || data[28] > 1 {
        return 0,0,"invalid PNG color type, bit depth or encoding";
    }
    let header = Header { w, h, depth, color, channels, data[28] == 1 };
    let table = crc_table();
    var compressed: u8[>..] = [];
    var palette = data[..0];
    var alpha = data[..0];
    var at = 8;
    var started = false;
    var closed = false;
    while at + 12 <= data.len {
        let size: i64 = binary::u32be(data, at);
        if size > 2147483647 || size > data.len - at - 12 { return 0,0,"invalid PNG chunk length"; }
        let kind = data[at + 4..at + 8];
        let end = at + 8 + size;
        let bytes = data[at + 8..end];
        if crc32(data[at + 4..end], table) != binary::u32be(data, end) {
            return 0,0,"PNG chunk checksum mismatch";
        }
        for ch in kind { if !ascii::is_alpha(ch) { return 0,0,"invalid PNG chunk type"; } }
        if (kind[2] & 32) != 0 { return 0,0,"invalid PNG reserved bit"; }
        if started && kind != "IDAT" { closed = true; }
        if kind == "IHDR" {
            if at != 8 { return 0,0,"duplicate PNG header"; }
        } else if kind == "PLTE" {
            if started || palette.len != 0 || size == 0 || size > 768 || size % 3 != 0 ||
               color == 0 || color == 4 || (color == 3 && size / 3 > (1 << depth)) {
                return 0,0,"invalid PNG palette";
            }
            palette = bytes;
        } else if kind == "tRNS" {
            if started || alpha.len != 0 || size == 0 || color == 4 || color == 6 ||
               (color == 3 && size > palette.len/3) || (color == 0 && size != 2) ||
               (color == 2 && size != 6) { return 0,0,"invalid PNG transparency chunk"; }
            alpha = bytes;
        } else if kind == "IDAT" {
            if closed || (color == 3 && palette.len == 0) { return 0,0,"invalid PNG chunk order"; }
            started = true;
            compressed.append(bytes);
        } else if kind == "IEND" {
            if !started || size != 0 || end + 4 != data.len { return 0,0,"invalid PNG end chunk"; }
            if !scanlines(header, palette, compressed, pixels, alpha, if rgba { 4 } else { 3 }) { return 0,0,"invalid PNG pixel data"; }
            return w,h,"";
        } else if (kind[0] & 32) == 0 { return 0,0,"unknown critical PNG chunk"; }
        at = end + 4;
    }
    return 0,0,"incomplete PNG file";
}
