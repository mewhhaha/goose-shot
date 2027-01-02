// A 128 MiB binding holds at most 11,184,810 triples. Keep the usual
// layout when it fits. Otherwise try a lossless palette on large images.
namespace gpu_preview;
import .gpu_preview;

const MAX_WEB_TEXELS: i64 = 11184810;

fn palette_size(n: i64) -> i64 { 256 + (n+2)/3 }

// Preflight bounds the work even for repeated views of one set of pixels.
// The final size depends on the number of distinct decoded scalar values.
fn texel_sizes(s: const Scene&) -> i64, i64 {
    var raw = 0;
    var smallest = 0;
    for texture in s.textures {
        match texture {
            Image img => {
                let n = img.width*img.height;
                let planes = if img.alpha { 2 } else { 1 };
                raw += n*planes;
                smallest += min(n,palette_size(n))*planes;
            },
            Procedural _ => {},
        }
    }
    return raw,smallest;
}

// RGB bytes decoded through the same transfer function have at most
// 256 distinct f32 values, even when there are millions of colours.
// Intern their bits, including signed zero. A 257th value leaves the
// plane uncompressed. The table always has at least 768 free slots.
struct ChannelTable {
    keys: u32[1024] = [0;1024],
    slots: u32[1024] = [0;1024],
    count: u32 = 0,
}

inline fn channel_code(table: ChannelTable&, values: float3[:], x: f32) -> u32 {
    let key = binary::bits_of_f32(x);
    var at = mix_bits(key) & 1023;
    while table.slots[at] != 0 {
        if table.keys[at] == key { return table.slots[at]-1; }
        at = (at+1) & 1023;
    }
    let id = table.count;
    if id == 256 { return id; }
    table.keys[at] = key;
    table.slots[at] = id+1;
    values[id] = rgb(x);
    table.count += 1;
    id
}

// Each integer in [0,2^24) fits exactly in one f32. Pack three RGB
// samples per float3, after 256 lookup entries. Opacity, if present,
// has its own table because it need not use the RGB transfer function.
fn palette_plane(input: const float3[:], out: float3[>..]&) -> bool {
    let base = out.len;
    out.resize(base+palette_size(input.len),float3_0);
    var table = ChannelTable {};
    let values = out[base..base+256];
    for &p,i in input {
        let r = channel_code(table,values,p.x);
        let g = channel_code(table,values,p.y);
        let b = channel_code(table,values,p.z);
        if (r|g|b) >= 256 { return false; }
        let code: f32 = r | (g<<8) | (b<<16);
        let j = base+256+i/3;
        if i%3 == 0 { out[j].x = code; }
        else if i%3 == 1 { out[j].y = code; }
        else { out[j].z = code; }
    }
    true
}

fn palette_image(input: const float3[:], n: i64, out: float3[>..]&) -> bool {
    let base = out.len;
    if palette_plane(input[..n],out) &&
        (input.len == n || palette_plane(input[n..],out)) { return true; }
    out.resize(base,float3_0);
    false
}
