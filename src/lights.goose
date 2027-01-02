// Directional lights cover a cone in direction space. The light is
// specified by the irradiance on a plane perpendicular to the beam.
import .transport;
import .accel;

// Analytic panels stay invisible to the camera. Opaque ones can
// intercept shadow and indirect rays from either direction. A sample
// aimed at the panel itself must still reach its emitter.
struct ShadowPanel {
    id: i64, center: float3, normal: float3, du: float3, dv: float3,
}

struct PanelHit { distance: f32, id: i64 = -1 }

fn nearest_panel(panels: const ShadowPanel[:], p: float3, wi: float3, limit: f32, ignore: i64 = -1) -> PanelHit {
    var hit = PanelHit { distance: limit };
    for &panel in panels {
        if panel.id == ignore { continue; }
        let cosine_in = -dot(panel.normal,wi);
        if cosine_in == 0.0 { continue; }
        let d = p-panel.center;
        let t = dot(panel.normal,d)/cosine_in;
        if t <= 0.0 || t >= hit.distance { continue; }
        let q = d+wi*t;
        if abs(dot(q,panel.du)) <= 1.0 && abs(dot(q,panel.dv)) <= 1.0 {
            hit = PanelHit { t,panel.id };
        }
    }
    hit
}

struct SolarDisk {
    frame: Basis, spread: f32, power: float3, pdf: f32,
}

fn solar_disk(sun: const Sun&) -> SolarDisk {
    let b = basis(-unit(sun.direction));
    // 1-cos(radius) computed without subtractive cancellation.
    let half = sun.radius_deg * 0.00872664626;
    let spread = 2.0 * sq(trig::sin(half));
    if spread < 1.0e-14 { return SolarDisk { b,0,sun.irradiance,0 }; }
    // A uniform disk subtends 2*pi*spread steradians. Its projected
    // solid angle is pi*spread*(2-spread). Store radiance divided by
    // the sampling density so the direct estimate stays well scaled.
    SolarDisk { b, spread, sun.irradiance*(2.0/(2.0-spread)), 0.5*INV_PI/spread }
}

fn solar_sample(l: const SolarDisk&, sample: i64, count: i64, key: u32) -> float3 {
    if l.spread == 0.0 { return l.frame.z; }
    let uv = panel_sample(sample,count,key);
    let z = l.spread * (0.5 + 0.5*uv.x);
    let radius = sqrt(z*(2.0-z));
    let phi = uv.y * 3.14159265;
    let local = v(radius*trig::cos(phi),radius*trig::sin(phi),1.0-z);
    world_axes(l.frame,local)
}

fn direct_suns(disks: const SolarDisk[:], tree: const Tree&, f: const Finish&, view: const ViewTerms&,
               pt: const SamplePoint&, id: i32, weights: const Lobes&, paired: bool,
               key: u32, sample: i64, spp: i64, panels: const ShadowPanel[:],
               diffuse_only: bool = false) -> float3 {
    var sum = float3_0;
    let origin = pt.p + pt.g*0.00001;
    for &l,i in disks {
        let wi = solar_sample(l,sample,spp,key + (i as u32)*0x351e2b99);
        let nl = dot(pt.n,wi);
        if nl <= 0.0 { continue; }
        if panels.len > 0 && nearest_panel(panels,pt.p,wi,1.0e30).id >= 0 { continue; }
        if trace(tree,origin,wi,1.0e30,id,true,1.0e-6,mix_bits(key+0xb32db5a7+(i as u32))+(sample as u32)).id >= 0 { continue; }
        let h = unit(wi+view.wo);
        let nh = cosine(dot(pt.n,h));
        var weight: f32 = 1.0;
        if paired && l.pdf > 0.0 && dot(pt.g,wi) > 0.0 {
            let pdf = masked_density(weights,f,view.base_gv,view.coat_gv,nl,nh,h);
            weight = power_heuristic(l.pdf,pdf);
        }
        sum += evaluate_view(f,view,nl,dot(view.wo,h),nh,h,diffuse_only)*l.power*weight;
    }
    sum
}

// Only unoccluded paths can see a distant disk. A zero-radius source
// contributes solely to the direct estimator.
fn reflected_suns(disks: const SolarDisk[:], path: const Scatter&) -> float3 {
    var sum = float3_0;
    for &l in disks {
        if l.pdf == 0.0 || length_sq(path.wi-l.frame.z) > 2.0*l.spread { continue; }
        let weight = if path.pdf == 0.0 { 1.0 } else { power_heuristic(path.pdf,l.pdf) };
        sum += l.power*(weight*l.pdf);
    }
    sum
}
