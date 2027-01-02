// Per-emitter diagnostics at a pinhole pick. Estimate the direct lighting
// integral once, without the MIS weights used to combine multiple estimators.
namespace inspect;
import .render;

struct LightReport {
    kind: const u8[:], slot: i64, samples: i64,
    tested: i64 = 0, visible: i64 = 0,
    rgb: float3 = float3_0, unoccluded: float3 = float3_0,
    angle: f32 = 180.0, aligned: bool = false,
}

struct Probe {
    pos: float3, origin: float3, normal: float3, face: i32,
    look: Finish, view: ViewTerms, mirror: float3, stop: PanelHit,
    panels: const ShadowPanel[:], blended: bool,
    inside: Absorption = Absorption {}, sensor_tint: float3 = float3_1,
}

fn angle_to(mirror: float3, direction: float3) -> f32 {
    if length_sq(direction) <= 1.0e-16 { return 180.0; }
    trig::atan2(length(cross(mirror,direction)),dot(mirror,direction)) * 57.295779513
}

// Report visibility over the samples that face both the light and the
// shaded surface. A back-facing light cannot be mistaken for a blocker.
fn test_sample(r: LightReport&, p: const Probe&, tree: const Tree&, wi: float3,
               power: float3, scale: f32, distance: f32, ignore: i64, key: u32) {
    let nl = dot(p.normal,wi);
    if nl <= 0.0 { return; }
    let h = light_half(wi,p.view.wo);
    let response = evaluate_view(p.look,p.view,nl,dot(p.view.wo,h),cosine(dot(p.normal,h)),h);
    var value = response * power * scale / (r.samples as f32);
    if p.inside.interval > 0 { value *= p.sensor_tint*transmittance(p.inside,distance); }
    r.tested++;
    r.unoccluded += value;
    if nearest_panel(p.panels,p.pos,wi,distance,ignore).id >= 0 { return; }
    if trace(tree,p.origin,wi,distance-0.00002,p.face,true,1e-6,key).id >= 0 { return; }
    r.visible++;
    r.rgb += value;
}

fn panel_shape(l: const Emitter&, slot: i64) -> ShadowPanel {
    ShadowPanel { slot,l.center,l.normal,l.du,l.dv }
}

fn probe_lamp(p: const Probe&, tree: const Tree&, l: const Emitter&, slot: i64, key: u32) -> LightReport {
    let area = l.area > 0.0;
    var r = LightReport { if area { "panel" } else if l.spot { "spot" } else { "point" },slot,if area || p.blended { 64 } else { 1 } };
    let to = l.center-p.pos;
    r.angle = angle_to(p.mirror,to);
    if area && (l.two_sided || dot(p.mirror,l.normal) < 0.0) {
        // nearest_panel uses an exclusive distance limit. Include the
        // mirror's first blocker when it is this very emitter.
        let target = [panel_shape(l,slot)];
        r.aligned = p.stop.id == slot || nearest_panel(target,p.pos,p.mirror,p.stop.distance).id >= 0;
    }
    for i in r.samples {
        var delta = to;
        if area {
            let uv = panel_sample(i,r.samples,key);
            delta += l.u*uv.x + l.v*uv.y;
        }
        let d2 = max(1.0e-8,dot(delta,delta));
        let dist = sqrt(d2);
        let wi = delta / dist;
        var scale = 1.0 / d2;
        if area {
            let cosine_in = -dot(l.normal,wi);
            let side = if l.two_sided { abs(cosine_in) } else { cosine_in };
            if side <= 0.0 { continue; }
            scale *= side;
        } else if l.spot || l.range > 0 {
            scale *= beam_weight(l,wi,dist);
            if scale <= 0 { continue; }
        }
        test_sample(r,p,tree,wi,l.intensity,scale,dist,slot,mix_bits(key+0x891570d1)+(i as u32));
    }
    r
}

fn probe_sun(p: const Probe&, tree: const Tree&, disk: const SolarDisk&, slot: i64, key: u32) -> LightReport {
    var r = LightReport { "sun",slot,if disk.pdf > 0.0 || p.blended { 64 } else { 1 } };
    r.angle = angle_to(p.mirror,disk.frame.z);
    r.aligned = disk.pdf > 0.0 && p.stop.distance == 1.0e30 &&
                length_sq(p.mirror-disk.frame.z) <= 2.0*disk.spread;
    for i in r.samples {
        let wi = solar_sample(disk,i,r.samples,key);
        test_sample(r,p,tree,wi,disk.power,1.0,1.0e30,-1,mix_bits(key+0xb32db5a7)+(i as u32));
    }
    r
}

fn probe_lights(out: LightReport[>..]&, s: const Scene&, w: const World&, tree: const Tree&,
                m: const Material&, swatch: const Pigment&, pt: const SamplePoint&, id: i32,
                normal: float3, wo: float3, mirror: float3, key: u32, sensor: float3 = float3_0) -> const u8[:] {
    out.clear();
    if s.lights.len + s.suns.len == 0 { return ""; }
    var panels: ShadowPanel[>..] = [];
    for &lamp,i in s.lights {
        if lamp.cast_shadow {
            let l = emitter(lamp);
            if l.area > 0.0 { panels.push(panel_shape(l,i)); }
        }
    }
    let origin = pt.p+pt.g*0.00001;
    var stop = PanelHit { distance: 0.0 };
    if dot(pt.g,mirror) > 0.0 {
        let mesh = trace(tree,origin,mirror,1.0e30,id,false);
        stop = nearest_panel(panels,pt.p,mirror,mesh.t);
    }
    var lut = Energy {};
    prepare_energy(lut);
    var look = finish(m);
    if s.decals.len > 0 || s.colors.len > 0 || has_finish_maps(m) || m.normal_texture >= 0 { map_finish(look,swatch); }
    if look.anisotropy > 0 { brush_frame(look,m,w,id,normal,swatch.direction,pt.tangent); }
    let view = view_terms(look,lut,wo,clamp(dot(normal,wo),0.00001,1.0));
    var p = Probe { pt.p,origin,normal,id,look,view,mirror,stop,panels[..],blended_scene(s) };
    if !pt.front && absorbs(m) {
        p.inside = medium(m);
        p.sensor_tint = transmittance(p.inside,distance(sensor,pt.p));
    }
    for &lamp,i in s.lights {
        let l = emitter(lamp);
        out.push(probe_lamp(p,tree,l,i,key+(i as u32)*0x351e2b99));
    }
    for &sun,i in s.suns {
        let disk = solar_disk(sun);
        out.push(probe_sun(p,tree,disk,i,key+0x9b48e621+(i as u32)*0x351e2b99));
    }
    for &r in out {
        if !is_finite(r.angle) || !finite3(r.rgb) || !finite3(r.unoccluded) ||
           !is_finite(luminance(r.rgb)) || !is_finite(luminance(r.unoccluded)) {
            return "non-finite sample in --lights";
        }
    }
    ""
}
