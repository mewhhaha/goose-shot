// The standalone wtime target supplies WebAssembly sqrt, floor and ceil,
// but has no libm. Keep scene math in Goose on every target. These functions
// are for geometry and shading (angles in radians), not a general libm.
namespace trig;
import math;
import std;
import binary;

// Reduce to [-pi/4, pi/4] before applying the sine or cosine series.
// Splitting pi/2 keeps cancellation small near the coordinate axes.
fn arc(x: f64, phase: i64) -> f64 {
    if !is_finite(x) || abs(x) > 1.0e12 { return NAN; }
    let n = floor(x * 0.63661977236758134308 + 0.5);
    let r = (x - n * 1.57079632673412561417) - n * 6.07710050650619225e-11;
    let q = (n as i64 + phase) & 3;
    let z = r * r;
    var y: f64 = 0.0;
    if (q & 1) == 0 {
        y = r * (1.0 + z * (-1.0/6.0 + z * (1.0/120.0 + z * (-1.0/5040.0
            + z * (1.0/362880.0 + z * (-1.0/39916800.0
            + z * (1.0/6227020800.0 - z/1307674368000.0)))))));
    } else {
        y = 1.0 + z * (-0.5 + z * (1.0/24.0 + z * (-1.0/720.0
            + z * (1.0/40320.0 + z * (-1.0/3628800.0 + z * (1.0/479001600.0
            + z * (-1.0/87178291200.0 + z/20922789888000.0)))))));
    }
    if q >= 2 { -y } else { y }
}

fn sin(x: f64) -> f64 { arc(x, 0) }
fn cos(x: f64) -> f64 { arc(x, 1) }
fn sin(x: f32) -> f32 { arc(x, 0) as f32 }
fn cos(x: f32) -> f32 { arc(x, 1) as f32 }
fn tan(x: f32) -> f32 { (arc(x, 0) / arc(x, 1)) as f32 }

fn atan2(y: f64, x: f64) -> f64 {
    let a = abs(x);
    let b = abs(y);
    if a == 0.0 && b == 0.0 { return 0.0; }
    var r = min(a, b) / max(a, b);
    var angle = 0.0;
    if r > 0.414213562373095 {
        angle = 0.25 * PI;
        r = (r - 1.0) / (r + 1.0);
    }
    let z = -r * r;
    var t = 1.0 / 39.0;
    for i in 19 { t = 1.0 / (37 - i * 2) + z * t; }
    angle += r * t;
    if b > a { angle = 0.5 * PI - angle; }
    if x < 0.0 { angle = PI - angle; }
    if y < 0.0 { -angle } else { angle }
}

fn atan2(y: f32, x: f32) -> f32 { atan2(y as f64, x as f64) as f32 }

// Arguments outside [-1,1] clamp to the nearest end.
fn asin(x: f32) -> f32 { let s = clamp(x,-1.0,1.0); atan2(s,sqrt(max(0.0,(1-s)*(1+s)))) }
fn acos(x: f32) -> f32 { let c = clamp(x,-1.0,1.0); atan2(sqrt(max(0.0,(1-c)*(1+c))),c) }

// exp2 and log2 on normal f32 inputs, for tone mapping and texture work.
fn exp2(x: f32) -> f32 {
    if x < -126.0 { return 0.0; }
    if x >= 127.5 { return 3.4028234e38; }
    let n = floor(x + 0.5);
    let y = (x - n) * 0.69314718056;
    let m = 1.0 + y * (1.0 + y * (0.5 + y * (0.16666667 + y * (0.041666667
          + y * (0.0083333333 + y * (0.00138888889 + y * 0.0001984127))))));
    binary::f32_of_bits(((n as i32 + 127) as u32) << 23) * m
}

fn log2(x: f32) -> f32 {
    let bits = binary::bits_of_f32(max(x, 1.1754944e-38));
    let n = (bits >> 23) as i32 - 127;
    let f = binary::f32_of_bits((bits & 0x7fffff) | 0x3f800000);
    let a = (f - 1.0) / (f + 1.0);
    let z = a * a;
    n + 2.88539008178 * a * (1.0 + z * (0.3333333333 + z * (0.2
        + z * (0.14285714286 + z * (0.11111111111 + z * (0.09090909091 + z * 0.07692307692))))))
}

fn pow(x: f32, y: f32) -> f32 {
    if x <= 0.0 { return 0.0; }
    exp2(y * log2(x))
}
