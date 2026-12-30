// A single fixed-Huffman DEFLATE block with a bounded 32 KiB LZ77 window.
// One hash probe per position keeps the scan linear even on noisy images.
namespace png;
import binary;

struct Code { value: u32, length: i64 }

// Canonical codes are written most-significant bit first into a bit stream
// that fills each byte from its low end. Extra bits need no reversal.
fn reverse_code(value: i64, n: i64) -> Code {
    var bits: u32 = 0;
    for i in n { bits = (bits << 1) | (((value >> i) & 1) as u32); }
    return Code { bits, n };
}

fn fixed_code(symbol: i64) -> Code {
    if symbol < 144 { return reverse_code(48 + symbol, 8); }
    if symbol < 256 { return reverse_code(400 + symbol - 144, 9); }
    if symbol < 280 { return reverse_code(symbol - 256, 7); }
    return reverse_code(192 + symbol - 280, 8);
}

inline fn with_extra(prefix: Code, value: i64, n: i64) -> Code {
    let extra = (value & ((1 << n) - 1)) as u32;
    return Code { prefix.value | (extra << prefix.length), prefix.length + n };
}

fn length_code(length: i64) -> Code {
    if length == 258 { return fixed_code(285); }
    if length <= 10 { return fixed_code(257 + length - 3); }
    let d = length - 3;
    let n = ilog2(d) - 2;
    let symbol = 257 + 4 * (n + 1) + ((d >> n) & 3);
    return with_extra(fixed_code(symbol), d, n);
}

inline fn distance_code(codes: const Code[:], distance: i64) -> Code {
    let d = distance - 1;
    if d < 4 { return codes[d]; }
    let n = ilog2(d) - 1;
    let symbol = 2 * (n + 1) + ((d >> n) & 1);
    return with_extra(codes[symbol], d, n);
}

inline fn hash4(word: u32) -> u32 { (word * 2654435761) >> 17 }

// Four bytes already match. In a differing little-endian word the
// trailing zero bits count the equal prefix, including overlapping runs.
inline fn match_length(data: const u8[:], i: i64, prev: i64) -> i64 {
    let limit = min(data.len - i, 258);
    var n = 4;
    while n + 8 <= limit {
        let diff = binary::u64le(data, prev + n) ^ binary::u64le(data, i + n);
        if diff != 0 { return n + (ctz(diff) >> 3); }
        n += 8;
    }
    while n < limit && data[prev + n] == data[i + n] { n++; }
    return n;
}

fn fixed(out: u8[>..]&, data: const u8[:]) {
    var symbols: Code[257] = [Code { 0,0 }; 257];
    var lengths: Code[259] = [Code { 0,0 }; 259];
    var distances: Code[30] = [Code { 0,0 }; 30];
    for i in symbols.len { symbols[i] = fixed_code(i); }
    for i in 3..lengths.len { lengths[i] = length_code(i); }
    for i in distances.len { distances[i] = reverse_code(i, 5); }
    var slots: i32[>..] = [];
    slots.resize(32768, -1);
    let table = slots[..];

    var pending: u64 = 3; // BFINAL = 1, BTYPE = 01
    var used = 3;
    var i = 0;
    while i + 4 <= data.len {
        let word = binary::u32le(data, i);
        let key = hash4(word);
        let prev: i64 = table[key];
        table[key] = i as i32;
        if prev >= 0 && i - prev <= 32768 && binary::u32le(data, prev) == word {
            let n = match_length(data, i, prev);
            let length .= lengths[n];
            let distance = distance_code(distances, i - prev);
            let pair = length.value | (distance.value << length.length);
            pending |= (pair as u64) << used;
            used += length.length + distance.length;
            i += n;
            if n > 4 { table[hash4(binary::u32le(data, i - 4))] = (i - 4) as i32; }
        } else {
            let code .= symbols[data[i]];
            pending |= (code.value as u64) << used;
            used += code.length;
            i++;
        }
        // A length and distance together need at most 13 + 18 bits.
        // With less than 32 pending bits one flush suffices.
        if used >= 32 {
            binary::write_u32le(out, pending as! u32);
            pending >>= 32;
            used -= 32;
        }
    }
    // At most three trailing literals remain, each at most 9 bits.
    for byte in data[i..] {
        let code .= symbols[byte];
        pending |= (code.value as u64) << used;
        used += code.length;
    }
    // End-of-block is seven zero bits. Only the count needs to grow.
    used += symbols[256].length;
    while used > 0 {
        out.push(pending as! u8);
        pending >>= 8;
        used -= 8;
    }
}
