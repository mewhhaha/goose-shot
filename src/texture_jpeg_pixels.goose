namespace jpeg;
import .texture_jpeg_bits;
import .format_path;

struct Quantizer {
    values: i64[64] = [0; 64],
    wide: bool = false,
}

struct Component {
    id: i64 = 0, h: i64 = 1, v: i64 = 1, table: i64 = 0,
    // Dimensions before padding out the last row/column of MCUs.
    width: i64 = 0, height: i64 = 0,
    dx: i64 = 1, dy: i64 = 1,
    first: i64 = 0, pitch: i64 = 0,
    // Latch the quantizer from the first scan using this component.
    quant: Quantizer = Quantizer {},
    low: i8[64] = [-1; 64],
}

struct Frame {
    width: i64 = 0, height: i64 = 0, channels: i64 = 0,
    cols: i64 = 0, rows: i64 = 0, samples: i64 = 0,
    components: Component[3] = [Component {}; 3],
    progressive: bool = false,
    baseline: bool = false,
    restart: i64 = 0,
    adobe: i64 = -1,
    jfif: bool = false,
}

inline fn channel(x: i64) -> u8 {
    if x < 0 { 0 } else if x > 255 { 255 } else { x as u8 }
}

// Separable inverse DCT. Each cosine coefficient carries 13 fraction bits.
// Expand the odd part of the Loeffler transform as four dot products. The
// even part reuses the same sums on each side of the block. Wide arithmetic
// leaves headroom for 16-bit quantizers and malformed high amplitudes.
fn inverse(dst: i64[:], stride: i64, shift: i64,
           a: i64, b: i64, c: i64, d: i64, e: i64, f: i64, g: i64, h: i64) {
    let bias = 1 << (shift-1);
    if b == 0 && c == 0 && d == 0 && e == 0 && f == 0 && g == 0 && h == 0 {
        let value = (a*8192 + bias) >> shift;
        for i in 8 { dst[i*stride] = value; }
        return;
    }
    let sum = (a+e)*8192 + bias;
    let diff = (a-e)*8192 + bias;
    let rot1 = c*10703 + g*4433;
    let rot2 = c*4433 - g*10704;
    let o0 = b*11363 + d*9633 + f*6437 + h*2260;
    let o1 = b*9633 - d*2259 - f*11362 - h*6436;
    let o2 = b*6437 - d*11362 + f*2261 + h*9633;
    let o3 = b*2260 - d*6436 + f*9633 - h*11363;
    dst[0]        = (sum + rot1 + o0) >> shift;
    dst[7*stride] = (sum + rot1 - o0) >> shift;
    dst[stride]   = (diff + rot2 + o1) >> shift;
    dst[6*stride] = (diff + rot2 - o1) >> shift;
    dst[2*stride] = (diff - rot2 + o2) >> shift;
    dst[5*stride] = (diff - rot2 - o2) >> shift;
    dst[3*stride] = (sum - rot1 + o3) >> shift;
    dst[4*stride] = (sum - rot1 - o3) >> shift;
}

fn idct(samples: u8[:], c: const Component&, x: i64, y: i64, coeff: const i16[:]) {
    var tmp: i64[64] = [0; 64];
    let q = c.quant.values[..];
    // Keep two fraction bits in the columns. Descale the rows by the
    // extra 2 bits and the JPEG normalization factor of 8.
    for i in 8 {
        inverse(tmp[i..], 8, 11, coeff[i]*q[i], coeff[i+8]*q[i+8],
                coeff[i+16]*q[i+16], coeff[i+24]*q[i+24], coeff[i+32]*q[i+32],
                coeff[i+40]*q[i+40], coeff[i+48]*q[i+48], coeff[i+56]*q[i+56]);
    }
    let origin = c.first + (y*c.pitch + x)*8;
    for row in 8 {
        let j = row*8;
        inverse(tmp[j..], 1, 18, tmp[j], tmp[j+1], tmp[j+2], tmp[j+3],
                tmp[j+4], tmp[j+5], tmp[j+6], tmp[j+7]);
        let at = origin + row*c.pitch;
        for i in 8 { samples[at+i] = channel(tmp[j+i] + 128); }
    }
}

// JPEG chroma samples sit between luma centers. A 2x expansion gives the
// nearest sample weight 3/4 and the adjacent one 1/4. Compute both axes
// before rounding, alternating the tie direction to avoid a color bias.
fn upsample(dst: u8[:], samples: const u8[:], c: const Component&, y: i64) {
    let sy = y / c.dy;
    let row = c.first + sy*c.pitch;
    if c.dx == 1 && c.dy == 1 {
        dst.move_from(samples[row..row+dst.len]);
        return;
    }
    let ny = if y%2 == 0 { max(0, sy-1) } else { min(c.height-1, sy+1) };
    let other = c.first + ny*c.pitch;
    if c.dx == 2 && c.width > 2 && (c.dy == 1 || c.dy == 2) {
        for x in dst.len {
            let sx = x/2;
            let even = x%2 == 0;
            let nx = if even { max(0, sx-1) } else { min(c.width-1, sx+1) };
            let mid: i64 = samples[row+sx];
            let side: i64 = samples[row+nx];
            if c.dy == 1 {
                dst[x] = ((3*mid + side + (if even { 1 } else { 2 })) >> 2) as u8;
            } else {
                let far: i64 = samples[other+sx];
                let corner: i64 = samples[other+nx];
                let sum = (3*mid + side + far)*3 + corner;
                dst[x] = ((sum + (if even { 8 } else { 7 })) >> 4) as u8;
            }
        }
        return;
    }
    if c.dx == 1 && c.dy == 2 {
        let bias = if y%2 == 0 { 1 } else { 2 };
        for x in dst.len {
            let mid: i64 = samples[row+x];
            dst[x] = ((3*mid + samples[other+x] + bias) >> 2) as u8;
        }
        return;
    }
    // Other integral sampling factors and very narrow components.
    for x in dst.len { dst[x] = samples[row + x/c.dx]; }
}

fn output(frame: const Frame&, samples: const u8[:], pixels: u8[>..]&) {
    let width = frame.width;
    let count = width * frame.height;
    pixels.resize(count*3, 0);
    let dst = pixels[..];
    let c = frame.components[..];
    let direct = frame.adobe == 0 || (!frame.jfif && frame.adobe < 0 &&
                 c[0].id == 'R' && c[1].id == 'G' && c[2].id == 'B');
    var buffer: u8[>..] = [];
    buffer.resize(3*width, 0);
    let a = buffer[..width];
    let b = buffer[width..2*width];
    let d = buffer[2*width..];
    for y in frame.height {
        let row = y*width*3;
        upsample(a, samples, c[0], y);
        if frame.channels == 1 {
            for x in width {
                let i = row + 3*x;
                dst[i] = a[x];
                dst[i+1] = a[x];
                dst[i+2] = a[x];
            }
            continue;
        }
        upsample(b, samples, c[1], y);
        upsample(d, samples, c[2], y);
        if direct {
            for x in width {
                let i = row + 3*x;
                dst[i] = a[x];
                dst[i+1] = b[x];
                dst[i+2] = d[x];
            }
            continue;
        }
        for x in width {
            let i = row + 3*x;
            let luma: i64 = a[x];
            let cb = (b[x] as i64) - 128;
            let cr = (d[x] as i64) - 128;
            dst[i] = channel(luma + ((91881*cr + 32768) >> 16));
            dst[i+1] = channel(luma + ((32768 - 22554*cb - 46802*cr) >> 16));
            dst[i+2] = channel(luma + ((116130*cb + 32768) >> 16));
        }
    }
}
