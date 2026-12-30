// Compare actual published float PFM plates. The optional contact sheet
// uses the film's display transform for the two beauty references.
import shot from "../src";

fn code(x: f32, scale: f32) -> u8 {
    (255*sqrt(clamp(x*scale,0.0,1.0))+0.5) as u8
}

fn main() {
    let a = args();
    if a.len != 5 && a.len != 6 { fail("expected CPU/GL color, CPU/GL depth and optionally an output PNG"); }
    var cpu: float3[>..] = [];
    var device: float3[>..] = [];
    var z: float3[>..] = [];
    var test_z: float3[>..] = [];
    let width,height,error = load_hdr(a[1],cpu);
    if error.len != 0 { fail(error); }
    let w,h,err = load_hdr(a[2],device);
    if err.len != 0 || w != width || h != height { fail("invalid device color"); }
    let w0,h0,err0 = load_hdr(a[3],z);
    if err0.len != 0 || w0 != width || h0 != height { fail("invalid CPU depth"); }
    let w1,h1,err1 = load_hdr(a[4],test_z);
    if err1.len != 0 || w1 != width || h1 != height { fail("invalid device depth"); }
    let sheet = a.len == 6;
    let stride = width*2+4;
    var preview: u8[>..] = [];
    if sheet {
        preview.resize(stride*(height*2+4)*3,20);
        for src,side in [cpu[..],device[..]] {
            var bytes: u8[>..] = [];
            develop(src,width,height,Grade {},bytes);
            for y in height {
                let offset = 3*(y*stride+side*(width+4));
                for j in width*3 { preview[offset+j] = bytes[3*y*width+j]; }
            }
        }
    }
    var rgb_sum: f64 = 0;
    var depth_sum: f64 = 0;
    var relative_sum: f64 = 0;
    var color_peak: f32 = 0;
    var depth_peak: f32 = 0;
    var mismatched = 0;
    var color_errors = 0;
    var depth_errors = 0;
    for p,i in cpu {
        let q = device[i];
        let d = z[i].x;
        let t = test_z[i].x;
        if d < 0 || t < 0 || z[i] != rgb(d) || test_z[i] != rgb(t) { fail("invalid axial depth"); }
        let diff = p-q;
        let dr = abs(diff.x);
        let dg = abs(diff.y);
        let db = abs(diff.z);
        let distance = abs(d-t);
        let relative = distance/max(1.0,max(d,t));
        let color = max(dr,max(dg,db));
        let mask = (d == 0) != (t == 0);
        rgb_sum += dr+dg+db;
        depth_sum += distance;
        relative_sum += relative;
        color_peak = max(color_peak,color);
        depth_peak = max(depth_peak,distance);
        if color > 0.002 { color_errors++; }
        if relative > 0.0001 { depth_errors++; }
        if mask { mismatched++; }
        if sheet {
            let at = 3*((height+4+i/width)*stride+i%width);
            let right = at+3*(width+4);
            preview[at] = code(dr,40000);
            preview[at+1] = code(dg,40000);
            preview[at+2] = code(db,40000);
            preview[right] = if mask { 255 } else { 0 };
            preview[right+1] = if mask { 0 } else { code(relative,160000) };
            preview[right+2] = code(relative,160000);
        }
    }
    if sheet {
        let problem = save_rgb(a[5],stride,height*2+4,preview);
        if problem.len > 0 { fail(problem); }
    }
    let n: f64 = cpu.len;
    print("{\"pixels\":",cpu.len,",\"color_mae\":",rgb_sum/(3*n),",\"color_max\":",color_peak,
          ",\"depth_mae\":",depth_sum/n,",\"depth_max\":",depth_peak,",\"relative_mae\":",relative_sum/n,
          ",\"color_outliers\":",color_errors,",\"depth_outliers\":",depth_errors,",\"mask_outliers\":",mismatched,"}");
}
