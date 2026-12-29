// Eight-bit Huffman-coded JPEG. Sequential scans go straight from a
// single 8x8 coefficient block to a sample plane. Progressive scans keep
// quantized coefficients across passes and transform them once at the end.
namespace jpeg;
import .texture_jpeg_pixels;

struct Tables {
    quant: Quantizer[4] = [Quantizer {}; 4],
    codes: Huffman[8] = [Huffman {}; 8], // DC 0..3, AC 4..7
}

struct Member { component: i64 = 0, dc: i64 = 0, ac: i64 = 0 }
struct Scan {
    count: i64 = 0,
    members: Member[3] = [Member {}; 3],
    start: i64 = 0, last: i64 = 63,
    high: i64 = 0, low: i64 = 0,
}

fn quantizers(t: Tables&, payload: const u8[:]) -> bool {
    var pos = 0;
    while pos < payload.len {
        let info = payload[pos];
        let index = info & 15;
        pos++;
        if index > 3 || info >> 4 > 1 { return false; }
        let q .= t.quant[index];
        q.wide = info >> 4 == 1;
        if payload.len - pos < (if q.wide { 128 } else { 64 }) { return false; }
        for i in ZIGZAG {
            let value: i64 = if q.wide { binary::u16be(payload, pos) } else { payload[pos] };
            if value == 0 { return false; }
            q.values[i] = value;
            pos += if q.wide { 2 } else { 1 };
        }
    }
    return pos > 0;
}

fn huffman_tables(t: Tables&, payload: const u8[:]) -> bool {
    var pos = 0;
    while pos < payload.len {
        let info: i64 = payload[pos];
        pos++;
        if (info & 15) > 3 || info >> 4 > 1 { return false; }
        let index = (info >> 4)*4 + (info & 15);
        let used = define_huffman(t.codes[index], payload[pos..]);
        if used == 0 { return false; }
        pos += used;
    }
    return pos > 0;
}

fn frame_header(frame: Frame&, marker: i64, data: const u8[:]) -> const u8[:] {
    if frame.channels != 0 || data.len < 6 { return "invalid or repeated JPEG frame"; }
    if data[0] != 8 { return "expected an 8-bit JPEG"; }
    frame.baseline = marker == 0xc0;
    frame.progressive = marker == 0xc2;
    frame.height = binary::u16be(data, 1);
    frame.width = binary::u16be(data, 3);
    frame.channels = data[5];
    if !file_format::texture_size(frame.width, frame.height) { return "invalid or oversized JPEG dimensions"; }
    if frame.channels != 1 && frame.channels != 3 { return "expected grayscale, RGB or YCbCr JPEG"; }
    if data.len != 6 + 3*frame.channels { return "invalid JPEG component list"; }
    var max_h = 1;
    var max_v = 1;
    var units = 0;
    for i in frame.channels {
        let c .= frame.components[i];
        let at = 6 + 3*i;
        c.id = data[at];
        for j in i {
            if frame.components[j].id == c.id { return "duplicate JPEG component identifier"; }
        }
        c.h = data[at+1] >> 4;
        c.v = data[at+1] & 15;
        c.table = data[at+2];
        if c.h < 1 || c.h > 4 || c.v < 1 || c.v > 4 || c.table > 3 {
            return "invalid JPEG sampling factor or quantizer";
        }
        if frame.channels == 1 { c.h = 1; c.v = 1; }
        max_h = max(max_h, c.h);
        max_v = max(max_v, c.v);
        units += c.h*c.v;
    }
    if units > 10 { return "oversized JPEG coding unit"; }
    frame.cols = (frame.width + 8*max_h - 1) / (8*max_h);
    frame.rows = (frame.height + 8*max_v - 1) / (8*max_v);
    for i in frame.channels {
        let c .= frame.components[i];
        if max_h % c.h != 0 || max_v % c.v != 0 { return "unsupported fractional JPEG sampling"; }
        c.dx = max_h/c.h;
        c.dy = max_v/c.v;
        c.width = (frame.width + c.dx - 1) / c.dx;
        c.height = (frame.height + c.dy - 1) / c.dy;
        c.pitch = frame.cols * c.h * 8;
        c.first = frame.samples;
        frame.samples += c.pitch * frame.rows * c.v * 8;
    }
    return "";
}

fn scan_header(scan: Scan&, frame: Frame&, t: const Tables&, data: const u8[:]) -> const u8[:] {
    if data.len < 6 || frame.channels == 0 { return "invalid JPEG scan header"; }
    scan.count = data[0];
    if scan.count < 1 || scan.count > frame.channels || data.len != 4 + 2*scan.count {
        return "invalid JPEG scan component count";
    }
    let at = 1 + 2*scan.count;
    scan.start = data[at];
    scan.last = data[at+1];
    scan.high = data[at+2] >> 4;
    scan.low = data[at+2] & 15;
    if frame.progressive {
        if scan.last > 63 || scan.start > scan.last || (scan.start == 0 && scan.last != 0) ||
           (scan.start > 0 && scan.count != 1) || scan.high > 13 || scan.low > 13 ||
           (scan.high != 0 && scan.high != scan.low + 1) {
            return "invalid progressive JPEG scan parameters";
        }
    } else if scan.start != 0 || scan.last != 63 || scan.high != 0 || scan.low != 0 {
        return "invalid sequential JPEG scan parameters";
    }

    var used = [false; 3];
    for i in scan.count {
        let id = data[1 + 2*i];
        let codes = data[2 + 2*i];
        let dc: i64 = codes >> 4;
        let ac: i64 = codes & 15;
        var index = -1;
        for j in frame.channels { if frame.components[j].id == id { index = j; } }
        if index < 0 || used[index] || dc > 3 || ac > 3 { return "invalid JPEG scan selector"; }
        used[index] = true;
        if (scan.start == 0 && scan.high == 0 && t.codes[dc].longest == 0) ||
           (scan.last > 0 && t.codes[4+ac].longest == 0) { return "missing JPEG Huffman table"; }
        let c .= frame.components[index];
        if c.quant.values[0] == 0 {
            c.quant = t.quant[c.table];
            if c.quant.values[0] == 0 || (frame.baseline && c.quant.wide) {
                return "missing or invalid JPEG quantizer";
            }
        }
        // Every refinement must follow the preceding bit plane. No AC
        // coefficients are allowed before that component's first DC scan.
        if scan.start > 0 && c.low[0] < 0 { return "JPEG AC scan before DC scan"; }
        let previous = if scan.high == 0 { -1 } else { scan.high };
        for j in scan.start..scan.last+1 {
            if c.low[j] != previous { return "invalid JPEG scan order"; }
            c.low[j] = scan.low as i8;
        }
        scan.members[i] = Member { index, dc, 4+ac };
    }
    return "";
}

// Return the marker byte and the offset just after it, skipping FF fill.
fn marker_at(data: const u8[:], at: i64) -> i64, i64 {
    var i = at;
    while i < data.len && data[i] == 255 { i++; }
    if i == at || i == data.len || data[i] == 0 { return -1, at; }
    return data[i], i+1;
}

fn progressive_block(b: Bits&, scan: const Scan&, t: const Tables&, member: Member,
                     pred: i64&, pending: i64&, coeff: i16[:]) -> bool {
    let step = 1 << scan.low;
    if scan.start == 0 {
        if scan.high == 0 { return first_dc(b, t.codes[member.dc], coeff, pred, step); }
        let bit = take(b, 1);
        if bit < 0 { return false; }
        // DC uses signed two's-complement refinement, unlike AC magnitude.
        if bit != 0 { coeff[0] = (coeff[0] + step) as i16; }
        return true;
    }
    let ac .= t.codes[member.ac];
    if scan.high == 0 {
        return first_ac(b, ac, coeff, scan.start, scan.last, step, true, pending);
    }
    return refine_ac(b, ac, coeff, scan.start, scan.last, step, pending);
}

// Interleaved scans count full MCUs, including edge padding. A single
// component scan instead counts individual non-padding 8x8 blocks.
fn scan_data(b: Bits&, scan: const Scan&, frame: const Frame&, t: const Tables&,
             samples: u8[:], coeffs: i16[:]) -> bool {
    let interleaved = scan.count > 1;
    let first .= frame.components[scan.members[0].component];
    let cols = if interleaved { frame.cols } else { (first.width + 7)/8 };
    let rows = if interleaved { frame.rows } else { (first.height + 7)/8 };
    var pred: i64[3] = [0; 3];
    var pending = 0;
    var left = frame.restart;
    var restart = 0;
    for y in rows {
        for x in cols {
            if frame.restart > 0 && left == 0 {
                let code, next = marker_at(b.data, b.at);
                if code != 0xd0 + restart || b.count > 7 || pending != 0 { return false; }
                b.at = next;
                b.word = 0;
                b.count = 0;
                pred = [0; 3];
                restart = (restart+1) % 8;
                left = frame.restart;
            }
            left--;
            for i in scan.count {
                let member = scan.members[i];
                let c .= frame.components[member.component];
                let nh = if interleaved { c.h } else { 1 };
                let nv = if interleaved { c.v } else { 1 };
                for j in nv {
                    let by = y*nv + j;
                    for k in nh {
                        let bx = x*nh + k;
                        if frame.progressive {
                            let at = c.first + by*c.pitch*8 + bx*64;
                            if !progressive_block(b, scan, t, member, pred[i], pending, coeffs[at..at+64]) {
                                return false;
                            }
                        } else {
                            var coeff: i16[64] = [0; 64];
                            if !first_dc(b, t.codes[member.dc], coeff, pred[i], 1) ||
                               !first_ac(b, t.codes[member.ac], coeff, 1, 63, 1, false, pending) {
                                return false;
                            }
                            idct(samples, c, bx, by, coeff);
                        }
                    }
                }
            }
        }
    }
    return pending == 0 && b.count <= 7;
}

fn finish_progressive(frame: const Frame&, coeff: const i16[:], samples: u8[:]) {
    for i in frame.channels {
        let c .= frame.components[i];
        for y in (c.height+7)/8 {
            for x in (c.width+7)/8 {
                let at = c.first + y*c.pitch*8 + x*64;
                idct(samples, c, x, y, coeff[at..at+64]);
            }
        }
    }
}

fn decode(data: const u8[:], pixels: u8[>..]&) -> i64, i64, const u8[:] {
    if data.len < 4 || data[0] != 255 || data[1] != 0xd8 { return 0,0,"invalid JPEG signature"; }
    var frame = Frame {};
    var tables = Tables {};
    var samples: u8[>..] = [];
    var coeff: i16[>..] = [];
    var at = 2;
    while at < data.len {
        let code, next = marker_at(data, at);
        at = next;
        if code == 0xd9 {
            if frame.channels == 0 { return 0,0,"missing JPEG frame"; }
            for i in frame.channels {
                if frame.components[i].low[0] < 0 { return 0,0,"incomplete JPEG components"; }
            }
            if frame.progressive {
                samples.resize(frame.samples, 0);
                finish_progressive(frame, coeff, samples);
            }
            output(frame, samples, pixels);
            return frame.width, frame.height, "";
        }
        if code < 0 || code == 0xd8 || (code >= 0xd0 && code <= 0xd7) || at+2 > data.len {
            return 0,0,"invalid JPEG marker";
        }
        let length: i64 = binary::u16be(data, at);
        if length < 2 || length > data.len-at { return 0,0,"invalid JPEG segment length"; }
        let payload = data[at+2..at+length];
        at += length;
        if code == 0xc0 || code == 0xc1 || code == 0xc2 {
            let err = frame_header(frame, code, payload);
            if err.len != 0 { return 0,0,err; }
        } else if code == 0xdb {
            if !quantizers(tables, payload) { return 0,0,"invalid JPEG quantization table"; }
        } else if code == 0xc4 {
            if !huffman_tables(tables, payload) { return 0,0,"invalid JPEG Huffman table"; }
        } else if code == 0xdd {
            if payload.len != 2 { return 0,0,"invalid JPEG restart interval"; }
            frame.restart = binary::u16be(payload, 0);
        } else if code == 0xda {
            var scan = Scan {};
            let err = scan_header(scan, frame, tables, payload);
            if err.len != 0 { return 0,0,err; }
            if samples.len == 0 && coeff.len == 0 {
                // A first DC symbol needs at least one bit per image block.
                let blocks = ((frame.width+7)/8) * ((frame.height+7)/8);
                if (blocks+7)/8 > data.len-at { return 0,0,"truncated JPEG scan"; }
                if frame.progressive { coeff.resize(frame.samples, 0); }
                else { samples.resize(frame.samples, 0); }
            }
            var b = Bits { data: data, at: at };
            if !scan_data(b, scan, frame, tables, samples, coeff) {
                return 0,0,"invalid JPEG scan or restart marker";
            }
            at = b.at;
        } else if code == 0xe0 && payload.len >= 5 && payload[..5] == "JFIF\0" {
            frame.jfif = true;
        } else if code == 0xee && payload.len >= 12 && payload[..5] == "Adobe" {
            frame.adobe = payload[11];
            if frame.adobe > 1 { return 0,0,"unsupported JPEG color transform"; }
        } else if code != 0xfe && !(code >= 0xe0 && code <= 0xef) {
            return 0,0,"unsupported JPEG coding mode";
        }
    }
    return 0,0,"missing JPEG end marker";
}
