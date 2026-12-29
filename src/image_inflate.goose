// Bounded zlib decoder for PNG. The scanline layout fixes the exact output
// budget before decoding starts. No external dictionary is supported.
namespace png;
import .image_png;

struct Reader {
    src: const u8[:],
    at: i64 = 0,
    word: u32 = 0,
    count: i64 = 0,
}

inline fn fill(r: Reader&, n: i64) {
    while r.count < n && r.at < r.src.len {
        r.word |= (r.src[r.at] as u32) << r.count;
        r.count += 8;
        r.at++;
    }
}

fn read_bits(r: Reader&, n: i64) -> i64 {
    fill(r, n);
    if r.count < n { return -1; }
    let value = r.word & ((1 as u32 << n) - 1);
    r.word >>= n;
    r.count -= n;
    return value;
}

fn byte_boundary(r: Reader&) {
    // Undo whole bytes fetched speculatively for a Huffman lookup.
    r.at -= r.count / 8;
    r.count = 0;
    r.word = 0;
}

// A 9-bit lookup handles all fixed codes and most dynamic codes. Longer
// codes use the canonical first code and first symbol for each bit length.
struct Tree {
    quick: u16[512] = [0; 512],
    counts: i64[16] = [0; 16],
    first: i64[16] = [0; 16],
    start: i64[16] = [0; 16],
    symbols: i64[288] = [0; 288],
    longest: i64 = 0,
}

fn build_tree(t: Tree&, lengths: const u8[:], complete: bool) -> bool {
    t = Tree {};
    for n in lengths {
        if n > 15 { return false; }
        if n > 0 {
            t.counts[n]++;
            t.longest = max(t.longest, n as i64);
        }
    }
    var remaining = 1;
    var total = 0;
    for n in 1..16 {
        remaining = 2 * remaining - t.counts[n];
        if remaining < 0 { return false; }
        t.first[n] = (t.first[n - 1] + t.counts[n - 1]) << 1;
        t.start[n] = total;
        total += t.counts[n];
    }
    // A one-symbol alphabet can have just one length-one code. A block
    // consisting only of literals can also omit its distance codes.
    if remaining != 0 && (complete || t.longest > 1) { return false; }
    var used: i64[16] = [0; 16];
    for n, symbol in lengths {
        if n == 0 { continue; }
        let code = t.first[n] + used[n];
        t.symbols[t.start[n] + used[n]] = symbol;
        used[n]++;
        if n <= 9 {
            var slot: i64 = reverse_code(code, n).value;
            let packed = ((n as u16) << 9) | (symbol as u16);
            while slot < 512 {
                t.quick[slot] = packed;
                slot += 1 << n;
            }
        }
    }
    return true;
}

inline fn symbol(r: Reader&, t: const Tree&) -> i64 {
    fill(r, 9);
    let quick = t.quick[r.word & 511];
    if quick != 0 {
        let n: i64 = quick >> 9;
        if r.count < n { return -1; }
        r.word >>= n;
        r.count -= n;
        return quick & 511;
    }
    if t.longest <= 9 || r.count < 9 { return -1; }
    var code = reverse_code(r.word & 511, 9).value;
    r.word >>= 9;
    r.count -= 9;
    for n in 10..t.longest + 1 {
        let next = read_bits(r, 1);
        if next < 0 { return -1; }
        code = (code << 1) | (next as u32);
        let offset = code - t.first[n];
        if offset >= 0 && offset < t.counts[n] { return t.symbols[t.start[n] + offset]; }
    }
    return -1;
}

fn fixed_trees(lit: Tree&, dist: Tree&) -> bool {
    var lens: u8[288] = [0; 288];
    for i in lens.len {
        lens[i] = if i < 144 { 8 } else if i < 256 { 9 } else if i < 280 { 7 } else { 8 };
    }
    let distance: u8[32] = [5; 32];
    return build_tree(lit, lens, true) && build_tree(dist, distance, true);
}

fn dynamic_trees(r: Reader&, lit: Tree&, dist: Tree&) -> bool {
    let nlit = read_bits(r, 5) + 257;
    let ndist = read_bits(r, 5) + 1;
    let ncode = read_bits(r, 4) + 4;
    if nlit < 257 || nlit > 286 || ndist < 1 || ncode < 4 { return false; }
    let order = [16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15];
    var code_lengths: u8[19] = [0; 19];
    for i in ncode {
        let bits = read_bits(r, 3);
        if bits < 0 { return false; }
        code_lengths[order[i]] = bits as u8;
    }
    var codes = Tree {};
    if !build_tree(codes, code_lengths, true) { return false; }
    var combined: u8[318] = [0; 318];
    var i = 0;
    while i < nlit + ndist {
        let s = symbol(r, codes);
        if s < 0 { return false; }
        if s <= 15 { combined[i] = s as u8; i++; continue; }
        if s == 16 && i == 0 { return false; }
        let value: u8 = if s == 16 { combined[i - 1] } else { 0 };
        let extra = read_bits(r, if s == 16 { 2 } else if s == 17 { 3 } else { 7 });
        if extra < 0 { return false; }
        let count = extra + (if s == 18 { 11 } else { 3 });
        if i + count > nlit + ndist { return false; }
        for j in count { combined[i + j] = value; }
        i += count;
    }
    return combined[256] != 0 && build_tree(lit, combined[..nlit], false) &&
           build_tree(dist, combined[nlit..nlit + ndist], false);
}

fn match_length(r: Reader&, s: i64) -> i64 {
    if s <= 264 { return s - 254; }
    if s == 285 { return 258; }
    if s > 285 { return -1; }
    let n = (s - 261) / 4;
    let value = read_bits(r, n);
    if value < 0 { return -1; }
    return 3 + ((4 + ((s - 257) & 3)) << n) + value;
}

fn match_distance(r: Reader&, s: i64) -> i64 {
    if s < 0 || s >= 30 { return -1; }
    if s <= 3 { return s + 1; }
    let n = s / 2 - 1;
    let value = read_bits(r, n);
    if value < 0 { return -1; }
    return 1 + ((2 + (s & 1)) << n) + value;
}

fn compressed_block(r: Reader&, lit: const Tree&, dist: const Tree&,
                    out: u8[>..]&, expected: i64, window: i64) -> bool {
    loop {
        let s = symbol(r, lit);
        if s < 0 { return false; }
        if s == 256 { return true; }
        if s < 256 {
            if out.len >= expected { return false; }
            out.push(s as u8);
        } else {
            let length = match_length(r, s);
            let d = symbol(r, dist);
            let back = match_distance(r, d);
            if length < 0 || back <= 0 || back > out.len || back > window ||
               length > expected - out.len { return false; }
            // Overlapping matches can read bytes emitted earlier in this run.
            let start = out.len - back;
            for i in length { out.push(out[start + i]); }
        }
    }
}

fn inflate(data: const u8[:], out: u8[>..]&, expected: i64) -> bool {
    if data.len < 8 || (data[0] & 15) != 8 || (data[0] >> 4) > 7 ||
       (data[1] & 32) != 0 || binary::u16be(data, 0) % 31 != 0 { return false; }
    let window = 1 << (8 + (data[0] >> 4));
    var r = Reader { src: data[2..data.len - 4] };
    var lit = Tree {};
    var dist = Tree {};
    loop {
        let last = read_bits(r, 1);
        let kind = read_bits(r, 2);
        if last < 0 || kind < 0 || kind == 3 { return false; }
        if kind == 0 {
            byte_boundary(r);
            if r.at + 4 > r.src.len { return false; }
            let length: i64 = binary::u16le(r.src, r.at);
            let complement: i64 = binary::u16le(r.src, r.at + 2);
            r.at += 4;
            if length + complement != 65535 || length > expected - out.len ||
               length > r.src.len - r.at { return false; }
            out.append(r.src[r.at..r.at + length]);
            r.at += length;
        } else {
            let ok = if kind == 1 { fixed_trees(lit, dist) } else { dynamic_trees(r, lit, dist) };
            if !ok || !compressed_block(r, lit, dist, out, expected, window) { return false; }
        }
        if last != 0 { break; }
    }
    byte_boundary(r);
    return r.at == r.src.len && out.len == expected && adler(out) == binary::u32be(data, data.len - 4);
}
