// Isotropic GGX with Smith masking, Schlick Fresnel, a diffuse substrate,
// and a dielectric top coat. All material colors and lights are linear RGB.
// The directional albedo integral follows the isotropic case of Bloodshot's
// bsdf.c (see NOTICE) so the reflectance of rough surfaces stays comparable.
import .world;

let INV_PI: f32 = 0.31830988618;

inline fn fifth(x: f32) -> f32 { let y = x*x; y * y * x }
inline fn sq(x: f32) -> f32 { x*x }
inline fn cosine(x: f32) -> f32 { clamp(x, 0.0, 1.0) }
inline fn normal_f0(ior: f32) -> f32 { sq((ior - 1.0) / (ior + 1.0)) }
inline fn smith(mu: f32, a2: f32) -> f32 {
    2.0 * mu / (mu + sqrt(a2 + mu * mu * (1.0 - a2)))
}

inline fn smith_denominator(nv: f32, a2: f32) -> f32 {
    nv + sqrt(a2 + (1.0 - a2)*nv*nv)
}

// GGX distribution times the separable Smith term divided by 4 n.v.
// The n.l factor from the rendering equation is already included.
inline fn specular(nv: f32, nl: f32, nh: f32, a2: f32) -> f32 {
    masked_specular(smith_denominator(nv,a2),nl,nh,a2)
}

inline fn masked_specular(gv: f32, nl: f32, nh: f32, a2: f32) -> f32 {
    let d = sq(nh) * (a2 - 1.0) + 1.0;
    let gl = smith_denominator(nl,a2);
    a2 * nl * INV_PI / max(d * d * gv * gl, 1.0e-20)
}

struct Finish {
    f0: float3, kd: float3, a2: f32, dielectric: f32, tail: f32, rough: f32,
    coat: f32, coat_a2: f32, glossy: bool,
}

fn finish(m: const Material&) -> Finish {
    let d = normal_f0(m.ior);
    let rough = clamp(m.roughness, 0.02, 1.0);
    let f0 = lerp(rgb(d), m.albedo, m.metallic);
    let kd = m.albedo * ((1.0 - m.metallic) * (1.0 - m.transmission));
    return Finish { f0, kd, sq(sq(rough)), d, min(1.0, d * 25.0), rough,
                    m.clearcoat, sq(sq(max(0.02, m.coat_roughness))), d > 0.0 || m.metallic > 0.0 };
}

// 28 elevation knots, denser near grazing. Only rows actually used by
// this scene are integrated. The table is shared by all workers and rays.
root struct Energy {
    data: float2[>..] = [],
    ready: bool[28] = [false; 28],
    disk: float2[>..] = [],
}

fn integrate_row(lut: Energy&, row: i64) {
    if lut.ready[row] { return; }
    if lut.disk.len == 0 {
        lut.data.resize(28*28, float2_0);
        for i in 512 {
            var j = i;
            var rev = 0;
            for k in 9 { rev = (rev << 1) | (j & 1); j >>= 1; }
            let angle = TAU * (i + 0.5) / 512.0;
            let r = sqrt((rev + 0.5) / 512.0);
            lut.disk.push(float2 { (trig::cos(angle)*r) as f32, (trig::sin(angle)*r) as f32 });
        }
    }
    let r: f32 = row;
    let a = max(0.0004, sq(r / 27.0));
    for i in 28 {
        let k: f32 = i;
        let vz = max(0.0001, sq(k / 27.0));
        let vy = sqrt(1.0 - vz*vz);
        let s = unit(v(0, vy*a, vz));
        let weight = 0.5 * (1.0 + s.z);
        var all: f32 = 0.0;
        var edge: f32 = 0.0;
        for p in lut.disk {
            let y = lerp(sqrt(max(0.0, 1.0 - p.x*p.x)), p.y, weight);
            let z = sqrt(max(0.0, 1.0 - p.x*p.x - y*y));
            let h = unit(v(-a*p.x, a*(s.y*z - s.z*y), max(0.0, s.y*y + s.z*z)));
            let vh = vy*h.y + vz*h.z;
            let lz = 2.0 * vh * h.z - vz;
            if lz > 0.0 {
                let g = smith(lz, a*a);
                all += g;
                edge += g * fifth(1.0 - cosine(vh));
            }
        }
        lut.data[row*28+i] = float2 { all * 0.001953125, edge * 0.001953125 };
    }
    lut.ready[row] = true;
}

fn prepare_energy(lut: Energy&, rough: f32) {
    let j = min(26, (rough * 27.0) as! i64);
    integrate_row(lut, j);
    integrate_row(lut, j+1);
}

fn energy(lut: const Energy&, nv: f32, rough: f32) -> float2 {
    let x = sqrt(min(1.0, nv)) * 27.0;
    let y = rough * 27.0;
    let ix = min(26.0, floor(x));
    let iy = min(26.0, floor(y));
    let k = 28*small_index(iy) + small_index(ix);
    // Bound the two pairs of knots together. The second row is one
    // table width below the first.
    let knots = lut.data[k..k+30];
    let a = lerp(knots[0], knots[1], x-ix);
    let b = lerp(knots[28], knots[29], x-ix);
    lerp(a, b, y-iy)
}

// These terms only depend on the material and outgoing direction. Reuse
// them across light samples, their PDFs and the continuation at this hit.
struct ViewTerms {
    wo: float3, nv: f32,
    compensation: f32, substrate: f32, base_gv: f32, coat_gv: f32,
}

fn view_terms(f: const Finish&, lut: const Energy&, wo: float3, nv: f32) -> ViewTerms {
    if !f.glossy && f.coat == 0.0 { return ViewTerms { wo,nv,0,1,0,0 }; }
    let e = energy(lut, nv, f.rough);
    let compensation = (1.0 - e.x) / max(0.0001, e.x);
    let d = f.dielectric;
    let substrate = 1.0 - (1.0 + d * compensation) * (d*e.x + (1.0-d)*f.tail*e.y);
    let base = if f.glossy { smith_denominator(nv,f.a2) } else { 0.0 };
    let coat = if f.coat > 0.0 { smith_denominator(nv,f.coat_a2) } else { 0.0 };
    ViewTerms { wo,nv,compensation,substrate,base,coat }
}

fn evaluate(f: const Finish&, lut: const Energy&, nv: f32, nl: f32, vh: f32, nh: f32) -> float3 {
    if nl <= 0.0 { return float3_0; }
    let view = view_terms(f,lut,float3_0,nv);
    evaluate_view(f,view,nl,vh,nh)
}

fn evaluate_view(f: const Finish&, view: const ViewTerms&, nl: f32, vh: f32, nh: f32) -> float3 {
    if !f.glossy && f.coat == 0.0 { return f.kd * (nl * INV_PI); }
    let p5 = fifth(1.0 - cosine(vh));
    let diffuse = max(0.0, min((1.0 - f.dielectric)*(1.0 - f.tail*p5), view.substrate));
    let kd = diffuse * nl * INV_PI;
    var red = f.kd.x * kd;
    var green = f.kd.y * kd;
    var blue = f.kd.z * kd;
    // Keep the per-channel operation order. A dielectric or neutral
    // metal needs only one evaluation of compensated Fresnel.
    if f.glossy {
        let spec = masked_specular(view.base_gv, nl, nh, f.a2);
        let c = view.compensation;
        let r = f.f0.x;
        let g = f.f0.y;
        let b = f.f0.z;
        let shine = (1.0 + r*c)*(r + (1.0-r)*p5)*spec;
        red += shine;
        if r == g && g == b {
            green += shine;
            blue += shine;
        } else {
            green += (1.0 + g*c)*(g + (1.0-g)*p5)*spec;
            blue += (1.0 + b*c)*(b + (1.0-b)*p5)*spec;
        }
    }
    if f.coat <= 0.0 { return v(red,green,blue); }
    let coat = f.coat * (0.04 + 0.96 * p5);
    let highlight = coat * masked_specular(view.coat_gv,nl,nh,f.coat_a2);
    let k = 1.0 - coat;
    v(red*k + highlight, green*k + highlight, blue*k + highlight)
}
