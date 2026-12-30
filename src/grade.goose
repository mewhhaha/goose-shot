// Display transform for scene-linear RGB. Keep the original plate available
// for compositing, EXR output and trying different grades on a still.
import .trig;
import .window;
import .jobs;
import vec;
import binary;

enum Curve { ACES, SRGB, Linear }

struct Grade {
    exposure: f32 = 1.0,
    vignette: f32 = 0.0,
    bloom: f32 = 0.0,
    bloom_radius: f32 = 12.0,
    threshold: f32 = 1.0,
    curve: Curve = Curve.ACES,
    denoise: f32 = 0.0,
    denoise_range: f32 = 0.20,
    despeckle: bool = true,
    denoise_passes: i64 = 1,
}

struct GradeStep { edge: f32, code: u8 }

// Invert each of the 255 byte-rounding thresholds once. In linear light, the
// input to the sRGB transfer is either the exposed channel or the result
// of Krzysztof Narkowicz's ACES filmic fit. Take the positive quadratic
// root of x(2.51x+0.03) / (x(2.43x+0.59)+0.14) = y.
fn grade_edge(code: i64, curve: Curve) -> f32 {
    let v: f32 = code;
    let x = (v + 0.5) / 255.0;
    if curve == Curve.Linear { return x; }
    let y = if x <= 0.04045 { x / 12.92 } else { trig::pow((x + 0.055) / 1.055, 2.4) };
    if curve == Curve.SRGB { return y; }
    let a = 2.51 - 2.43*y;
    let b = 0.59*y - 0.03;
    (b + sqrt(b*b + 0.56*a*y)) / (2.0*a)
}

// A positive f32's exponent and top seven mantissa bits give 128 slots
// per stop. All three curves have at most one transition in each slot
// between 2^-13 and 8. One comparison resolves even near-black boundaries.
inline fn grade_slot(x: f32) -> i64 {
    clamp(((binary::bits_of_f32(x) >> 16) as i64) - 114*128, 0, 2047)
}

fn grade_table(curve: Curve, table: GradeStep[:]) {
    var start = 0;
    for code in 255 {
        let edge = grade_edge(code, curve);
        let end = grade_slot(edge) + 1;
        assert(end > start);
        for i in start..end { table[i] = GradeStep { edge, code as u8 }; }
        start = end;
    }
    for i in start..table.len { table[i] = GradeStep { 0.0, 254 }; }
}

inline fn grade_byte(x: f32, table: const GradeStep[:]) -> u8 {
    if !(x > 0.0) { return 0; }
    let step .= table[grade_slot(x)];
    step.code + (if x >= step.edge { 1 } else { 0 })
}

// Compact bilateral filter. Spatial weights [1 2 1] x [1 2 1] and a
// squared range weight attenuate noisy neighbors. Test RGB distance so
// equally bright surfaces of different colors remain separate.
fn grade_filter(src: const float3[:], width: i64, height: i64, strength: f32,
                tolerance: f32, despeckle: bool, dst: float3[:],
                first_row: i64 = 0, end_row: i64 = -1, stride: i64 = 1) {
    let scale = 0.25 / max(1.0e-12, tolerance*tolerance);
    // Precompute the row-major neighborhood for interior pixels. Moving
    // a factor of two across t*t is exact since positive t is in [2^-24,1].
    let pitch = width*stride;
    let offsets = [-pitch-stride,-pitch,-pitch+stride,-stride,stride,pitch-stride,pitch,pitch+stride];
    let gains: f32[8] = [1,2,1,2,2,1,2,1];
    let stop = if end_row < 0 { height } else { end_row };
    for y in first_row..stop {
        // Clip the 3x3 lattice before stepping across the source.
        let lo = if y >= stride { 0 } else { 1 };
        let hi = if y+stride < height { 3 } else { 2 };
        for x in width {
            let i = y*width+x;
            let c .= src[i];
            let k = scale / (c.x*c.x + c.y*c.y + c.z*c.z + 0.0012);
            var weight: f32 = 0.0;
            var r: f32 = 0.0;
            var g: f32 = 0.0;
            var b: f32 = 0.0;
            let first = if x >= stride { 0 } else { 1 };
            let end = if x+stride < width { 3 } else { 2 };
            if lo == 0 && hi == 3 && first == 0 && end == 3 && k > 0.0 {
                // The center contributes no RGB delta. Insert its exact
                // weight in sequence to preserve floating-point rounding.
                for n in 8 {
                    if n == 4 { weight += 4.0; }
                    let p .= src[i+offsets[n]];
                    let dr = p.x-c.x;
                    let dg = p.y-c.y;
                    let db = p.z-c.z;
                    let t = 1.0 - k*(dr*dr + dg*dg + db*db);
                    if t <= 0.0 { continue; }
                    let w = gains[n]*t*t;
                    weight += w;
                    r += dr*w;
                    g += dg*w;
                    b += db*w;
                }
            } else {
                for dy in lo..hi {
                    let j = y+(dy-1)*stride;
                    let row = j*width;
                    let wy: f32 = if y == j { 2.0 } else { 1.0 };
                    for dx in first..end {
                        let u = x+(dx-1)*stride;
                        let p .= src[row+u];
                        let dr = p.x-c.x;
                        let dg = p.y-c.y;
                        let db = p.z-c.z;
                        let t = 1.0 - k*(dr*dr + dg*dg + db*db);
                        if t <= 0.0 { continue; }
                        let w = wy*t*t*(if x == u { 2.0 } else { 1.0 });
                        weight += w;
                        r += dr*w;
                        g += dg*w;
                        b += db*w;
                    }
                }
            }
            // An isolated path can be much brighter than the rest of the
            // neighborhood. A bilateral filter by itself preserves it as
            // an edge. Require both a weak local match and a single peak
            // above every neighbor before treating it as an impulse.
            if despeckle && weight < 10.0 && (end-first)*(hi-lo) >= 4 {
                var brightest: f32 = 0.0;
                var high = float3_0;
                var darkest: f32 = 1.0e30;
                var mean = float3_0;
                for dy in lo..hi {
                    let j = y+(dy-1)*stride;
                    for dx in first..end {
                        let u = x+(dx-1)*stride;
                        if j == y && u == x { continue; }
                        let v .= src[j*width+u];
                        brightest = max(brightest,v.x+v.y+v.z);
                        darkest = min(darkest,v.x+v.y+v.z);
                        high.x = max(high.x,v.x); high.y = max(high.y,v.y); high.z = max(high.z,v.z);
                        mean += v;
                    }
                }
                let intensity = c.x+c.y+c.z;
                mean /= (end-first)*(hi-lo)-1;
                let light = mean.x+mean.y+mean.z;
                // A colored caustic can stand out in just one channel.
                // Apply the softer threshold only on a smooth background,
                // or an isolated sample at an edge could inherit its color.
                let spike = (c.x > high.x*1.15+0.002 && c.x > mean.x*1.25) ||
                            (c.y > high.y*1.15+0.002 && c.y > mean.y*1.25) ||
                            (c.z > high.z*1.15+0.002 && c.z > mean.z*1.25);
                if (intensity > brightest*1.5+0.006 && intensity > 1.65*light) ||
                   (spike && intensity > light*1.055 && brightest <= light*1.18+0.002 && darkest >= light*0.82-0.002) {
                    // A tiny fraction of a very bright path can still
                    // saturate the display. Fade isolated peaks faster.
                    dst[i] = lerp(mean,c,(1.0-strength)*(1.0-strength));
                    continue;
                }
            }
            let a = strength / weight;
            dst[i] = float3 { c.x+r*a, c.y+g*a, c.z+b*a };
        }
    }
}

// Estimate the remaining variation on a wider lattice after the first
// bilateral pass. Both pixels contribute to the range scale, so a noisy
// dark center can draw support from slightly brighter neighbors too.
fn refine_rows(src: const float3[:], dst: float3[:], width: i64, height: i64,
               lo: i64, hi: i64, step: i64, strength: f32, tolerance: f32, despeckle: bool) {
    let scale = 0.25 / max(1.0e-12, tolerance*tolerance);
    for y in lo..hi {
        let complete = y >= step && y+step < height;
        let upper = max(0,y-step)*width;
        let lower = min(height-1,y+step)*width;
        let top = src[upper..upper+width];
        let middle = src[y*width..(y+1)*width];
        let bottom = src[lower..lower+width];
        for x in width {
            let i = y*width+x;
            let c .= middle[x];
            let cx = c.x;
            let cy = c.y;
            let cz = c.z;
            let base = cx*cx + cy*cy + cz*cz + 0.0024;
            var weight: f32 = 4.0;
            var r: f32 = 0;
            var g: f32 = 0;
            var b: f32 = 0;
            var sx: f32 = 0;
            var sy: f32 = 0;
            var sz: f32 = 0;
            var squares: f32 = 0;
            var nearest: f32 = 1.0e30;
            let full = complete && x >= step && x+step < width;

            // Keep each tap scalar. Preserve the order of the horizontal
            // and vertical weights, including the two multiplies by t.
            inline fn tap(p: const float3&, wy: f32, wx: f32, gather: bool) {
                let dr = p.x-cx;
                let dg = p.y-cy;
                let db = p.z-cz;
                let d2 = dr*dr + dg*dg + db*db;
                if gather {
                    sx += dr;
                    sy += dg;
                    sz += db;
                    nearest = min(nearest,d2);
                    squares += d2;
                }
                let norm = base + p.x*p.x + p.y*p.y + p.z*p.z;
                let t = 1.0 - scale*d2/norm;
                if t <= 0.0 { return; }
                let w = wy*t*t*wx;
                weight += w;
                r += dr*w;
                g += dg*w;
                b += db*w;
            }

            // The complete lattice has eight neighbors in row-major order.
            // At the borders omit missing taps instead of repeating pixels.
            if full {
                tap(top[x-step],1,1,despeckle);
                tap(top[x],1,2,despeckle);
                tap(top[x+step],1,1,despeckle);
                tap(middle[x-step],2,1,despeckle);
                tap(middle[x+step],2,1,despeckle);
                tap(bottom[x-step],1,1,despeckle);
                tap(bottom[x],1,2,despeckle);
                tap(bottom[x+step],1,1,despeckle);
            } else {
                for j in 3 {
                    let ty = y + (j-1)*step;
                    if ty < 0 || ty >= height { continue; }
                    let row = ty*width;
                    let wy: f32 = if j == 1 { 2.0 } else { 1.0 };
                    for u in 3 {
                        let tx = x + (u-1)*step;
                        if tx < 0 || tx >= width || (j == 1 && u == 1) { continue; }
                        tap(src[row+tx],wy,if u == 1 { 2.0 } else { 1.0 },false);
                    }
                }
            }

            // Detect both bright and dark outliers in a smooth 3x3 patch.
            // An adjacent matching sample protects dots and narrow lines.
            if full && despeckle {
                let dx = sx*0.125;
                let dy = sy*0.125;
                let dz = sz*0.125;
                let shift = dx*dx + dy*dy + dz*dz;
                let variance = max(0.0,0.125*squares-shift);
                let mean = float3 { cx+dx,cy+dy,cz+dz };
                if shift > 5.0*variance && nearest > shift*0.125 &&
                   variance < 0.02*(dot(mean,mean)+0.0012) {
                    dst[i] = lerp(mean,c,(1.0-strength)*(1.0-strength));
                    continue;
                }
            }
            let a = strength/weight;
            dst[i] = float3 { cx+r*a, cy+g*a, cz+b*a };
        }
    }
}

fn refine_stride(stride: i64, i: i64) -> i64 {
    if stride == 1 { 1<<i } else if i < 2 { stride<<i } else { 1<<(i-2) }
}

// Every denoising pass reads the previous pass. Bloom then projects
// through one bilinear footprint, blurs and reconstructs through another.
// Each lattice cell spans at most pitch pixels. Allow one further cell
// for rounding the kernel radius up to the nearest whole tap.
fn grade_margin(grade: Grade, stride: i64, frame_width: i64, frame_height: i64) -> i64 {
    var margin = 0;
    if grade.denoise > 0.0 && grade.denoise_range > 0.0 {
        margin = stride;
        for i in clamp(grade.denoise_passes,1,5)-1 { margin += refine_stride(stride,i); }
    }
    let size = max(frame_width,frame_height);
    if grade.bloom > 0.0 && grade.bloom_radius > 0.0 && grade.exposure > 0.0 {
        let radius = min(grade.bloom_radius,2.0*size);
        let pitch = max(1,(radius/3.0) as! i64);
        margin += (ceil(1.5*radius) as! i64) + 3*pitch + 1;
    }
    min(size,margin)
}

// Keep shared pages on their own data stack. A pass joins its workers
// before the next one reads across the strip boundaries.
var filter_pages: float3[>..] = [];
var filter_shared = false;

// Premultiplied filtering with fixed geometric coverage. Compare straight
// colors for the bilateral weights and normalize by covered area. A missed
// ray cannot darken an opaque neighbor or grow a silhouette.
fn covered_rows(src: const float3[:], alpha: const f32[:], dst: float3[:],
                width: i64, height: i64, first: i64, end: i64, step: i64,
                strength: f32, tolerance: f32, despeckle: bool) {
    let scale = 0.25/max(1e-12,tolerance*tolerance);
    for y in first..end {
        for x in width {
            let i = y*width+x;
            let a = alpha[i];
            if a <= 0.0 { dst[i] = float3_0; continue; }
            let center = src[i]/a;
            let k = scale/(length_sq(center)+0.0012);
            var weight = 4.0*a;
            var sum = src[i]*4.0;
            var high: f32 = 0.0;
            var area: f32 = 0.0;
            var neighbors = float3_0;
            for dy in [-1,0,1] {
                let v = y+dy*step;
                if v < 0 || v >= height { continue; }
                for dx in [-1,0,1] {
                    let u = x+dx*step;
                    if u < 0 || u >= width || (dy == 0 && dx == 0) { continue; }
                    let j = v*width+u;
                    if alpha[j] <= 0.0 { continue; }
                    let color = src[j]/alpha[j];
                    let t = max(0.0,1.0-k*length_sq(color-center));
                    let w = t*t*(if dx == 0 || dy == 0 { 2.0 } else { 1.0 });
                    weight += alpha[j]*w;
                    sum += src[j]*w;
                    if despeckle {
                        high = max(high,color.x+color.y+color.z);
                        neighbors += src[j];
                        area += alpha[j];
                    }
                }
            }
            var value = sum/weight;
            if despeckle && area >= 3.0 && weight < 10.0 && center.x+center.y+center.z > 1.5*high+0.006 {
                value = neighbors/area;
            }
            dst[i] = lerp(src[i],value*a,strength);
        }
    }
}

fn filter_display(src: const float3[:], width: i64, height: i64, grade: Grade, out: u8[:], jobs: i64, stride: i64 = 1,
                  area: Window = Window {}, frame_width: i64 = 0, frame_height: i64 = 0,
                  alpha: const f32[:] = []) {
    let passes = clamp(grade.denoise_passes,1,5);
    let size = src.len;
    let needed = (if passes == 1 { size } else { 2*size }) + 2*GUARD;
    // Even a 320x180 review can split the bilateral taps across two
    // workers. Keep the larger per-worker budget when scaling beyond four.
    let lanes = max(size/65536,min(4,size/24576));
    var n = min(clamp(jobs,1,64),min(height,max(1,lanes)));
    if filter_pages.len < needed {
        filter_pages.resize(needed,float3_0);
        filter_shared = false;
    }
    if n > 1 && !filter_shared {
        filter_shared = share_rgb(filter_pages,12) != 0;
        if !filter_shared { n = 1; }
    }
    let strength = min(grade.denoise,1.0);
    var tolerance = grade.denoise_range;
    let first = filter_pages[GUARD..GUARD+size];
    workers(n) { lane, total =>
        if alpha.len == 0 {
            grade_filter(src,width,height,strength,tolerance,grade.despeckle,first,
                         height*lane/total,height*(lane+1)/total,stride);
        } else {
            covered_rows(src,alpha,first,width,height,height*lane/total,height*(lane+1)/total,
                         stride,strength,tolerance,grade.despeckle);
        }
    };
    var result = first;
    if passes > 1 {
        var target = filter_pages[GUARD+size..GUARD+2*size];
        for i in passes-1 {
            tolerance *= 0.66666667;
            // Nearby pixels can carry the same path. Sample other blocks
            // first, then return to pixel spacing to soften grid boundaries.
            let step = refine_stride(stride,i);
            let check = grade.despeckle && (i == 0 || stride > 1);
            workers(n) { lane, total =>
                if alpha.len == 0 {
                    refine_rows(result,target,width,height,height*lane/total,height*(lane+1)/total,
                                step,strength,tolerance,check);
                } else {
                    covered_rows(result,alpha,target,width,height,height*lane/total,height*(lane+1)/total,
                                 step,strength,tolerance,check);
                }
            };
            swap(result,target);
        }
    }
    grade_display(result,width,height,grade,out,area,frame_width,frame_height,jobs,alpha);
}

struct BloomTap { a: i64, b: i64, t: f32 }
root struct BloomGrid {
    x: BloomTap[>..] = [],
    y: BloomTap[>..] = [],
    light: float3[>..] = [],
}

// Only allocate lattice cells touched by this window. Evaluate coordinates
// with the full frame scale before translating to local array indices.
struct BloomAxis { origin: i64, first: i64, count: i64, scale: f32 }

fn bloom_span(origin: i64, pixels: i64, frame: i64, cells: i64) -> BloomAxis {
    let scale: f32 = cells / (frame as f32);
    let first = min(cells-1,max(0.0,(origin+0.5)*scale-0.5) as! i64);
    let last = min(cells-1,1+(max(0.0,(origin+pixels-0.5)*scale-0.5) as! i64));
    BloomAxis { origin,first,last-first+1,scale }
}

// Linear weights for both projecting highlights onto the blur lattice
// and reconstructing the halo. Track total weight per cell so a uniform
// field stays uniform at the borders and on odd-sized frames.
fn bloom_axis(src: i64, count: i64, stride: i64, taps: BloomTap[>..]&, norm: f32[>..]&,
              axis: BloomAxis = BloomAxis { 0,0,0,0 }) {
    norm.resize(count, 0.0);
    taps.resize(src, BloomTap { 0, 0, 0.0 });
    let scale: f32 = if axis.count > 0 { axis.scale } else { count / (src as f32) };
    for i in src {
        let pos = max(0.0, (axis.origin+i + 0.5)*scale - 0.5);
        let a = min(count-1, (pos as! i64)-axis.first);
        let b = min(count-1, a+1);
        let t: f32 = pos-(a+axis.first);
        norm[a] += 1.0-t;
        norm[b] += t;
        taps[i] = BloomTap { a*stride, b*stride, t };
    }
    // A boundary tap can have zero weight when the pitch is one.
    for &w in norm { if w > 0.0 { w = 1.0 / w; } }
}

// Sample a Gaussian out to three standard deviations. The lattice pitch
// grows with the requested radius, keeping the kernel small at any size.
fn bloom_blur(src: const float3[:], dst: float3[:], count: i64, lines: i64,
              stride: i64, line_step: i64, radius: f32) {
    let n = min(count-1, ceil(1.5*radius) as! i64);
    var kernel: f32[>..] = [];
    var sum: f32 = 1.0;
    let k = -2.88539008 / max(radius*radius, 1.0e-12);
    for i in 1..n+1 {
        let w = trig::exp2(k*i*i);
        kernel.push(w);
        sum += 2.0*w;
    }
    let inv = 1.0 / sum;
    for y in lines {
        let row = y*line_step;
        for x in count {
            let i = row+x*stride;
            var p = src[i];
            for w, j in kernel {
                let a = row + max(0, x-j-1)*stride;
                let b = row + min(count-1, x+j+1)*stride;
                p += (src[a] + src[b]) * w;
            }
            dst[i] = p * inv;
        }
    }
}

fn bloom_prepare(src: const float3[:], width: i64, height: i64, grade: Grade, grid: BloomGrid&,
                 area: Window = Window {}, frame_width: i64 = 0, frame_height: i64 = 0) {
    let fw = if frame_width > 0 { frame_width } else { width };
    let fh = if frame_width > 0 { frame_height } else { height };
    let radius = min(grade.bloom_radius, 2.0*max(fw, fh));
    let pitch = max(1, (radius / 3.0) as! i64);
    let cols = (fw + pitch - 1) / pitch;
    let rows = (fh + pitch - 1) / pitch;
    let ax = bloom_span(area.x,width,fw,cols);
    let ay = bloom_span(area.y,height,fh,rows);
    let w = ax.count;
    let h = ay.count;
    var nx: f32[>..] = [];
    var ny: f32[>..] = [];
    bloom_axis(width, w, 1, grid.x, nx, ax);
    bloom_axis(height, h, w, grid.y, ny, ay);
    grid.light.resize(w*h, float3_0);
    // Threshold in exposed light, with one gain per pixel to retain hue.
    let cutoff = max(0.0, grade.threshold) / grade.exposure;
    var visible = false;
    for y in height {
        let v = grid.y[y];
        for x in width {
            let p .= src[y*width+x];
            let peak = max(p.x, max(p.y, p.z));
            if !(peak > cutoff) { continue; }
            visible = true;
            let u = grid.x[x];
            let light = float3 { max(0.0,p.x), max(0.0,p.y), max(0.0,p.z) } * ((1.0 - cutoff/peak) * grade.bloom);
            let top = light * (1.0 - v.t);
            let bottom = light * v.t;
            grid.light[v.a+u.a] += top * (1.0-u.t);
            grid.light[v.a+u.b] += top * u.t;
            grid.light[v.b+u.a] += bottom * (1.0-u.t);
            grid.light[v.b+u.b] += bottom * u.t;
        }
    }
    if !visible { grid.light.clear(); return; }
    for y in h {
        for x in w { grid.light[y*w+x] *= nx[x]*ny[y]; }
    }
    var tmp: float3[>..] = [];
    tmp.resize(w*h, float3_0);
    bloom_blur(grid.light, tmp, w, h, 1, w, radius*cols/fw);
    bloom_blur(tmp, grid.light, h, w, w, 1, radius*rows/fh);
}

// Forked workers need dedicated, retained pages. A caller's output
// can live on a temporary data stack, so never share it directly.
extern fn share_display(buf: u8[:], stride: i64) -> i32 = "wt_memory_share";
var display_pages: u8[>..] = [];
var display_shared = false;

fn grade_display(src: const float3[:], width: i64, height: i64, grade: Grade, dst: u8[:],
                 area: Window = Window {}, frame_width: i64 = 0, frame_height: i64 = 0, jobs: i64 = 1,
                 alpha: const f32[:] = []) {
    var table: GradeStep[2048] = [GradeStep { 0.0, 0 }; 2048];
    grade_table(grade.curve, table);
    let exposure = max(0.0, grade.exposure);
    let vignette = clamp(grade.vignette, 0.0, 1.0);
    var grid = BloomGrid {};
    if grade.bloom > 0.0 && grade.bloom_radius > 0.0 && exposure > 0.0 {
        bloom_prepare(src,width,height,grade,grid,area,frame_width,frame_height);
    }
    let n = min(clamp(jobs,1,64),min(height,max(1,src.len/131072)));
    if n > 1 {
        let padding = 4*GUARD;
        let size = 3*src.len;
        if display_pages.len < size+2*padding {
            display_pages.resize(size+2*padding,0);
            display_shared = false;
        }
        if !display_shared { display_shared = share_display(display_pages,1) != 0; }
        if display_shared {
            let buffer = display_pages[padding..padding+size];
            workers(n) { lane,total =>
                grade_rows(src,width,height,exposure,vignette,table,grid,buffer,area,frame_width,frame_height,
                           height*lane/total,height*(lane+1)/total,alpha);
            };
            dst[..size].move_from(buffer);
            return;
        }
    }
    grade_rows(src,width,height,exposure,vignette,table,grid,dst,area,frame_width,frame_height,0,height,alpha);
}

fn grade_rows(src: const float3[:], width: i64, height: i64, exposure: f32, vignette: f32,
              table: const GradeStep[:], grid: const BloomGrid&, dst: u8[:], area: Window,
              frame_width: i64, frame_height: i64, start: i64, end: i64, alpha: const f32[:] = []) {
    let glow = grid.light.len > 0;
    if !glow && vignette == 0.0 && alpha.len == 0 {
        for &p, offset in src[start*width..end*width] {
            let i = start*width+offset;
            dst[3*i] = grade_byte(p.x*exposure, table);
            dst[3*i+1] = grade_byte(p.y*exposure, table);
            dst[3*i+2] = grade_byte(p.z*exposure, table);
        }
        return;
    }
    let cx: f32 = (if frame_width > 0 { frame_width } else { width })-1;
    let cy: f32 = (if frame_width > 0 { frame_height } else { height })-1;
    let inv = 1.0 / max(1.0, cx*cx + cy*cy);
    let loss = vignette*inv*inv;
    for y in start..end {
        let dy = 2*(y+area.y) - cy;
        let row = y*width;
        let input = src[row..row+width];
        let output = dst[row*3..(row+width)*3];
        let zero = BloomTap { 0, 0, 0.0 };
        let v = if glow { grid.y[y] } else { zero };
        for &p, x in input {
            let dx = 2*(x+area.x) - cx;
            let r2 = dx*dx + dy*dy;
            var gain = exposure * (1.0 - loss*r2*r2);
            // Bloom sees covered light. Return to straight RGB before the
            // nonlinear display curve, leaving uncovered pixels black.
            if alpha.len > 0 {
                let a = alpha[row+x];
                gain = if a > 0.0 { gain/a } else { 0.0 };
            }
            var r = p.x;
            var g = p.y;
            var b = p.z;
            if glow {
                let u .= grid.x[x];
                let top = lerp(grid.light[v.a+u.a], grid.light[v.a+u.b], u.t);
                let bottom = lerp(grid.light[v.b+u.a], grid.light[v.b+u.b], u.t);
                let halo = lerp(top, bottom, v.t);
                r += halo.x;
                g += halo.y;
                b += halo.z;
            }
            output[3*x] = grade_byte(r*gain, table);
            output[3*x+1] = grade_byte(g*gain, table);
            output[3*x+2] = grade_byte(b*gain, table);
        }
    }
}

fn develop(src: const float3[:], width: i64, height: i64, grade: Grade,
           out: u8[>..]&, jobs: i64 = 1, shade_block: i64 = 1,
           area: Window = Window {}, frame_width: i64 = 0, frame_height: i64 = 0,
           alpha: const f32[:] = []) {
    assert(alpha.len == 0 || alpha.len == src.len);
    assert(width > 0 && height > 0 && src.len/width == height && src.len%width == 0);
    if frame_width > 0 {
        assert(area.width == width && area.height == height && area.x >= 0 && area.y >= 0 &&
               area.x+width <= frame_width && area.y+height <= frame_height);
    }
    let region = if frame_width > 0 { area } else { Window {} };
    out.resize(3*src.len, 0);
    if grade.denoise > 0.0 && grade.denoise_range > 0.0 {
        assert(shade_block == 1 || shade_block == 2 || shade_block == 4);
        filter_display(src,width,height,grade,out,jobs,shade_block,region,frame_width,frame_height,alpha);
    } else {
        grade_display(src,width,height,grade,out,region,frame_width,frame_height,jobs,alpha);
    }
}
