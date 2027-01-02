// Directions point away from the surface. The same GGX evaluation drives
// next-event estimation and continuation. Side probabilities are folded
// into the PDF so a coat over a metal can be sampled by either lobe.
import .bsdf;
import .sampling;

struct Basis { x: float3, y: float3, z: float3 }

fn basis(n: float3) -> Basis {
    // Duff et al., Building an Orthonormal Basis, Revisited (2017).
    let s: f32 = if n.z >= 0.0 { 1.0 } else { -1.0 };
    let a = -1.0 / (s + n.z);
    let b = n.x * n.y * a;
    Basis { v(1.0 + s*n.x*n.x*a, s*b, -s*n.x),
            v(b, s + n.y*n.y*a, -n.y), n }
}

fn local_axes(b: const Basis&, d: float3) -> float3 {
    v(dot(d,b.x), dot(d,b.y), dot(d,b.z))
}

fn world_axes(b: const Basis&, d: float3) -> float3 {
    v(b.x.x*d.x + b.y.x*d.y + b.z.x*d.z,
      b.x.y*d.x + b.y.y*d.y + b.z.y*d.z,
      b.x.z*d.x + b.y.z*d.y + b.z.z*d.z)
}

fn unit_disk(state: u32&) -> float2 {
    while true {
        let x = 2.0 * next_random(state) - 1.0;
        let y = 2.0 * next_random(state) - 1.0;
        if x*x+y*y < 1.0 { return float2 { x,y }; }
    }
}

// Heitz's visible-normal distribution. The view and result are local
// to the same shading frame. Zero roughness is clamped by finish().
fn visible_normal(wo: float3, alpha: f32, p: float2) -> float3 {
    visible_normal(wo,alpha,alpha,p)
}

fn visible_normal(wo: float3, ax: f32, ay: f32, p: float2) -> float3 {
    let v0 = unit_xyz(ax*wo.x, ay*wo.y, max(0.00001,wo.z));
    let t = if v0.z < 0.999999 { unit_xyz(-v0.y,v0.x,0) } else { v(1,0,0) };
    let s = 0.5 * (1.0+v0.z);
    let y = lerp(sqrt(max(0.0,1.0-p.x*p.x)), p.y, s);
    let z = sqrt(max(0.0,1.0-p.x*p.x-y*y));
    let bitangent = cross(v0,t);
    let mx = t.x*p.x + bitangent.x*y + v0.x*z;
    let my = t.y*p.x + bitangent.y*y + v0.y*z;
    let mz = t.z*p.x + bitangent.z*y + v0.z*z;
    unit_xyz(mx*ax, my*ay, max(0.0,mz))
}

struct Lobes {
    glass: f32, base: f32, coat: f32, diffuse: f32,
}

fn lobes(m: const Material&, f: const Finish&, nv: f32, metallic: f32 = -1.0) -> Lobes {
    let metal = if metallic < 0.0 { m.metallic } else { metallic };
    sampled_lobes(f,nv,metal,m.transmission)
}

fn sampled_lobes(f: const Finish&, nv: f32, metal: f32, transmission: f32) -> Lobes {
    let edge = fifth(1.0 - cosine(nv));
    // The top coat intercepts light before it can enter the glass. Even
    // an index-matched substrate needs a chance of reflecting at the coat.
    let reflection = f.coat*(0.04+0.96*edge);
    // A rough surface can transmit through a tilted microfacet even at
    // grazing incidence. Correct this sampling probability at the hit.
    // Match the full Schlick term in evaluate_view even for IOR < 1.5.
    // Keep the legacy grazing response only for the ideal interface.
    let transmission_edge = if f.glass_roughness > 0 { f.rough_tail*edge*(1.0-f.rough) } else { f.tail*edge };
    let g = (1.0 - metal)*transmission*(1.0 - f.dielectric)*(1.0-transmission_edge)*(1.0-reflection);
    let d = peak(f.kd)+peak(f.sheen);
    let r = peak(f.f0);
    // Give each active glossy lobe a nonzero sampling weight. A floor
    // only on the sum would leave an unreported diffuse probability on
    // a black conductor viewed along the normal.
    let b = if f.glossy { max(0.0000001,r + (f.f90-r)*edge) } else { 0.0 };
    let c = if f.coat > 0.0 { max(0.0000001,reflection) } else { 0.0 };
    if b+c == 0.0 { return Lobes { g,0,0,1.0-g }; }
    let k = (1.0-g) / (b+c+d);
    Lobes { g, b*k, c*k, d*k }
}

inline fn masked_pdf(gv: f32, nh: f32, a2: f32) -> f32 {
    let d = 1.0 + (a2-1.0)*nh*nh;
    a2 * (0.5 * INV_PI) / max(d*d*gv, 1.0e-20)
}

inline fn visible_pdf(nv: f32, nh: f32, a2: f32) -> f32 {
    masked_pdf(smith_denominator(nv,a2),nh,a2)
}

fn density(w: const Lobes&, f: const Finish&, nv: f32, nl: f32, nh: f32) -> f32 {
    masked_density(w,f,smith_denominator(nv,f.a2),smith_denominator(nv,f.coat_a2),nl,nh)
}

fn masked_density(w: const Lobes&, f: const Finish&, base_gv: f32, coat_gv: f32,
                  nl: f32, nh: f32, h: float3 = float3_0) -> f32 {
    var pdf = w.diffuse * nl * INV_PI;
    if w.base > 0.0 {
        let term = if f.anisotropy > 0 && f.tangent != float3_0 && h != float3_0 {
            0.5*brushed_d(f,h,nh)/base_gv
        } else { masked_pdf(base_gv,nh,f.a2) };
        pdf += w.base*term;
    }
    if w.coat > 0.0 { pdf += w.coat*masked_pdf(coat_gv,nh,f.coat_a2); }
    pdf
}

struct Scatter {
    wi: float3 = float3_0, weight: float3 = float3_0, pdf: f32 = 0.0,
}

// A single homogeneous medium in air. Zero distance represents the
// omitted glTF attenuationDistance (infinity), so clear paths are cheap.
struct Absorption {
    tint: float3 = float3_1, interval: f32 = 0,
}

inline fn medium(m: const Material&) -> Absorption {
    if absorbs(m) { Absorption { m.attenuation_color,m.attenuation_distance } }
    else { Absorption {} }
}

inline fn beer_channel(c: f32, units: f32) -> f32 {
    // Avoid infinity times zero for a clear channel and a tiny interval.
    if c == 1 { return 1; }
    if c == 0 || !is_finite(units) { return 0; }
    if c > 0.9375 {
        // Avoid cancellation near one. With a nearly clear material,
        // long paths amplify ulps in log2(c) into visible color shifts.
        let x = 1-c;
        let density = x*(1+x*(0.5+x*(1.0/3+x*(0.25+x*(0.2+x/6)))));
        return trig::exp2(-1.44269504*density*units);
    }
    // log2 expects a normal f32. Rescale subnormal authored values.
    let power = if c < 1.1754944e-38 { trig::log2(c*16777216)-24 } else { trig::log2(c) };
    trig::exp2(power*units)
}

fn transmittance(a: Absorption, travel: f32) -> float3 {
    if a.interval == 0 || travel <= 0 { return float3_1; }
    let units = travel/a.interval;
    v(beer_channel(a.tint.x,units),beer_channel(a.tint.y,units),beer_channel(a.tint.z,units))
}

// Both lobes sample exactly the same visible microfacet distribution.
fn base_facet(f: const Finish&, b: const Basis&, wo: float3, p: float2) -> float3 {
    if f.anisotropy > 0 && f.tangent != float3_0 {
        let frame = Basis { f.tangent,f.bitangent,b.z };
        return world_axes(frame,visible_normal(local_axes(frame,wo),brushed_width(f),sq(f.rough),p));
    }
    world_axes(b,visible_normal(local_axes(b,wo),sqrt(f.a2),p))
}

// Single-scattering GGX BTDF, for a sheet or closed dielectric in air. In the
// ratio of BTDF to visible-normal sampling density, D, G1(wo) and the
// refraction Jacobian cancel. G1(wi), the Fresnel correction and the
// radiance eta² factor remain. Only continuation samples this component,
// so its competing direct-light density (Scatter.pdf) stays zero.
fn rough_interface(m: const Material&, f: const Finish&, view: const ViewTerms&,
                   n: float3, front: bool, color: float3, p: float2) -> Scatter {
    let b = basis(n);
    let h = base_facet(f,b,view.wo,p);
    let vh = cosine(dot(view.wo,h));
    if vh <= 0 { return Scatter {}; }
    let thin = m.thickness == 0;
    let eta = if thin { 1.0 } else if front { 1.0/m.ior } else { m.ior };
    let k = 1.0-eta*eta*max(0.0,1.0-vh*vh);
    let tir = !thin && (k <= 0 || !is_finite(k));
    // Invert the thin-sheet transmission half-vector by reflecting the
    // GGX sample across the macro surface. No bulk change of index.
    let wi = if thin {
                 let r = h*(2*vh)-view.wo;
                 unit(r-n*(2*dot(n,r)))
             } else if tir { unit(h*(2*vh)-view.wo) }
             else { unit(h*(eta*vh-sqrt(k))-view.wo*eta) };
    if thin && dot(h,wi) >= 0 { return Scatter {}; }
    let cosine_i = dot(n,wi);
    if !finite3(wi) || (if tir { cosine_i <= 0 } else { cosine_i >= 0 }) { return Scatter {}; }
    let nl = abs(cosine_i);
    let gl = if f.anisotropy > 0 && f.tangent != float3_0 { brushed_mask(f,wi,nl) }
             else { smith_denominator(nl,f.a2) };
    let g1 = 2.0*nl/gl;
    let macro = 1.0-f.rough_tail*fifth(1.0-view.nv)*(1.0-f.rough);
    let travel = (1.0-f.rough_tail*fifth(1.0-vh))/macro;
    // At total internal reflection redirect the would-be transmitted
    // share, leaving the ordinary reflected component undisturbed.
    let tint = if thin || (front && !tir) { color } else { float3_1 };
    let weight = tint*(travel*g1*(if tir { 1.0 } else { eta*eta }));
    if !finite3(weight) { return Scatter {}; }
    return Scatter { wi:wi,weight:weight };
}

fn scatter(m: const Material&, f: const Finish&, lut: const Energy&, weights: const Lobes&,
           n: float3, wo: float3, front: bool, color: float3, state: u32&) -> Scatter {
    let nv = clamp(dot(n,wo), 0.00001, 1.0);
    let view = view_terms(f,lut,wo,nv);
    scatter_view(m,f,view,weights,n,front,color,state)
}

fn scatter_view(m: const Material&, f: const Finish&, view: const ViewTerms&, weights: const Lobes&,
                n: const float3&, front: bool, color: const float3&, state: u32&) -> Scatter {
    let nv = view.nv;
    let wo = view.wo;
    let choice = next_random(state);
    if choice < weights.glass {
        if f.glass_roughness > 0 {
            return rough_interface(m,f,view,n,front,color,unit_disk(state));
        }
        if m.thickness == 0 { return Scatter { wi:-wo,weight:color }; }
        // Ideal refraction with a tinted entry interface. The radiance
        // change across the exit interface cancels the entry eta squared.
        let eta = if front { 1.0/m.ior } else { m.ior };
        let k = 1.0 - eta*eta*(1.0-nv*nv);
        if k <= 0.0 {
            return Scatter { wi: n*(2.0*nv) - wo, weight: float3_1 };
        }
        let wi = unit(n*(eta*nv - sqrt(k)) - wo*eta);
        let tint = if front { color } else { float3_1 };
        return Scatter { wi: wi, weight: tint*(eta*eta) };
    }
    let b = basis(n);
    let p = unit_disk(state);
    var wi = float3_0;
    if choice < weights.glass + weights.base + weights.coat {
        let base = choice < weights.glass + weights.base;
        let h = if base { base_facet(f,b,wo,p) }
                else { world_axes(b,visible_normal(local_axes(b,wo),sqrt(f.coat_a2),p)) };
        let scale = 2.0*dot(h,wo);
        wi = v(h.x*scale-wo.x, h.y*scale-wo.y, h.z*scale-wo.z);
    } else {
        wi = world_axes(b, v(p.x,p.y,sqrt(max(0.0,1.0-p.x*p.x-p.y*p.y))));
    }
    let nl = dot(n,wi);
    if nl <= 0.0 { return Scatter {}; }
    let h = unit_xyz(wo.x + wi.x, wo.y + wi.y, wo.z + wi.z);
    let nh = cosine(dot(n,h));
    let pdf = masked_density(weights,f,view.base_gv,view.coat_gv,nl,nh,h);
    if pdf <= 0.0 { return Scatter {}; }
    let fcos = evaluate_view(f, view, nl, dot(h,wo), nh,h);
    Scatter { wi, v(fcos.x/pdf,fcos.y/pdf,fcos.z/pdf), pdf }
}

fn power_heuristic(a: f32, b: f32) -> f32 {
    if b <= 0.0 { return 1.0; }
    let ratio = b / a;
    1.0 / (1.0 + ratio*ratio)
}

// The two coordinates of each panel rotate independently for each pixel.
// A stratified first coordinate and scrambled radical inverse spread paths
// across the area even at low sample counts.
fn panel_sample(sample: i64, count: i64, key: u32) -> float2 {
    var i = sample as u32;
    i = ((i & 0x55555555) << 1) | ((i >> 1) & 0x55555555);
    i = ((i & 0x33333333) << 2) | ((i >> 2) & 0x33333333);
    i = ((i & 0x0f0f0f0f) << 4) | ((i >> 4) & 0x0f0f0f0f);
    i = ((i & 0x00ff00ff) << 8) | ((i >> 8) & 0x00ff00ff);
    let u: f32 = sample;
    let t: f32 = (i ^ mix_bits(key+3)) & 65535;
    float2 { 2.0*fract(uniform(key)+u/count)-1.0, (t+0.5)/32768.0-1.0 }
}
