// Artist-authored bones are local to rigid joint frames. Visible profiles,
// simple capsule colliders and attachment landmarks share the same pose.
namespace bone;
import .rig;

struct Bone {
    name: u8[..96],
    joint: i32,
    proximal: float3,
    distal: float3,
    roll: float3,
    radius: f32,
    head: f32 = 1.65,
    tail: f32 = 1.4,
    aspect: f32 = 0.9,
    mesh: i32 = -1,
}
struct Landmark { name: u8[..96], bone: i32, local: float3 }
root struct Model {
    bones: Bone[>..] = [],
    landmarks: Landmark[>..] = [],
}
struct Frame { proximal: float3, distal: float3, axis: float3, up: float3, side: float3 }
struct Capsule { a: float3, b: float3, radius: f32 }

fn valid(b: const Bone&) -> bool {
    let edge = b.distal-b.proximal;
    if b.name.len == 0 || b.joint < 0 || b.mesh < -1 ||
       !mesh_finite(b.proximal) || !mesh_finite(b.distal) || !mesh_positive(length_sq(edge)) ||
       !mesh_positive(length_sq(b.roll)) || !mesh_positive(b.radius) ||
       !mesh_positive(b.head) || !mesh_positive(b.tail) || !mesh_positive(b.aspect) {
        return false;
    }
    length_sq(cross(normalize(edge),normalize(b.roll))) > 1e-10
}

fn add(model: Model&, skeleton: const rig::Skeleton&, b: Bone) -> i32 {
    if !valid(b) || b.joint >= skeleton.joints.len { return -1; }
    for &other in model.bones { if other.name == b.name { return -1; } }
    let id = model.bones.len as i32;
    model.bones.push(b);
    id
}

fn find(model: const Model&, name: const u8[:]) -> i32 {
    for &mark,i in model.landmarks { if mark.name[..] == name { return i as i32; } }
    -1
}

fn attach(model: Model&, mark: Landmark) -> i32 {
    if mark.bone < 0 || mark.bone >= model.bones.len || !mesh_finite(mark.local) ||
       mark.name.len == 0 || find(model,mark.name[..]) >= 0 { return -1; }
    let id = model.landmarks.len as i32;
    model.landmarks.push(mark);
    id
}

fn point(model: const Model&, skeleton: const rig::Skeleton&, id: i32) -> float3, bool {
    if id < 0 || id >= model.landmarks.len { return float3_0,false; }
    let mark .= model.landmarks[id];
    let joint = model.bones[mark.bone].joint;
    if joint < 0 || joint >= skeleton.joints.len { return float3_0,false; }
    let pose = skeleton.joints[joint].world;
    let p = pose.translation+rotate(pose.rotation,mark.local);
    return p,mesh_finite(p);
}

fn local_frame(b: const Bone&) -> Frame {
    let axis = normalize(b.distal-b.proximal);
    let side = normalize(cross(axis,normalize(b.roll)));
    Frame { b.proximal,b.distal,axis,cross(side,axis),side }
}

fn frame(s: const rig::Skeleton&, b: const Bone&) -> Frame {
    let local = local_frame(b);
    let p = s.joints[b.joint].world;
    let q = p.rotation;
    Frame { p.translation+rotate(q,local.proximal),p.translation+rotate(q,local.distal),
            rotate(q,local.axis),rotate(q,local.up),rotate(q,local.side) }
}

fn capsule(s: const rig::Skeleton&, b: const Bone&) -> Capsule {
    let f = frame(s,b);
    Capsule { f.proximal,f.distal,b.radius }
}

fn closest(c: Capsule, p: float3) -> float3 {
    let axis = c.b-c.a;
    let size = length_sq(axis);
    if size == 0 { return c.a; }
    c.a+axis*clamp(dot(p-c.a,axis)/size,0.0,1.0)
}

fn clearance(c: Capsule, p: float3) -> f32 { distance(p,closest(c,p))-c.radius }

// Make a tapered shaft with a rounded proximal head and a wider distal
// articulation. The roll vector sets the tall axis of its cross sections.
fn surface(out: Mesh&, b: const Bone&, sides: i64 = 20) -> bool {
    if !valid(b) || sides < 3 || sides > 4096 { return false; }
    let f = local_frame(b);
    let length0 = distance(b.proximal,b.distal);
    let cap = min(0.05,b.radius/length0);
    let rows: f32[14] = [-cap,-0.75*cap,0,0.045,0.09,0.18,0.37,0.6,0.79,0.895,0.95,1,1+0.7*cap,1+cap];
    let width: f32[14] = [0.2,0.74*b.head,b.head,0.96*b.head,1.17,0.97,0.88,0.9,
                          1.03,1.19,b.tail,0.98*b.tail,0.68*b.tail,0.16];
    var points: float3[>..] = [];
    for t,i in rows {
        let middle = b.proximal+(b.distal-b.proximal)*t;
        let head = 1.0-ramp(t,0.0,0.16);
        let tail = ramp(t,0.84,1.0);
        let center = middle+f.up*(0.23*b.radius*head);
        let radius = b.radius*width[i];
        for j in sides {
            let angle: f32 = 6.28318530718*j/sides;
            let u = trig::cos(angle)*radius;
            let v0 = trig::sin(angle)*radius*b.aspect*(1.0+tail*0.35);
            let p = center+f.up*u+f.side*v0;
            if !mesh_finite(p) { return false; }
            points.push(p);
        }
    }
    let count = out.positions.len;
    loft(out,points[..],sides,LoftOptions { cap:true });
    out.positions.len > count
}

fn draw(s: Scene&, skeleton: const rig::Skeleton&, b: const Bone&, material: Material) -> bool {
    if !valid(b) || b.joint >= skeleton.joints.len || b.mesh >= s.meshes.len { return false; }
    var id = b.mesh;
    if id < 0 {
        var shape = Mesh {};
        if !surface(shape,b) { return false; }
        id = add_mesh(s,shape);
    }
    instance(s,id,rig::place(skeleton,b.joint),material);
    true
}

// Read the basis in red (long axis), green (roll) and blue (cross axis).
// Every named attachment is a separate gold point.
fn inspect(s: Scene&, skeleton: const rig::Skeleton&, model: const Model&, size: f32 = 0.05) -> bool {
    if !mesh_positive(size) { return false; }
    var rod = Mesh {};
    cylinder(rod,size*0.033,size,12,true);
    let line = add_mesh(s,rod);
    var dot0 = Mesh {};
    uv_sphere(dot0,size*0.095,16,8);
    let pin = add_mesh(s,dot0);
    let colors = [v(0.91,0.04,0.02),v(0.05,0.69,0.12),v(0.04,0.21,0.95)];
    for &b in model.bones {
        if b.joint < 0 || b.joint >= skeleton.joints.len { return false; }
        let f = frame(skeleton,b);
        for axis,i in [f.axis,f.up,f.side] {
            let q = rig::swing(v(0,1,0),axis,v(1,0,0));
            let x = Transform { translation:f.proximal+f.side*(2.6*b.radius)+axis*(0.5*size),rotation:q };
            instance(s,line,x,Material { albedo:colors[i],emission:colors[i]*0.27 });
        }
    }
    for i in model.landmarks.len {
        let p,ok = point(model,skeleton,i as i32);
        if !ok { return false; }
        instance(s,pin,at(p),Material { albedo:v(0.98,0.39,0.015),emission:v(0.45,0.15,0.01) });
    }
    true
}
