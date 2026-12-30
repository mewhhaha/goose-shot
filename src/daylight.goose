// Artist-directed daylight in relative linear radiometric units. The
// illumination panorama omits the solar disk. Analytic light sampling
// handles its direct and reflected energy once.
namespace daylight;
import .render;
import .image;
import os;

struct Cycle {
    sunrise: f32 = 6,
    sunset: f32 = 18,
    elevation: f32 = 58,       // maximum altitude in degrees
    bearing: f32 = 0,          // noon heading from -Z toward +X
    arc: f32 = 180,            // azimuth covered between sunrise and sunset
    radius: f32 = 0.266,       // angular radius in degrees
    irradiance: float3 = float3 { 5.4,5.1,4.7 },
    sky_strength: f32 = 1,
    haze: f32 = 0.3,
    ground: float3 = float3 { 0.16,0.12,0.085 },
}

struct Haze {
    half_distance: f32 = 80,  // zero disables aerial attenuation
    clear_distance: f32 = 3,
    base: f32 = 0,
    half_height: f32 = 15,
}

struct Sky {
    sun: Sun = Sun { float3 { 0,-1,0 },0.266,float3_0 },
    zenith: float3 = float3_0,
    horizon: float3 = float3_0,
    ground: float3 = float3_0,
    glow: float3 = float3_0,
    haze: f32 = 0,
    hour: f32 = 0,
}

struct Rig {
    sky: Sky = Sky {},
    light: i32 = -1,
    texture: i32 = -1,
    width: i64 = 0,
}

fn valid(h: Haze) -> bool {
    return h.half_distance >= 0 && is_finite(h.half_distance)
        && h.clear_distance >= 0 && is_finite(h.clear_distance)
        && is_finite(h.base) && h.half_height >= 0.001 && is_finite(h.half_height);
}

fn ramp(a: f32, b: f32, x: f32) -> f32 {
    let t = clamp((x-a)/(b-a),0.0,1.0);
    return t*t*(3-2*t);
}

// A 24-hour periodic curve with independent daylight and nighttime arcs.
// This is a controllable sun path, without astronomical date assumptions.
fn evaluate(c: Cycle, hour: f32) -> Sky,bool {
    if !(c.sunrise >= 0 && c.sunset <= 24 && c.sunset-c.sunrise >= 0.1 && c.sunset-c.sunrise <= 23.9
        && c.elevation >= 0.1 && c.elevation <= 90 && abs(c.bearing) <= 360
        && c.arc >= 0 && c.arc <= 360 && c.radius >= 0.01 && c.radius <= 10
        && c.haze >= 0 && c.haze <= 1 && c.sky_strength >= 0 && c.sky_strength <= 1e5
        && texture::valid_rgb(c.ground) && peak(c.ground) <= 1
        && texture::valid_rgb(c.irradiance) && peak(c.irradiance) <= 1e6 && abs(hour) <= 1e6) {
        return Sky {},false;
    }
    let h = hour-floor(hour/24)*24;
    let elapsed = if h < c.sunrise { h-c.sunrise+24 } else { h-c.sunrise };
    let light = c.sunset-c.sunrise;
    let day = elapsed <= light;
    let u = if day { elapsed/light } else { (elapsed-light)/(24-light) };
    let az = if day { c.bearing+(u-0.5)*c.arc } else { c.bearing+0.5*c.arc+u*(360-c.arc) };
    let yaw = az*0.017453293;
    let alt = c.elevation*0.017453293*trig::sin(3.14159265*u)*(if day { 1 } else { -1 });
    let y = trig::sin(alt);
    let toward = normalize(v(trig::sin(yaw)*trig::cos(alt),y,-trig::cos(yaw)*trig::cos(alt)));
    let sunlit = ramp(-0.15,0.19,y);
    let direct = ramp(0,0.085,y);
    let warm = 1-ramp(0,0.54,y);
    let amber = v(1,0.38,0.13);
    let tint = lerp(float3_1,amber,warm);
    let energy = c.irradiance*tint*(direct*(1-0.32*c.haze*(0.25+0.75*warm)));
    let night = v(0.002,0.004,0.012);
    let noon = lerp(v(0.12,0.31,0.76),v(0.56,0.65,0.79),c.haze);
    let top = lerp(noon,v(0.09,0.095,0.26),warm);
    let sky = lerp(night,top,sunlit)*c.sky_strength;
    let mid = lerp(v(0.85,1.02,1.24),v(1.05,0.36,0.14),warm);
    let horizon = lerp(night*2,mid,sunlit)*c.sky_strength;
    let ground = c.ground*(energy*(max(0.0,y)/3.14159265)+sky);
    let glow = tint*(sunlit*(0.6+0.85*c.haze)*c.sky_strength);
    return Sky { Sun { -toward,c.radius,energy },sky,horizon,ground,glow,c.haze,h },true;
}

// Smooth diffuse sky and circumsolar glow, excluding the direct disk.
fn radiance(s: Sky, direction: float3) -> float3 {
    let d = unit(direction);
    let height = max(0.0,d.y);
    let mix = (1-height)/(1+height*(3.5-2.7*s.haze));
    let diffuse = lerp(s.zenith,s.horizon,mix);
    let cosine = clamp(dot(d,-s.sun.direction),-1.0,1.0);
    let lobe = trig::exp2((cosine-1)*(34-26*s.haze));
    return lerp(s.ground,diffuse+s.glow*lobe,ramp(-0.18,0,d.y));
}

fn setup(s: Scene&, rig: Rig&, c: Cycle, hour: f32, width: i64 = 512) -> const u8[:] {
    let sky,ok = evaluate(c,hour);
    if !ok || width < 16 || width > 4096 || width%2 != 0 { return "invalid daylight settings or width"; }
    let height = width/2;
    var start = 0;
    if rig.texture == -1 && rig.light == -1 {
        rig.light = s.suns.len as i32;
        s.suns.push(sky.sun);
        start = s.texels.len;
        rig.texture = texture::image(s,width,height);
        s.texels.resize(start+width*height,float3_0);
        rig.width = width;
    } else {
        if rig.texture < 0 || rig.texture >= s.textures.len || rig.light < 0 || rig.light >= s.suns.len
            || rig.width != width || s.suns[rig.light] != rig.sky.sun { return "stale daylight rig"; }
        match s.textures[rig.texture] {
            Image img => {
                if img.width != width || img.height != height || img.first+width*height > s.texels.len {
                    return "stale daylight panorama";
                }
                start = img.first;
            },
            Procedural _ => { return "expected a daylight image"; },
        }
        s.suns[rig.light] = sky.sun;
    }
    rig.sky = sky;
    s.environment_texture = rig.texture;
    s.environment_rotation = 0;
    s.environment_strength = 1;
    var ring: float2[>..] = [];
    for x in width {
        let lon: f32 = 6.2831853*((x+0.5)/width-0.5);
        ring.push(float2 { trig::sin(lon),-trig::cos(lon) });
    }
    for y in height {
        let lat: f32 = 3.14159265*(0.5-(y+0.5)/height);
        let sin = trig::sin(lat);
        let cos = trig::cos(lat);
        for col,x in ring {
            s.texels[start+y*width+x] = radiance(sky,v(col.x*cos,sin,col.y*cos));
        }
    }
    return "";
}

// Integrate density along the sightline. It stays constant below the base,
// then halves every half_height above it. Skip a clear foreground interval.
fn transmission(h: Haze, eye: float3, point: float3) -> f32 {
    if h.half_distance <= 0 { return 1; }
    let len = length(point-eye);
    if len <= h.clear_distance { return 1; }
    let y0 = lerp(eye.y,point.y,h.clear_distance/len);
    let low = (min(y0,point.y)-h.base)/h.half_height;
    let high = (max(y0,point.y)-h.base)/h.half_height;
    var density: f32 = 1;
    if high > 0 {
        if high-low < 0.0001 {
            density = trig::exp2(-max(0.0,(low+high)*0.5));
        } else {
            let below = max(0.0,-low);
            let above = (trig::exp2(-max(0.0,low))-trig::exp2(-high))*1.44269504;
            density = clamp((below+above)/(high-low),0.0,1.0);
        }
    }
    return trig::exp2(-(len-h.clear_distance)*density/h.half_distance);
}

// The environment is already present in camera misses. Add the analytic
// disk there only. Depth is axial distance for both projection modes.
fn composite(rig: Rig, c: Camera, cfg: Render, haze: Haze, depth: const float3[:],
             pixels: float3[:]) -> bool {
    if cfg.pass != Pass.Beauty || cfg.transparent { return true; }
    if !valid(haze) || rig.light < 0 || depth.len != pixels.len || depth.len != cfg.width*cfg.height {
        return false;
    }
    let cam = view(c,cfg.width,cfg.height);
    let disk = solar_disk(rig.sky.sun);
    let radius = sqrt(2*disk.spread);
    let aa: f32 = if cam.orthographic { 0 } else { 0.5/cam.focal };
    // Integrate the cubic edge profile in chord space. Give a smaller
    // disk one filter footprint and reduce radiance to preserve its flux.
    let extent = max(radius,aa);
    let scale = radius*radius/(extent*extent+0.2*aa*aa);
    for &color,i in pixels {
        let x = i%cfg.width;
        let y = i/cfg.width;
        let ray = camera_ray(cam,x,y);
        let dir = unit(ray);
        if depth[i].x <= 0 {
            let d = length(dir-disk.frame.z);
            let coverage: f32 = if aa > 0 { scale*(1-ramp(extent-aa,extent+aa,d)) }
                                else if d <= radius { 1 } else { 0 };
            color += disk.power*(disk.pdf*coverage);
        } else if haze.half_distance > 0 {
            let eye = camera_origin(cam,x,y);
            let factor = transmission(haze,eye,eye+ray*depth[i].x);
            if factor < 1 { color = lerp(radiance(rig.sky,dir),color,factor); }
        }
    }
    return true;
}

fn render(s: const Scene&, rig: Rig, cfg: Render, pixels: float3[>..]&,
          haze: Haze = Haze {}) -> const u8[:] {
    if cfg.pass == Pass.Beauty && !cfg.transparent &&
       (!valid(haze) || rig.light < 0 || rig.light >= s.suns.len || s.suns[rig.light] != rig.sky.sun ||
        rig.texture != s.environment_texture || s.environment_rotation != 0 || s.environment_strength != 1) {
        return "invalid haze or inactive daylight rig";
    }
    ::render(s,cfg,pixels);
    if cfg.pass != Pass.Beauty || cfg.transparent { return ""; }
    var pass = cfg;
    pass.pass = Pass.Depth;
    var depth: float3[>..] = [];
    ::render(s,pass,depth);
    if !composite(rig,s.camera,cfg,haze,depth,pixels) { return "unable to apply daylight"; }
    return "";
}

fn triple(out: u8[>..]&, value: float3) {
    format(out,"[",value.x,",",value.y,",",value.z,"]");
}

fn save(s: const Scene&, rig: Rig, prefix: const u8[:], haze: Haze = Haze {}) -> const u8[:] {
    let cam = s.camera;
    if !finite3(cam.eye) || !finite3(cam.aim) || !finite3(cam.up) || cam.eye == cam.aim ||
       !is_finite(cam.fov) || cam.fov <= 0 || cam.fov >= 180 || !is_finite(cam.ortho_height) ||
       !is_finite(cam.near) || cam.near <= 0 || cam.ortho_height < 0 { return "invalid export camera"; }
    if prefix.len == 0 || !valid(haze) || rig.texture < 0 || rig.texture >= s.textures.len ||
       rig.light < 0 || rig.light >= s.suns.len || s.suns[rig.light] != rig.sky.sun ||
       s.environment_texture != rig.texture || s.environment_rotation != 0 || s.environment_strength != 1 {
        return "invalid sky export settings";
    }
    match s.textures[rig.texture] {
        Procedural _ => { return "expected a daylight panorama"; },
        Image p => {
            if p.width != rig.width || p.height != rig.width/2 || p.first+p.width*p.height > s.texels.len {
                return "stale sky export";
            }
            let err = save_linear(str(prefix,".exr"),p.width,p.height,s.texels[p.first..p.first+p.width*p.height]);
            if err != "" { return err; }
        },
    }
    let sky = rig.sky;
    let disk = solar_disk(sky.sun);
    var out: u8[>..] = [];
    out.append("{\"version\":1,\"projection\":\"equirectangular\",\"center\":\"-Z\",\"up\":\"+Y\",");
    format(out,"\"disk_in_map\":false,\"hour\":",sky.hour,",\"direction\":");
    triple(out,sky.sun.direction);
    format(out,",\"radius_deg\":",sky.sun.radius_deg,",\"irradiance\":");
    triple(out,sky.sun.irradiance);
    out.append(",\"disk_radiance\":");
    triple(out,disk.power*disk.pdf);
    out.append(",\"horizon\":");
    triple(out,sky.horizon);
    format(out,",\"fog\":{\"half_distance\":",haze.half_distance,",\"clear_distance\":",haze.clear_distance,
           ",\"base\":",haze.base,",\"half_height\":",haze.half_height,"},\"camera\":{\"eye\":");
    triple(out,s.camera.eye);
    out.append(",\"aim\":");
    triple(out,s.camera.aim);
    out.append(",\"up\":");
    triple(out,s.camera.up);
    format(out,",\"near\":",s.camera.near,",\"fov\":",s.camera.fov,",\"ortho_height\":",s.camera.ortho_height,"}}\n");
    if !write_file_atomic(str(prefix,".sky.json"),out) { return "unable to write sky settings"; }
    return "";
}
