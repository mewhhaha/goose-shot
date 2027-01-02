// GGX with Smith masking, Schlick Fresnel, a diffuse substrate,
// and a dielectric top coat. All material colors and lights are linear RGB.
// The directional albedo integral follows the isotropic case of Bloodshot's
// bsdf.c (see NOTICE) so the reflectance of rough surfaces stays comparable.
import .world;
import .trig;
import binary;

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
    tangent: float3 = float3_0, bitangent: float3 = float3_0, anisotropy: f32 = 0,
    sheen: float3 = float3_0, sheen_roughness: f32 = 0,
    glass_roughness: f32 = -1, // negative selects the legacy smooth interface
    ior_f0: f32 = 0, f90: f32 = 1, rough_tail: f32 = 1,
}

// Clamp the tinted dielectric F0 before applying the reflection weight.
// The metal branch keeps its own albedo and a unit grazing term. The
// diffuse and transmitted substrates give up the largest RGB reflection.
inline fn reflectance(f: Finish&, base: float3, metal: f32, weight: f32, tint: float3) {
    let d = f.ior_f0;
    if weight == 1 && tint == float3_1 || metal == 1 {
        f.dielectric = d;
        f.f0 = lerp(rgb(d),base,metal);
        f.glossy = d > 0 || metal > 0;
        f.tail = min(1.0,d*25.0);
        f.rough_tail = 1;
        f.f90 = 1;
        return;
    }
    let color = v(min(1.0,d*tint.x),min(1.0,d*tint.y),min(1.0,d*tint.z));
    let reflected = color*weight;
    f.dielectric = peak(reflected);
    f.f0 = lerp(reflected,base,metal);
    f.f90 = weight+(1.0-weight)*metal;
    f.glossy = (d > 0 && weight > 0) || metal > 0;
    // (1-D)*(1-T*p) = 1 - (D + (weight-D)*p). The rough
    // interface needs the full complementary Schlick term. Apply
    // the same low-IOR taper as at unit strength to diffuse and
    // smooth transmission, including across 254/255 alpha edges.
    f.rough_tail = if f.dielectric < 1 && d > 0 { (weight-f.dielectric)/(1.0-f.dielectric) } else { 0 };
    f.tail = f.rough_tail*min(1.0,d*25.0);
}

fn finish(m: const Material&) -> Finish {
    let d = normal_f0(m.ior);
    let rough = clamp(m.roughness, 0.02, 1.0);
    let kd = m.albedo * ((1.0 - m.metallic) * (1.0 - m.transmission));
    var f = Finish { float3_0,kd,sq(sq(rough)),d,0,rough,
                     m.clearcoat,sq(sq(max(0.02,m.coat_roughness))),false,
                     float3_0,float3_0,m.anisotropy,m.sheen_color,m.sheen_roughness,
                     if m.rough_transmission && m.ior > 1 { m.roughness } else { -1 },d };
    reflectance(f,m.albedo,m.metallic,m.specular,m.specular_color);
    return f;
}

// The directional albedo integral depends only on roughness and elevation.
// Regenerate all 28x28 knots with tests/energy.goose. Keep the two f32s
// per knot in a flat, tightly packed table inside the standalone film.
let GGX_BYTES = embed_file("ggx.f32");
root struct Energy { data: float2[>..] = [] }

fn prepare_energy(lut: Energy&) {
    if lut.data.len > 0 { return; }
    assert(GGX_BYTES.len == 28*28*8);
    for i in 28*28 {
        let a = binary::f32_of_bits(binary::u32le(GGX_BYTES,i*8));
        let b = binary::f32_of_bits(binary::u32le(GGX_BYTES,i*8+4));
        lut.data.push(float2 { a,b });
    }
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
    let base = if !f.glossy { 0.0 }
               else if f.anisotropy > 0 && f.tangent != float3_0 { brushed_mask(f,wo,nv) }
               else { smith_denominator(nv,f.a2) };
    let coat = if f.coat > 0.0 { smith_denominator(nv,f.coat_a2) } else { 0.0 };
    ViewTerms { wo,nv,compensation,substrate,base,coat }
}

fn evaluate(f: const Finish&, lut: const Energy&, nv: f32, nl: f32, vh: f32, nh: f32) -> float3 {
    if nl <= 0.0 { return float3_0; }
    let view = view_terms(f,lut,float3_0,nv);
    evaluate_view(f,view,nl,vh,nh)
}

// glTF expands the base GGX width along the rotated tangent. The same
// two widths govern scattering, direct lighting and MIS densities.
inline fn brushed_width(f: const Finish&) -> f32 {
    let a = sq(f.rough);
    a+(1.0-a)*sq(f.anisotropy)
}

inline fn brushed_mask(f: const Finish&, dir: float3, mu: f32) -> f32 {
    let x = brushed_width(f)*dot(dir,f.tangent);
    let y = sq(f.rough)*dot(dir,f.bitangent);
    mu+sqrt(mu*mu+x*x+y*y)
}

inline fn brushed_d(f: const Finish&, h: float3, nh: f32) -> f32 {
    let ax = brushed_width(f);
    let ay = sq(f.rough);
    let d = sq(dot(h,f.tangent)/ax)+sq(dot(h,f.bitangent)/ay)+sq(nh);
    INV_PI/max(1e-20,ax*ay*sq(d))
}

fn brushed_specular(f: const Finish&, view: const ViewTerms&, nl: f32, vh: f32, nh: f32, h: float3) -> f32 {
    let gl = brushed_mask(f,h*(2*vh)-view.wo,nl);
    return nl*brushed_d(f,h,nh)/max(1e-20,view.base_gv*gl);
}

// Charlie distribution (Estevez and Kulla) with Neubelt visibility.
// Reduce the underlying layer at grazing angles before adding cloth fuzz.
fn cloth_sheen(base: float3, f: const Finish&, nv: f32, nl: f32, nh: f32) -> float3 {
    let power = 1.0/max(0.001,sq(f.sheen_roughness));
    let d = (2.0+power)*0.5*INV_PI*trig::pow(max(0.0,1.0-nh*nh),0.5*power);
    let response = d*nl/max(1e-10,4.0*(nl+nv-nl*nv));
    let attenuate = 1.0-0.5*peak(f.sheen)*max(fifth(1.0-nl),fifth(1.0-nv));
    base*attenuate+f.sheen*response
}

fn evaluate_view(f: const Finish&, view: const ViewTerms&, nl: f32, vh: f32, nh: f32, h: float3 = float3_0, diffuse_only: bool = false) -> float3 {
    if !f.glossy && f.coat == 0.0 && f.sheen == float3_0 { return f.kd * (nl * INV_PI); }
    let p5 = fifth(1.0 - cosine(vh));
    let diffuse = max(0.0, min((1.0 - f.dielectric)*(1.0 - f.tail*p5), view.substrate));
    let kd = diffuse * nl * INV_PI;
    if diffuse_only {
        let sheen = 1.0-0.5*peak(f.sheen)*max(fifth(1.0-nl),fifth(1.0-view.nv));
        let base = 1.0-f.coat*(0.04+0.96*p5);
        return f.kd * (kd*sheen*base);
    }
    var red = f.kd.x * kd;
    var green = f.kd.y * kd;
    var blue = f.kd.z * kd;
    // Keep the per-channel operation order. A dielectric or neutral
    // metal needs only one evaluation of compensated Fresnel.
    if f.glossy {
        let spec = if f.anisotropy > 0 && f.tangent != float3_0 && h != float3_0 {
            brushed_specular(f,view,nl,vh,nh,h)
        } else { masked_specular(view.base_gv,nl,nh,f.a2) };
        let c = view.compensation;
        let r = f.f0.x;
        let g = f.f0.y;
        let b = f.f0.z;
        let shine = (1.0 + r*c)*(r + (f.f90-r)*p5)*spec;
        red += shine;
        if r == g && g == b {
            green += shine;
            blue += shine;
        } else {
            green += (1.0 + g*c)*(g + (f.f90-g)*p5)*spec;
            blue += (1.0 + b*c)*(b + (f.f90-b)*p5)*spec;
        }
    }
    if f.sheen != float3_0 {
        let color = cloth_sheen(v(red,green,blue),f,view.nv,nl,nh);
        red = color.x; green = color.y; blue = color.z;
    }
    if f.coat <= 0.0 { return v(red,green,blue); }
    let coat = f.coat * (0.04 + 0.96 * p5);
    let highlight = coat * masked_specular(view.coat_gv,nl,nh,f.coat_a2);
    let k = 1.0 - coat;
    v(red*k + highlight, green*k + highlight, blue*k + highlight)
}

// Material direction is defined in the same tangent frame as a normal
// map. The sign of UV area reverses the second axis on mirrored islands.
fn brush_frame(f: Finish&, m: const Material&, w: const World&, id: i32, n: float3, grain: float2) {
    let face = w.facets[id];
    let a .= w.vertices[face.idx.x];
    let b .= w.vertices[face.idx.y];
    let c .= w.vertices[face.idx.z];
    let second = if m.normal_texture >= 0 { m.uv_sets.normal == 1 }
                 else { m.anisotropy_texture >= 0 && m.uv_sets.anisotropy == 1 };
    let u = if second { w.uvs1[face.idx.y]-w.uvs1[face.idx.x] } else { b.uv-a.uv };
    let v0 = if second { w.uvs1[face.idx.z]-w.uvs1[face.idx.x] } else { c.uv-a.uv };
    let det = u.x*v0.y-u.y*v0.x;
    if abs(det) < 1e-20 || !is_finite(det) { return; }
    let t = (b.p-a.p)*v0.y-(c.p-a.p)*u.y;
    let side: f32 = if det < 0 { -1 } else { 1 };
    let tangent = unit(t-n*dot(t,n))*side;
    if !finite3(tangent) || length_sq(tangent) < 0.5 { return; }
    let bitangent = cross(n,tangent)*(if dot(n,face.normal) < 0 { -side } else { side });
    let x = trig::cos(m.anisotropy_rotation);
    let y = trig::sin(m.anisotropy_rotation);
    f.tangent = tangent*(x*grain.x-y*grain.y)+bitangent*(y*grain.x+x*grain.y);
    f.bitangent = cross(n,f.tangent);
}
