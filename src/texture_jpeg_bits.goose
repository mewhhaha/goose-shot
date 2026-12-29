// JPEG Huffman-coded scans, ISO/IEC 10918-1 annexes C, F and G.
// Coefficients in a block are stored in natural order for the inverse DCT.
namespace jpeg;
import binary;

let ZIGZAG = [
     0, 1, 8,16, 9, 2, 3,10, 17,24,32,25,18,11, 4, 5,
    12,19,26,33,40,48,41,34, 27,20,13, 6, 7,14,21,28,
    35,42,49,56,57,50,43,36, 29,22,15,23,30,37,44,51,
    58,59,52,45,38,31,39,46, 53,60,61,54,47,55,62,63,
];

struct Huffman {
    quick: u16[512] = [0; 512],
    limit: i64[17] = [0; 17],
    offset: i64[17] = [0; 17],
    values: u8[256] = [0; 256],
    longest: i64 = 0,
}

// The first 16 bytes give the number of codes of each length. Reserve
// the all-ones code so that scan padding cannot supply an extra symbol.
fn define_huffman(t: Huffman&, data: const u8[:]) -> i64 {
    if data.len < 16 { return 0; }
    t = Huffman {};
    var code = 0;
    var total = 0;
    for n in 1..17 {
        let count: i64 = data[n-1];
        code *= 2;
        if code + count >= (1 << n) || total + count > 256 || 16 + total + count > data.len {
            return 0;
        }
        t.limit[n] = code + count;
        t.offset[n] = total - code;
        if count > 0 { t.longest = n; }
        for j in count {
            let value = data[16 + total];
            t.values[total] = value;
            if n <= 9 {
                let packed = ((n as u16) << 8) | value;
                let start = code << (9-n);
                for i in start..start + (1 << (9-n)) { t.quick[i] = packed; }
            }
            total++;
            code++;
        }
    }
    if total == 0 { return 0; }
    return 16 + total;
}

struct Bits {
    data: const u8[:], at: i64,
    word: u32 = 0, count: i64 = 0,
}

// A literal FF in entropy data is followed by 00. Stop before any other
// marker, even when looking ahead beyond the last short Huffman code.
inline fn fill(b: Bits&, n: i64) {
    while b.count < n && b.at < b.data.len {
        let byte = b.data[b.at];
        if byte == 255 {
            if b.at + 1 == b.data.len || b.data[b.at + 1] != 0 { break; }
            b.at++;
        }
        b.at++;
        b.word = (b.word << 8) | byte;
        b.count += 8;
    }
}

inline fn take(b: Bits&, n: i64) -> i64 {
    fill(b, n);
    if b.count < n { return -1; }
    b.count -= n;
    return (b.word >> b.count) & ((1 as u32 << n) - 1);
}

fn symbol(b: Bits&, t: const Huffman&) -> i64 {
    fill(b, 9);
    let prefix = if b.count >= 9 { b.word >> (b.count-9) } else { b.word << (9-b.count) };
    let packed = t.quick[prefix & 511];
    if packed != 0 {
        let n: i64 = packed >> 8;
        if n > b.count { return -1; }
        b.count -= n;
        return packed & 255;
    }
    if t.longest <= 9 || b.count < 9 { return -1; }
    var code: i64 = prefix & 511;
    b.count -= 9;
    for n in 10..t.longest+1 {
        let next = take(b, 1);
        if next < 0 { return -1; }
        code = code*2 + next;
        if code < t.limit[n] { return t.values[t.offset[n]+code]; }
    }
    return -1;
}

let BAD_VALUE = -65536;
inline fn amplitude(b: Bits&, n: i64) -> i64 {
    if n == 0 { return 0; }
    let raw = take(b, n);
    if raw < 0 { return BAD_VALUE; }
    if raw < (1 << (n-1)) { raw + 1 - (1 << n) } else { raw }
}

fn first_dc(b: Bits&, table: const Huffman&, coeff: i16[:], pred: i64&, step: i64) -> bool {
    let n = symbol(b, table);
    if n < 0 || n > 11 { return false; }
    let diff = amplitude(b, n);
    if diff == BAD_VALUE { return false; }
    pred += diff;
    let value = pred * step;
    if value < -32768 || value > 32767 { return false; }
    coeff[0] = value as i16;
    return true;
}

// In a progressive scan an end-of-band run can cover later blocks too.
// pending counts those blocks, excluding the one currently being decoded.
fn first_ac(b: Bits&, table: const Huffman&, coeff: i16[:], start: i64, last: i64,
            step: i64, progressive: bool, pending: i64&) -> bool {
    if pending > 0 { pending--; return true; }
    var k = start;
    while k <= last {
        let pair = symbol(b, table);
        if pair < 0 { return false; }
        let run = pair >> 4;
        let size = pair & 15;
        if size == 0 {
            if run == 15 {
                k += 16;
                if k > last+1 { return false; }
                continue;
            }
            if run != 0 && !progressive { return false; }
            let extra = take(b, run);
            if extra < 0 { return false; }
            pending = (1 << run) + extra - 1;
            return true;
        }
        k += run;
        if size > 10 || k > last { return false; }
        let value = amplitude(b, size) * step;
        if value < -32767 || value > 32767 { return false; }
        coeff[ZIGZAG[k]] = value as i16;
        k++;
    }
    return true;
}

inline fn refine_value(b: Bits&, coefficient: i16&, step: i64) -> bool {
    let bit = take(b, 1);
    if bit < 0 { return false; }
    if bit != 0 {
        let delta = if coefficient < 0 { -step } else { step };
        coefficient = (coefficient + delta) as i16;
    }
    return true;
}

// Runs count *zero* coefficients only. Existing nonzero coefficients take
// a correction bit even while skipping a run or an entire band.
fn refine_ac(b: Bits&, table: const Huffman&, coeff: i16[:], start: i64,
             last: i64, step: i64, pending: i64&) -> bool {
    var k = start;
    while pending == 0 && k <= last {
        let pair = symbol(b, table);
        if pair < 0 { return false; }
        var run = pair >> 4;
        let size = pair & 15;
        var fresh = 0;
        if size == 0 {
            if run < 15 {
                let extra = take(b, run);
                if extra < 0 { return false; }
                pending = (1 << run) + extra;
                break;
            }
            run = 16;
        } else {
            if size != 1 { return false; }
            let positive = take(b, 1);
            if positive < 0 { return false; }
            fresh = if positive == 1 { step } else { -step };
        }
        while k <= last {
            let index = ZIGZAG[k];
            k++;
            if coeff[index] != 0 {
                if !refine_value(b, coeff[index], step) { return false; }
            } else if run > 0 {
                run--;
                if run == 0 && fresh == 0 { break; }
            } else {
                coeff[index] = fresh as i16;
                fresh = 0;
                break;
            }
        }
        if run != 0 || fresh != 0 { return false; }
    }
    if pending > 0 {
        for j in k..last+1 {
            let index = ZIGZAG[j];
            if coeff[index] != 0 && !refine_value(b, coeff[index], step) { return false; }
        }
        pending--;
    }
    return true;
}
