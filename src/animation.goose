import .world;
import .diagnostics;

// A parameter holds its current value. The CLI starts at the authored
// value and checks any --set override against its declared interval.
struct Param { name: const u8[:], value: f32, low: f32, high: f32 }

struct Frame {
    number: i64,
    time: f32,      // seconds since frame zero, including any shutter offset
    fps: i64,
    frames: i64,
    params: const Param[:],
    width: i64 = 640, height: i64 = 360, // full sensor resolution, including when cropped
}

fn param(f: Frame, name: const u8[:]) -> f32 {
    for p in f.params { if p.name == name { return p.value; } }
    if diagnostic::current.enabled {
        diagnostic::error("unknown film parameter, use --params to list controls","unknown_parameter","","",name,1);
    }
    abort("unknown film parameter");
}

fn progress(f: Frame) -> f32 {
    if f.frames <= 1 { return 0.0; }
    clamp(f.time * f.fps / (f.frames-1), 0.0, 1.0)
}

fn ramp(t: f32, start: f32, end: f32) -> f32 {
    if start == end { return if t < start { 0.0 } else { 1.0 }; }
    clamp((t-start)/(end-start), 0.0, 1.0)
}

fn cubic(t: f32, a: f32, b: f32) -> f32 {
    let u = 1.0 - t;
    t*(3.0*u*(u*a + t*b) + t*t)
}

// Solve the horizontal component first. This also handles vertical handles.
fn bezier(t: f32, x1: f32, y1: f32, x2: f32, y2: f32) -> f32 {
    if t <= 0.0 { return 0.0; }
    if t >= 1.0 { return 1.0; }
    var a: f32 = 0.0;
    var b: f32 = 1.0;
    for i in 23 {
        let mid = 0.5 * (a + b);
        if cubic(mid,x1,x2) < t { a = mid; } else { b = mid; }
    }
    cubic(0.5*(a+b),y1,y2)
}

enum Ease { Hold, Linear, Smooth, In, Out }
fn ease(t: f32, kind: Ease) -> f32 {
    match kind {
        Hold => if t < 1.0 { 0.0 } else { 1.0 },
        Linear => t,
        Smooth => t*t*(3.0 - 2.0*t),
        In => t*t,
        Out => t*(2.0-t),
    }
}

// Keys are in seconds. Each key sets the ease for the outgoing segment.
struct Key<T> { time: f32, value: T, curve: Ease = Ease.Smooth }
fn track<T>(t: f32, keys: const Key<T>[:]) -> T {
    assert(keys.len > 0);
    if t <= keys[0].time { return keys[0].value; }
    for i in 1..keys.len {
        let b = keys[i];
        if t < b.time {
            let a = keys[i-1];
            return lerp(a.value, b.value, ease(ramp(t, a.time, b.time), a.curve));
        }
    }
    return keys[keys.len-1].value;
}

fn blend(a: Transform, b: Transform, t: f32) -> Transform {
    Transform { lerp(a.translation, b.translation, t), nlerp(a.rotation, b.rotation, t),
                lerp(a.scale, b.scale, t) }
}

fn photograph(eye: float3, aim: float3, focus: f32, sensor_height: f32,
              focal: f32, stop: f32) -> Camera {
    let fov = trig::atan2(sensor_height*0.5, focal) * 114.591559;
    Camera { eye: eye, aim: aim, fov: fov, focus: focus,
             aperture: if stop > 0.0 { focal/(2.0*stop) } else { 0.0 } }
}

fn orbit(aim: float3, radius: f32, yaw: f32, rise: f32, fov: f32) -> Camera {
    let eye = aim + v(radius * trig::sin(yaw), rise, radius * trig::cos(yaw));
    Camera { eye: eye, aim: aim, fov: fov, focus: distance(eye, aim) }
}

struct CameraMove {
    truck: f32 = 0.0, pedestal: f32 = 0.0, dolly: f32 = 0.0,
    pan_deg: f32 = 0.0, tilt_deg: f32 = 0.0, roll_deg: f32 = 0.0,
}

// Translate along the original camera axes, then pan right, tilt up
// and roll clockwise. Positive dolly moves toward the subject.
fn move_camera(var c: Camera, move: CameraMove) -> Camera {
    let frame = view(c,1,1);
    let shift = frame.right*move.truck + frame.up*move.pedestal + frame.forward*move.dolly;
    let d = distance(c.eye,c.aim);
    c.eye += shift;
    if move.pan_deg == 0.0 && move.tilt_deg == 0.0 && move.roll_deg == 0.0 {
        c.aim += shift;
        return c;
    }
    let pan = move.pan_deg*0.01745329252;
    let tilt = move.tilt_deg*0.01745329252;
    let roll = move.roll_deg*0.01745329252;
    let right = frame.right*trig::cos(pan) - frame.forward*trig::sin(pan);
    let level = frame.forward*trig::cos(pan) + frame.right*trig::sin(pan);
    let forward = level*trig::cos(tilt) + frame.up*trig::sin(tilt);
    let up = frame.up*trig::cos(tilt) - level*trig::sin(tilt);
    c.aim = c.eye + forward*d;
    c.up = up*trig::cos(roll) + right*trig::sin(roll);
    c
}

// Slide parallel to the sensor to place a point at normalized (u,v)
// from the upper left. Leave the lens and subject depth unchanged.
fn pin_subject(c: Camera&, point: float3, width: i64, height: i64, u: f32, v: f32) -> bool {
    if width <= 0 || height <= 0 || !finite3(point) || !is_finite(u) || !is_finite(v) ||
       !(c.near > 0.0) || !(c.ortho_height >= 0.0) || !(c.fov > 0.0 && c.fov < 179.99) || !finite3(c.up) { return false; }
    let cam = view(c,width,height);
    let delta = point-c.eye;
    let depth = dot(delta,cam.forward);
    if (c.far > 0 && depth > c.far) || !(depth >= c.near) || !is_finite(depth) || !is_finite(cam.focal) || cam.focal <= 0.0 { return false; }
    let scale = if cam.orthographic { 1.0/cam.focal } else { depth/cam.focal };
    let x = dot(delta,cam.right) - (u-0.5)*width*scale;
    let y = dot(delta,cam.up) - (0.5-v)*height*scale;
    let shift = cam.right*x + cam.up*y;
    var next = c;
    next.eye += shift;
    next.aim += shift;
    if !finite3(next.eye) || !finite3(next.aim) || length_sq(next.aim-next.eye) < 1.0e-12 { return false; }
    // At very large coordinates a small eye-to-aim difference can be
    // lost to f32 rounding. Confirm the new composition before applying it.
    let updated = view(next,width,height);
    let p = project(updated,point);
    if !finite3(p) || p.z < c.near || (c.far > 0 && p.z > c.far) || abs((p.x+0.5)/width-u) > 0.0001 ||
       abs((p.y+0.5)/height-v) > 0.0001 { return false; }
    c = next;
    true
}
