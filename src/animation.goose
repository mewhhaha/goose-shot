import .world;

// A parameter holds its current value. The CLI starts at the authored
// value and checks any --set override against its declared interval.
struct Param { name: const u8[:], value: f32, low: f32, high: f32 }

struct Frame {
    number: i64,
    time: f32,      // seconds since frame zero, including any shutter offset
    fps: i64,
    frames: i64,
    params: const Param[:],
}

fn param(f: Frame, name: const u8[:]) -> f32 {
    for p in f.params { if p.name == name { return p.value; } }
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
