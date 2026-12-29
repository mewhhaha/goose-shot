// A single fixed-Huffman DEFLATE block with a bounded 32 KiB LZ77 window.
// One hash probe per position keeps the scan linear even on noisy images.
namespace png;
import binary;

struct Bits { pending: u32 = 0, used: i64 = 0 }
struct Code { value: u32, length: i64 }

inline fn send(out: u8[>..]&, state: Bits&, code: Code) {
    var word = state.pending | (code.value << state.used);
    var n = state.used + code.length;
    while n >= 8 {
        out.push(word as! u8);
        word >>= 8;
        n -= 8;
    }
    state.pending = word;
    state.used = n;
}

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

fn fixed(out: u8[>..]&, data: const u8[:]) {
    var symbols: Code[257] = [Code { 0,0 }; 257];
    var lengths: Code[259] = [Code { 0,0 }; 259];
    var distances: Code[30] = [Code { 0,0 }; 30];
    for i in symbols.len { symbols[i] = fixed_code(i); }
    for i in 3..lengths.len { lengths[i] = length_code(i); }
    for i in distances.len { distances[i] = reverse_code(i, 5); }
    var table: i32[>..] = [];
    table.resize(32768, -1);

    var bits = Bits { 3, 3 }; // BFINAL = 1, BTYPE = 01
    var i = 0;
    while i + 4 <= data.len {
        let word = binary::u32le(data, i);
        let key = hash4(word);
        let prev: i64 = table[key];
        table[key] = i as i32;
        if prev >= 0 && i - prev <= 32768 && binary::u32le(data, prev) == word {
            let limit = min(data.len - i, 258);
            var n = 4;
            while n + 8 <= limit && binary::u64le(data, prev + n) == binary::u64le(data, i + n) {
                n += 8;
            }
            while n < limit && data[prev + n] == data[i + n] { n++; }
            send(out, bits, lengths[n]);
            send(out, bits, distance_code(distances, i - prev));
            i += n;
            if n > 4 { table[hash4(binary::u32le(data, i - 4))] = (i - 4) as i32; }
        } else {
            send(out, bits, symbols[data[i]]);
            i++;
        }
    }
    while i < data.len { send(out, bits, symbols[data[i]]); i++; }
    send(out, bits, symbols[256]);
    if bits.used != 0 { out.push(bits.pending as u8); }
}
