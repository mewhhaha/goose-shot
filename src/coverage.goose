// Resolve visible camera samples without touching environment illumination.
// Spatial hits are exact counts. Shutter samples have equal duration.
namespace coverage;
import .render;

fn accumulate(alpha: f32[>..]&, cfg: Render, area: Window, pixels: const float3[:]) {
    if alpha.len == 0 { alpha.resize(pixels.len,0.0); }
    assert(alpha.len == area.width*area.height);
    if cfg.pass == Pass.Depth {
        // The depth pass always has one spatial sample per shutter time.
        for p,i in pixels { if p.x > 0.0 { alpha[i] += 1.0; } }
    } else {
        for y in area.height {
            let start = GUARD+(y+area.y)*cfg.width+area.x;
            let row = coverage_pages.storage[start..start+area.width];
            for count,x in row { alpha[y*area.width+x] += count; }
        }
    }
}

fn resolve(alpha: f32[:], cfg: Render, temporal: i64) {
    let count: f32 = temporal*(if cfg.pass == Pass.Depth { 1 } else { cfg.spp });
    for &a in alpha { a = clamp(a/count,0.0,1.0); }
}

// The display transform has already divided the linear RGB by coverage.
// Work backwards to expand the RGB triplets in place. Transparent pixels
// have canonical black RGB, including those rounded down to alpha zero.
fn pack(bytes: u8[>..]&, alpha: const f32[:]) {
    assert(bytes.len == alpha.len*3);
    bytes.resize(4*alpha.len,0);
    for j in alpha.len {
        let i = alpha.len-j-1;
        let a = floor(clamp(alpha[i],0.0,1.0)*255.0+0.5) as u8;
        bytes[4*i+3] = a;
        bytes[4*i+2] = if a == 0 { 0 } else { bytes[3*i+2] };
        bytes[4*i+1] = if a == 0 { 0 } else { bytes[3*i+1] };
        bytes[4*i] = if a == 0 { 0 } else { bytes[3*i] };
    }
}
