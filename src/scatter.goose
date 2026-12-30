// World-area sampling with an ordered, spatially hashed spacing test.
namespace scatter;
import .groom;
import .world;
import dictionary;

struct Prototype {
    mesh: i32,
    material: i32,
    weight: f32 = 1,
}

struct Plan {
    seed: u64 = 1,
    count: i64 = 100,
    max_attempts: i64 = 10000,
    spacing: f32 = 0,
    min_slope: f32 = 0, // degrees from world +Y, measured on the triangle
    max_slope: f32 = 90,
    tilt: f32 = 0,      // maximum degrees off the surface normal
    min_spin: f32 = 0,
    max_spin: f32 = 360,
    min_scale: f32 = 1,
    max_scale: f32 = 1,
}

struct Report {
    first_instance: i64 = 0, // start of this batch in the scene
    placed: i64 = 0,
    attempts: i64 = 0,
    rejected_spacing: i64 = 0,
    unique_meshes: i64 = 0,
    unique_triangles: i64 = 0,
    weighted_area: f64 = 0,
}

struct Face {
    index: int3,
    normal: float3,
    weight: float3,
    end: f64,
}

struct Cell { x: i64, y: i64, z: i64 }

fn hash(c: Cell) -> u64 {
    hash_combine(hash_combine(::hash(c.x),::hash(c.y)),::hash(c.z))
}

fn valid(p: const Plan&) -> bool {
    return p.count >= 0 && p.count <= 1000000 && p.max_attempts >= 0 && p.max_attempts <= 10000000
        && (p.spacing == 0 || (p.spacing >= 1e-8 && p.spacing <= 1e12))
        && p.min_slope >= 0 && p.min_slope <= p.max_slope && p.max_slope <= 180
        && p.tilt >= 0 && p.tilt <= 180
        && p.min_spin >= -360 && p.min_spin <= p.max_spin && p.max_spin <= 360
        && mesh_positive(p.min_scale) && p.min_scale <= p.max_scale && is_finite(p.max_scale);
}

let RAD: f32 = 0.017453292519943295;

fn precise(q: float3) -> double3 { double3 { q.x,q.y,q.z } }

fn point3(q: double3) -> float3 { v(q.x as f32,q.y as f32,q.z as f32) }

// Filter before sampling. The integral of a linear mask over each face
// equals its area times the mean of the three corner weights.
fn distribution(points: float3[>..]&, faces: Face[>..]&, m: const Mesh&, t: Transform,
                p: const Plan&, mask: const f32[:]) -> f64,const u8[:] {
    if !mesh_finite(t.translation) || !mesh_positive(length_sq(t.rotation)) ||
       !mesh_finite(t.scale) || t.scale.x == 0 || t.scale.y == 0 || t.scale.z == 0 {
        return 0,"invalid scatter transform";
    }
    if mask.len != 0 && mask.len != m.positions.len { return 0,"expected one scatter weight per vertex"; }
    for w in mask { if !(w >= 0 && w <= 1) { return 0,"scatter weight outside 0 to 1"; } }
    let rot = normalize(t.rotation);
    let flip = (t.scale.x < 0) != ((t.scale.y < 0) != (t.scale.z < 0));
    for vtx in m.positions {
        let q = rotate(rot,vtx*t.scale)+t.translation;
        let span = max(abs(q.x),max(abs(q.y),abs(q.z)));
        if !mesh_finite(q) || span > 1e15 || (p.spacing > 0 && span > p.spacing*1e14) {
            return 0,"scatter coordinates exceed spacing precision";
        }
        points.push(q);
    }
    let low = trig::cos(p.max_slope*RAD)-1e-6;
    let high = trig::cos(p.min_slope*RAD)+1e-6;
    var total: f64 = 0;
    for f in m.faces {
        for i in [f.x,f.y,f.z] {
            if i < 0 || i >= points.len { return 0,"invalid scatter face index"; }
        }
        let a = precise(points[f.x]);
        let edge = cross(precise(points[f.y])-a,precise(points[f.z])-a);
        let area2 = length(edge);
        if !is_finite(area2) { return 0,"scatter area exceeds mesh precision"; }
        if area2 == 0 { continue; }
        let normal = point3((if flip { -edge } else { edge })/area2);
        if normal.y < low || normal.y > high { continue; }
        let w = groom::mask(mask,f);
        let weight = w.x+w.y+w.z;
        if weight == 0 { continue; }
        total += area2*weight/6;
        faces.push(Face { f,normal,w,total });
    }
    return total,"";
}

fn choose(faces: const Face[:], x: f64) -> Face {
    var lo = 0;
    var hi = faces.len-1;
    while lo < hi {
        let mid = (lo+hi)/2;
        if faces[mid].end <= x { lo = mid+1; } else { hi = mid; }
    }
    return faces[lo];
}

fn cell(q: float3, step: f64) -> Cell {
    Cell { floor(q.x/step) as i64, floor(q.y/step) as i64,
           floor(q.z/step) as i64 }
}

// Each cell holds a linked list of indices relative to the batch start.
fn available(heads: dictionary<Cell,i64>&, links: const i64[:], batch: const Instance[:],
             at_cell: Cell, q: float3, spacing: f32) -> bool {
    for z in -1..2 {
        for y in -1..2 {
            for x in -1..2 {
                let key = Cell { at_cell.x+x,at_cell.y+y,at_cell.z+z };
                let head = heads.get(key);
                if !head { continue; }
                var i: i64 = head;
                while i >= 0 {
                    let delta = q-batch[i].transform.translation;
                    if length_sq(delta) < spacing*spacing { return false; }
                    i = links[i];
                }
            }
        }
    }
    return true;
}

fn pose(point: float3, normal: float3, p: const Plan&, r: rng&) -> Transform {
    let up = v(0,1,0);
    let axis = cross(up,normal);
    let align = spin(mesh_unit(axis,v(1,0,0)),trig::atan2(length(axis),normal.y));
    let phi = rand_f32(r)*6.2831853;
    let lean = spin(v(trig::cos(phi),0,trig::sin(phi)),rand_f32(r)*p.tilt*RAD);
    let yaw = spin(up,lerp(p.min_spin,p.max_spin,rand_f32(r))*RAD);
    let scale = lerp(p.min_scale,p.max_scale,rand_f32(r));
    return Transform { point,normalize(mul(align,mul(lean,yaw))),float3_1*scale };
}

// Append instances of already registered prototypes. The input surface is
// independent of the scene so it may be an invisible placement proxy.
fn place(s: Scene&, surface: const Mesh&, transform: Transform, choices: const Prototype[:],
         p: Plan, mask: const f32[:] = []) -> Report,const u8[:] {
    var report = Report { first_instance: s.instances.len };
    if !valid(p) { return report,"invalid scatter plan"; }
    var weights: f64 = 0;
    for proto in choices {
        if proto.mesh < 0 || proto.mesh >= s.meshes.len || proto.material < 0 ||
           proto.material >= s.materials.len || !(proto.weight >= 0 && is_finite(proto.weight)) {
            return report,"invalid scatter prototype";
        }
        weights += proto.weight;
    }
    if weights == 0 { return report,"expected a positive scatter prototype weight"; }
    var pts: float3[>..] = [];
    var faces: Face[>..] = [];
    let area,err = distribution(pts,faces,surface,transform,p,mask);
    if err != "" { return report,err; }
    report.weighted_area = area;
    if area == 0 || p.count == 0 { return report,""; }
    var used = dictionary<i32,bool> {};
    var heads = dictionary<Cell,i64> {};
    var links: i64[>..] = [];
    // Attempt IDs own the random streams. Resolve conflicts in ID order.
    for id in p.max_attempts {
        if report.placed == p.count { break; }
        report.attempts += 1;
        var r = rng { hash_combine(::hash(p.seed),::hash(id)) };
        let face = choose(faces,rand_f32(r)*area);
        let f = face.index;
        let uvw = groom::barycentric(r,face.weight);
        // Interpolate offsets, then round the final point once. Otherwise
        // a translated level tile can acquire a different height per root.
        let a = precise(pts[f.x]);
        let point = point3(a + (precise(pts[f.y])-a)*uvw.y + (precise(pts[f.z])-a)*uvw.z);
        if p.spacing > 0 {
            let key = cell(point,p.spacing);
            if !available(heads,links,s.instances[report.first_instance..],key,point,p.spacing) {
                report.rejected_spacing += 1;
                continue;
            }
            let head .= heads.get_or_insert(key,-1);
            links.push(head);
            head = report.placed;
        }
        var pick = rand_f32(r)*weights;
        var selected = 0;
        for proto,i in choices {
            if pick < proto.weight { selected = i; break; }
            pick -= proto.weight;
        }
        let proto = choices[selected];
        if used.insert(proto.mesh,true) {
            report.unique_meshes += 1;
            report.unique_triangles += s.meshes[proto.mesh].face_count;
        }
        instance(s,proto.mesh,pose(point,face.normal,p,r),proto.material);
        report.placed += 1;
    }
    return report,"";
}
