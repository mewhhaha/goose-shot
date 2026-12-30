// A camera or light node is data until the caller selects it for a shot.
// This keeps asset round trips independent of each film's own lighting.
namespace cutscene;
import .scene_nodes;
import .world;
import .events;

let LUMENS_PER_WATT: f32 = 683;

fn valid(lens: Lens) -> bool {
    if !is_finite(lens.near) || !is_finite(lens.far) || !is_finite(lens.aspect) ||
       !is_finite(lens.yfov) || !is_finite(lens.xmag) || !is_finite(lens.ymag) { return false; }
    if lens.ymag != 0 || lens.xmag != 0 {
        return lens.xmag > 0 && lens.ymag > 0 && lens.near >= 0 && lens.far > lens.near &&
               is_finite(lens.xmag/lens.ymag) && is_finite(lens.ymag*2);
    }
    lens.yfov > 0 && lens.yfov < PI && lens.aspect >= 0 && lens.near > 0 &&
    (lens.far == 0 || lens.far > lens.near)
}

fn cone(inner: f32, outer: f32) -> bool {
    inner >= 0 && inner < outer && outer <= 1.5707964
}

fn valid(lamp: Lamp) -> bool {
    let c = lamp.color;
    c.x >= 0 && c.x <= 1 && c.y >= 0 && c.y <= 1 && c.z >= 0 && c.z <= 1 &&
    lamp.intensity >= 0 && is_finite(lamp.intensity) && lamp.range >= 0 && is_finite(lamp.range) &&
    (lamp.kind != Kind.Directional || lamp.range == 0) && (lamp.kind != Kind.Spot || cone(lamp.inner,lamp.outer))
}

fn valid(beam: Beam) -> bool {
    if !finite3(beam.direction) || !is_finite(beam.range) || beam.range < 0 { return false; }
    if beam.direction == float3_0 { return beam.inner == 0 && beam.outer == 0; }
    abs(length_sq(beam.direction)-1) < 0.0001 && cone(beam.inner,beam.outer)
}

fn text(s: const Scene&, label: Label) -> const u8[:] {
    s.rig_text[label.start..label.start+label.size]
}

fn valid_name(s: const Scene&, label: Label) -> bool {
    label.start >= 0 && label.size >= 0 && label.start <= s.rig_text.len &&
    label.size <= s.rig_text.len-label.start && events::valid_text(text(s,label))
}

fn check(s: const Scene&) -> const u8[:] {
    if s.require_punctual && s.punctual.len == 0 { return "missing required KHR_lights_punctual lights"; }
    for lens in s.cameras {
        if !valid(lens) || !valid_name(s,lens.label) { return "invalid glTF camera"; }
    }
    for lamp in s.punctual {
        if !valid(lamp) || !valid_name(s,lamp.label) { return "invalid KHR_lights_punctual light"; }
    }
    for &node in s.nodes {
        if node.camera < -1 || node.camera >= s.cameras.len { return "glTF camera index out of bounds"; }
        if node.light < -1 || node.light >= s.punctual.len { return "glTF punctual light index out of bounds"; }
    }
    return "";
}

fn add_lens(s: Scene&, var lens: Lens, name: const u8[:]) -> i64 {
    lens.label = Label { s.rig_text.len,name.len };
    s.rig_text.append(name);
    s.cameras.push(lens);
    s.cameras.len-1
}

fn add_lamp(s: Scene&, var lamp: Lamp, name: const u8[:]) -> i64 {
    lamp.label = Label { s.rig_text.len,name.len };
    s.rig_text.append(name);
    s.punctual.push(lamp);
    s.punctual.len-1
}

fn camera(s: Scene&, node: i64, lens: Lens, name: const u8[:] = "") -> const u8[:] {
    if node < 0 || node >= s.nodes.len || s.nodes[node].camera >= 0 || !valid(lens) || !events::valid_text(name) {
        return "invalid or occupied camera binding";
    }
    let id = add_lens(s,lens,name);
    s.nodes[node].camera = id;
    return "";
}

fn light(s: Scene&, node: i64, lamp: Lamp, name: const u8[:] = "") -> const u8[:] {
    if node < 0 || node >= s.nodes.len || s.nodes[node].light >= 0 || !valid(lamp) || !events::valid_text(name) {
        return "invalid or occupied punctual light binding";
    }
    let id = add_lamp(s,lamp,name);
    s.nodes[node].light = id;
    return "";
}

// Keep public camera indices stable across parent-first node sorting.
// A shared definition can also be activated by its explicit scene node.
fn camera_node(s: const Scene&, index: i64) -> i64 {
    if index < 0 || index >= s.cameras.len { return -1; }
    for &node,i in s.nodes { if node.camera == index { return i; } }
    return -1;
}

// Camera and light positions use the full parent transform. Orientations
// follow rotations alone. Scale does not change a focal length or cone.
fn activate(s: Scene&, node: i64 = -1, lights: bool = false) -> const u8[:] {
    let err = check(s);
    if err != "" { return err; }
    if node < -1 || node >= s.nodes.len || (node >= 0 && s.nodes[node].camera < 0) {
        return "expected a camera node";
    }
    var world: float4x4[>..] = [];
    var rotations: floatq[>..] = [];
    var eye = s.camera;
    var bulbs: Light[>..] = [];
    var suns: Sun[>..] = [];
    for &n,i in s.nodes {
        if n.parent < -1 || n.parent >= i || !asset::valid_transform(n.local) { return "invalid cutscene pose"; }
        let local = asset::matrix(n.local);
        let rotation = normalize(n.local.rotation);
        let matrix = if n.parent < 0 { local } else { mul(world[n.parent],local) };
        let q = if n.parent < 0 { rotation } else { normalize(mul(rotations[n.parent],rotation)) };
        world.push(matrix);
        rotations.push(q);
        if i != node && (!lights || n.light < 0) { continue; }
        let p = xyz(matrix[3]);
        let direction = rotate(q,v(0,0,-1));
        if !finite3(p) || !finite3(direction) { return "cutscene transform overflow"; }
        if i == node {
            let lens = s.cameras[n.camera];
            let flat = lens.ymag > 0;
            let fov: f32 = if flat { 36.0 } else { lens.yfov*180/PI };
            // A one-metre aim vector loses orientation at distant
            // origins. Lengthen it only when the f32 sum needs it.
            var aim = p+direction;
            if length_sq((aim-p)-direction) > 1e-12 {
                aim = p+direction*max(abs(p.x),max(abs(p.y),abs(p.z)));
            }
            if !(length_sq(unit(aim-p)-direction) <= 1e-10) || fov <= 0 || fov >= 179.99 {
                return "camera exceeds renderer precision";
            }
            let near = if lens.near == 0 { min(1e-8,lens.far*0.5) } else { lens.near };
            eye = Camera { eye: p,aim: aim,up: rotate(q,v(0,1,0)),fov: fov,
                           near: near,ortho_height: 2*lens.ymag,
                           aspect: if flat { lens.xmag/lens.ymag } else { lens.aspect },far: lens.far };
        }
        if lights && n.light >= 0 {
            let lamp = s.punctual[n.light];
            let energy = lamp.color*(lamp.intensity/LUMENS_PER_WATT);
            if lamp.kind == Kind.Directional { suns.push(Sun { direction,0,energy }); }
            else {
                let beam = if lamp.kind == Kind.Spot { Beam { direction,lamp.range,lamp.inner,lamp.outer } }
                           else { Beam { range: lamp.range } };
                bulbs.push(Light { center: p,intensity: energy,beam: beam });
            }
        }
    }
    if lights && bulbs.len+suns.len == 0 { return "input contains no punctual light nodes"; }
    s.camera = eye;
    if lights {
        s.lights.clear();
        s.lights.append(bulbs);
        s.suns.clear();
        s.suns.append(suns);
    }
    return "";
}

fn orientation(direction: float3, up: float3) -> floatq {
    let forward = unit(direction);
    let across = cross(forward,up);
    var right = unit(across);
    if length_sq(across) <= 1e-12*length_sq(up) || length_sq(right) < 0.5 {
        right = if abs(forward.y) > 0.9 { unit(v(1,0,0)-forward*forward.x) }
                else { unit(cross(forward,v(0,1,0))) };
    }
    let basis: float3x3 = [right,cross(right,forward),-forward];
    normalize(quat_cast(basis))
}

fn radiant(rgb: float3) -> bool {
    finite3(rgb) && rgb.x >= 0 && rgb.y >= 0 && rgb.z >= 0 && is_finite(peak(rgb)*LUMENS_PER_WATT)
}

fn photometric(kind: Kind, rgb: float3) -> Lamp {
    let strength = peak(rgb);
    Lamp { kind,if strength > 0 { rgb/strength } else { float3_1 },strength*LUMENS_PER_WATT }
}

// Explicitly add the film camera and/or direct sources as independent roots.
// Reject area emitters and finite solar disks before changing the hierarchy.
fn capture(s: Scene&, include_camera: bool = true, include_lights: bool = true,
           aspect: f32 = 0) -> const u8[:] {
    let c = s.camera;
    var lens = Lens {};
    if include_camera {
        let gate = if c.aspect > 0 { c.aspect } else { aspect };
        if c.ortho_height > 0 {
            if !(gate > 0) { return "orthographic camera export needs the viewport aspect ratio"; }
            lens = Lens { near: c.near,far: if c.far == 0 { max(1000.0,c.near*2) } else { c.far },
                          xmag: c.ortho_height*0.5*gate,ymag: c.ortho_height*0.5 };
        } else { lens = Lens { c.fov*PI/180,gate,c.near,c.far }; }
        if !valid(lens) || !finite3(c.eye) || !finite3(c.up) || !finite3(c.aim) ||
           length_sq(unit(c.aim-c.eye)) < 0.5 { return "invalid film camera for glTF export"; }
    }
    if include_lights {
        for &l in s.lights {
            if l.u != float3_0 || l.v != float3_0 { return "KHR_lights_punctual cannot represent an area light"; }
            if !valid(l.beam) || !finite3(l.center) || !radiant(l.intensity) { return "invalid film punctual light"; }
        }
        for &sun in s.suns {
            if sun.radius_deg != 0 { return "KHR_lights_punctual cannot represent a finite solar disk"; }
            if !radiant(sun.irradiance) || !finite3(sun.direction) ||
               length_sq(unit(sun.direction)) < 0.5 { return "invalid film directional light"; }
        }
    }
    if include_camera {
        let index = add_node(s,-1,Transform { c.eye,orientation(c.aim-c.eye,c.up) },"Film camera");
        let id = add_lens(s,lens,"Film camera");
        s.nodes[index].camera = id;
    }
    if include_lights {
        for &l in s.lights {
            let spot = l.beam.direction != float3_0;
            let q = if spot { orientation(l.beam.direction,v(0,1,0)) } else { floatq_identity };
            let index = add_node(s,-1,Transform { l.center,q });
            var lamp = photometric(if spot { Kind.Spot } else { Kind.Point },l.intensity);
            lamp.range = l.beam.range;
            if spot { lamp.inner = l.beam.inner; lamp.outer = l.beam.outer; }
            let id = add_lamp(s,lamp,"");
            s.nodes[index].light = id;
        }
        for &sun in s.suns {
            let q = orientation(sun.direction,v(0,1,0));
            let index = add_node(s,-1,Transform { float3_0,q });
            let id = add_lamp(s,photometric(Kind.Directional,sun.irradiance),"");
            s.nodes[index].light = id;
        }
    }
    return "";
}
