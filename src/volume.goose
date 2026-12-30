namespace volume;
import .volume_field;

struct Sample {
    status: Status = Status.Ok,
    color: float3 = float3_0,    // integrated light independent of the backdrop
    transmittance: f32 = 1,
    steps: i64 = 0,
}
root struct Layer {
    width: i64 = 0,
    height: i64 = 0,
    pixels: float4[>..] = [],    // RGB integrated light, W transmittance
}

// Direction points from the light toward the scene. The outgoing light
// travels against the camera ray, so positive g favors backlit media.
fn phase(g: f32, cosine: f32) -> f32 {
    let a = 1+g*g-2*g*clamp(cosine,-1.0,1.0);
    (1-g*g)/(12.5663706144*a*sqrt(a))
}

fn march(f: const Field&, p: float3, d: float3, near: f64, far: f64, available: i64) -> Sample {
    if f.report.active == 0 { return Sample {}; }
    let h = intersect(f,p,d,near,far);
    if h.enter >= h.leave { return Sample {}; }
    let c .= f.settings;
    // A normalized f32 direction can be a fraction short of unit length.
    // Respect the same geometric upper bound used by screen_budget.
    let length0 = min((h.leave-h.enter) as f32,length(f.high-f.low));
    let count = max(1.0,ceil(length0/c.step));
    if count > c.limits.steps { return Sample { Status.StepLimit }; }
    let n = count as i64;
    if n > available { return Sample { Status.SampleLimit }; }
    let dt = length0/n;
    let row = f.grid.nx;
    let plane = row*f.grid.ny;
    let sigma = c.medium.extinction;
    let scatter = c.medium.albedo*sigma;
    let ambient = c.medium.emission+scatter*c.light.ambient;
    let direct = scatter*c.light.irradiance*phase(c.medium.phase,-dot(c.light.direction,d));
    // Rebase at entry before rounding to f32. The hot loop then measures
    // both the sample position and the march distance within the field.
    let lo = f.grid.lo;
    let local = v((p.x+d.x*h.enter-lo.x) as f32,
                  (p.y+d.y*h.enter-lo.y) as f32,
                  (p.z+d.z*h.enter-lo.z) as f32);
    var total = float3_0;
    var transmission: f64 = 1;
    for i in n {
        let q = locate_local(f,local+d*((i+0.5)*dt));
        let sample0 = interpolate(f.values[..],q,row,plane);
        let density0 = sample0.w;
        if density0 <= 0 { continue; }
        var source = v(sample0.x,sample0.y,sample0.z)+ambient*density0;
        if f.direct.len > 0 { source += direct*interpolate(f.direct[..],q,row,plane); }
        // Integrate a constant source and extinction over this segment.
        // The small optical depth series also handles pure emission.
        let tau = density0*sigma*dt;
        var weight: f32 = 1;
        var keep: f64 = 1;
        if tau < 0.05 {
            weight = 1.0-tau*(0.5-tau*(1.0/6.0-tau*(1.0/24.0-tau/120.0)));
            keep -= (tau as f64)*weight;
        } else {
            keep = attenuation(tau);
            weight = ((1.0-keep)/tau) as f32;
        }
        total += source*((transmission as f32)*dt*weight);
        transmission *= keep;
    }
    Sample { Status.Ok,total,transmission as f32,n }
}

fn trace(f: const Field&, origin: float3, direction: float3,
         near: f32 = 0, far: f32 = 0) -> Sample {
    if !f.ready { return Sample { Status.BadFrame }; }
    if !finite3(origin) || extent(origin) > 1e12 || !mesh_positive(length_sq(direction)) ||
       !(near >= 0 && (far == 0 || far > near) && is_finite(near) && is_finite(far)) { return Sample { Status.BadRay }; }
    march(f,origin,normalize(direction),near,if far > 0 { far } else { 1e30 },
          f.settings.limits.samples-f.report.samples)
}

fn valid_camera(cam: const View&) -> bool {
    cam.width > 0 && cam.height > 0 && mesh_positive(cam.focal) &&
    is_finite(cam.cx) && is_finite(cam.cy) &&
    finite3(cam.eye) && extent(cam.eye) <= 1e12 && abs(length_sq(cam.forward)-1) < 1e-4 &&
    abs(length_sq(cam.up)-1) < 1e-4 && abs(length_sq(cam.right)-1) < 1e-4 &&
    is_finite(cam.near) && is_finite(cam.far) && cam.near >= 0 && cam.far >= 0 &&
    (cam.far == 0 || cam.far > cam.near)
}

// Scene depth is axial. Multiply by the unnormalized camera ray length
// before marching in world units. This matters at wide perspective angles.
fn camera_sample(f: const Field&, cam: const View&, x: i64, y: i64, depth: f32, available: i64) -> Sample {
    let origin = camera_origin(cam,x,y);
    let direction = camera_ray(cam,x,y);
    let scale = length(direction);
    if !(depth >= 0 && is_finite(depth)) || !finite3(origin) || !mesh_positive(scale) {
        return Sample { Status.BadRay };
    }
    var stop0 = if cam.far > 0 { cam.far } else { 1e30 };
    if depth > 0 { stop0 = min(stop0,depth); }
    march(f,origin,direction/scale,(cam.near as f64)*scale,(stop0 as f64)*scale,available)
}

fn pixel(f: const Field&, cam: const View&, x: i64, y: i64, depth: f32 = 0) -> Sample {
    if !f.ready || !valid_camera(cam) || x < 0 || y < 0 || x >= cam.width || y >= cam.height {
        return Sample { Status.BadFrame };
    }
    camera_sample(f,cam,x,y,depth,f.settings.limits.samples-f.report.samples)
}

// Conservative bound for independent screen callbacks, which do not
// share a running sample counter. Explicit layer renders count actual work.
fn screen_budget(f: const Field&, width: i64, height: i64) -> Status {
    if !f.ready || width < 1 || height < 1 || width > 32768 || height > 32768 { return Status.BadFrame; }
    if f.report.active == 0 { return Status.Ok; }
    let c .= f.settings;
    let steps = ceil(length(f.high-f.low)/c.step);
    if steps > c.limits.steps { return Status.StepLimit; }
    if width*height*(steps as i64)+f.report.samples > c.limits.samples { return Status.SampleLimit; }
    Status.Ok
}

fn render(dst: Layer&, f: const Field&, camera: Camera, width: i64, height: i64,
          depths: const float3[:] = []) -> Report {
    dst.width = 0;
    dst.height = 0;
    dst.pixels.clear();
    if !f.ready || width < 1 || height < 1 || width > 32768 || height > 32768 ||
       (depths.len > 0 && depths.len != width*height) { return Report { Status.BadFrame }; }
    if !finite3(camera.eye) || !finite3(camera.aim) || !finite3(camera.up) ||
       !mesh_positive(length_sq(camera.up)) || !mesh_positive(length_sq(camera.aim-camera.eye)) ||
       !(camera.fov > 0 && camera.fov < 179.99 && camera.aspect >= 0 && is_finite(camera.aspect) &&
         camera.ortho_height >= 0 && is_finite(camera.ortho_height)) { return Report { Status.BadFrame }; }
    let cam = view(camera,width,height);
    if !valid_camera(cam) { return Report { Status.BadFrame }; }
    var r = f.report;
    let limit .= f.settings.limits;
    r.bytes += width*height*16;
    if r.bytes > limit.bytes { r.status = Status.MemoryLimit; return r; }
    dst.pixels.resize(width*height,float4_0);
    for y in height {
        for x in width {
            let i = y*width+x;
            let depth = if depths.len == 0 { 0.0 } else { depths[i].x };
            let q = camera_sample(f,cam,x,y,depth,limit.samples-r.samples);
            if q.status != Status.Ok {
                r.status = q.status;
                dst.pixels.clear();
                return r;
            }
            r.samples += q.steps;
            r.longest = max(r.longest,q.steps);
            dst.pixels[i] = float4 { q.color.x,q.color.y,q.color.z,q.transmittance };
        }
    }
    dst.width = width;
    dst.height = height;
    r
}

fn over(q: Sample, background: float3) -> float3 {
    q.color+background*q.transmittance
}

fn valid_layer(s: const Layer&) -> bool {
    if s.width < 1 || s.height < 1 || s.width > 32768 || s.height > 32768 ||
       s.pixels.len != s.width*s.height { return false; }
    for p in s.pixels {
        if !(p.w >= 0 && p.w <= 1 && texture::valid_rgb(v(p.x,p.y,p.z))) { return false; }
    }
    true
}

fn composite(pixels: float3[:], s: const Layer&) -> Status {
    if pixels.len != s.pixels.len || !valid_layer(s) { return Status.BadFrame; }
    for &p,i in pixels {
        let q = s.pixels[i];
        p = v(q.x,q.y,q.z)+p*q.w;
    }
    Status.Ok
}
