// Indexed source streams for format readers. Convert axes and winding
// once, retain polygons and defer attribute splits to the render mesh.
namespace convert;
import .cage;
import mat;

enum Axis { X,Y,Z }

struct Space {
    up: Axis = Axis.Y, left_handed: bool = false, clockwise: bool = false,
    meters_per_unit: f32 = 1,
    v_up: bool = false,
    linear: float3x3 = float3x3_identity, // after source-to-Goose conversion
    translation: float3 = float3_0,       // in metres
}

struct Vector { value: float3, record: i64 }
struct Coord { value: float2, record: i64 }
struct Tint { value: float4, record: i64 }
struct Corner { point: i64, uv: i64 = -1, normal: i64 = -1, uv1: i64 = -1, color: i64 = -1 }
struct Polygon { first: i64, count: i64, slot: i64, record: i64 }

root struct Builder {
    source: u8[>..] = [], space: Space = Space {}, materials: i64 = 1,
    points: Vector[>..] = [], normals: Vector[>..] = [], coords: Coord[>..] = [],
    colors: Tint[>..] = [],
    corners: Corner[>..] = [], polygons: Polygon[>..] = [],
    error: u8[>..] = [],
}

fn begin(b: Builder&, source: const u8[:], space: Space = Space {}, materials: i64 = 1) {
    b.error.clear();
    b.points.clear();
    b.normals.clear();
    b.coords.clear();
    b.colors.clear();
    b.corners.clear();
    b.polygons.clear();
    b.source.clear();
    b.source.append(source);
    b.space = space;
    b.materials = materials;
}

fn point(b: Builder&, p: float3, record: i64) -> i64 {
    b.points.push(Vector { p,record });
    b.points.len-1
}

fn normal(b: Builder&, n: float3, record: i64) -> i64 {
    b.normals.push(Vector { n,record });
    b.normals.len-1
}

fn uv(b: Builder&, value: float2, record: i64) -> i64 {
    b.coords.push(Coord { value,record });
    b.coords.len-1
}

fn color(b: Builder&, value: float4, record: i64) -> i64 {
    b.colors.push(Tint { value,record });
    b.colors.len-1
}

fn polygon(b: Builder&, corners: const Corner[:], record: i64, material: i64 = 0) -> i64 {
    b.polygons.push(Polygon { b.corners.len,corners.len,material,record });
    b.corners.append(corners);
    b.polygons.len-1
}

fn problem(b: Builder&, record: i64, attribute: const u8[:], message: const u8[:]) -> bool {
    format(b.error,b.source," record ",record," [",attribute,"] ",message);
    false
}

fn wide(p: float3) -> double3 { double3 { p.x,p.y,p.z } }

fn basis(space: const Space&) -> double3x3 {
    let x = double3 { 1,0,0 };
    let y = double3 { 0,1,0 };
    let z = double3 { 0,0,if space.left_handed { -1 } else { 1 } };
    let axes: double3x3 = match space.up {
        X => [y,-x,z],
        Y => [x,y,z],
        Z => [x,-z,y],
    };
    let linear: double3x3 = [wide(space.linear[0]),wide(space.linear[1]),wide(space.linear[2])];
    mul(linear,axes)
}

fn coord(b: const Builder&, index: i64) -> float2 {
    if index < 0 { return float2_0; }
    let p = b.coords[index].value;
    if b.space.v_up { float2 { p.x,1-p.y } } else { p }
}

fn assemble(b: Builder&, model: cage::Model&) -> bool {
    let space = b.space;
    for column in space.linear {
        if !mesh_finite(column) { return problem(b,0,"basis","non-finite transform"); }
    }
    let transform = basis(space);
    let det = determinant(transform);
    if det == 0.0 || !mesh_finite(space.translation) { return problem(b,0,"basis","singular or invalid transform"); }
    if !mesh_positive(space.meters_per_unit) { return problem(b,0,"units","expected positive metres per unit"); }
    let flip = (det < 0.0) != space.clockwise;
    let unit: f64 = space.meters_per_unit;
    let shift = wide(space.translation);
    for p in b.points {
        let q = mul(transform,wide(p.value))*unit+shift;
        if !asset::fits_float(q.x) || !asset::fits_float(q.y) || !asset::fits_float(q.z) {
            return problem(b,p.record,"position","non-finite or out of range");
        }
        cage::point(model,v(q.x as f32,q.y as f32,q.z as f32));
    }
    var normals: float3[>..] = [];
    let normal_matrix = transpose(inverse(transform));
    for n in b.normals {
        if !mesh_finite(n.value) || n.value == float3_0 {
            return problem(b,n.record,"normal","expected a finite nonzero vector");
        }
        let q = mul(normal_matrix,wide(n.value));
        let scale = max(abs(q.x),max(abs(q.y),abs(q.z)));
        if !(scale > 0) { return problem(b,n.record,"normal","collapsed under transform"); }
        normals.push(asset::obj_unit(q/scale));
    }
    for p in b.coords {
        if !texture::finite2(p.value) { return problem(b,p.record,"UV","non-finite coordinate"); }
    }
    for c in b.colors {
        if !valid_color(c.value) { return problem(b,c.record,"color","expected linear RGBA in [0,1]"); }
    }
    var face: cage::Corner[>..] = [];
    for f in b.polygons {
        if f.count < 3 || !asset::check_range(f.first,f.count,b.corners.len) {
            return problem(b,f.record,"polygon","expected at least three corners");
        }
        if f.slot < 0 || f.slot >= b.materials { return problem(b,f.record,"material","index out of range"); }
        face.clear();
        for j in f.count {
            // Retain corner zero at the same anchor when reversing a ring.
            let k = if flip && j > 0 { f.count-j } else { j };
            let c = b.corners[f.first+k];
            if c.point < 0 || c.point >= model.points.len { return problem(b,f.record,"position","index out of range"); }
            if c.uv < -1 || c.uv >= b.coords.len { return problem(b,f.record,"UV","index out of range"); }
            if c.uv1 < -1 || c.uv1 >= b.coords.len { return problem(b,f.record,"UV1","index out of range"); }
            if c.normal < -1 || c.normal >= normals.len { return problem(b,f.record,"normal","index out of range"); }
            let n = if c.normal >= 0 { normals[c.normal] } else { float3_0 };
            if c.uv1 >= 0 { model.has_uv1 = true; }
            if c.color < -1 || c.color >= b.colors.len { return problem(b,f.record,"color","index out of range"); }
            if c.color >= 0 { model.has_colors = true; }
            let tint = if c.color >= 0 { b.colors[c.color].value } else { float4_1 };
            face.push(cage::Corner { c.point,coord(b,c.uv),n,coord(b,c.uv1),tint });
        }
        cage::face(model,face,f.slot);
    }
    let issue = cage::seal(model);
    if issue.len != 0 {
        // A polygon failure stops before its area is stored. The final
        // fan check can instead identify a point on any earlier polygon.
        if model.areas.len < b.polygons.len {
            return problem(b,b.polygons[model.areas.len].record,"topology",issue);
        }
        let id = cage::disconnected_vertex(model);
        let record = if id < 0 { 0 } else { b.points[id].record };
        return problem(b,record,"topology",issue);
    }
    true
}

// Commit the editable cage, indexed mesh and correspondence tables together.
fn build(b: Builder&, edit: cage::Model&, mesh: Mesh&, mapping: cage::RenderMap&, flat: bool = false) -> bool {
    b.error.clear();
    var next = cage::Model {};
    if !assemble(b,next) { return false; }
    var render = Mesh {};
    var map = cage::RenderMap {};
    let issue = cage::triangulate(render,map,next,flat);
    if issue.len != 0 { return problem(b,0,"triangulation",issue); }
    let range = asset::whole_mesh(render);
    let checked = asset::check_mesh(render,range);
    if checked.len > 0 { return problem(b,0,"render mesh",checked); }
    for f,i in render.faces {
        let a = wide(render.positions[f.x]);
        let ab = wide(render.positions[f.y])-a;
        let ac = wide(render.positions[f.z])-a;
        if cross(ab,ac) == double3_0 {
            return problem(b,b.polygons[map.faces[i]].record,"triangle","zero area after conversion");
        }
    }
    cage::copy(edit,next);
    asset::copy_part(mesh,render,range);
    mapping.vertices.clear();
    mapping.faces.clear();
    mapping.materials.clear();
    mapping.vertices.append(map.vertices);
    mapping.faces.append(map.faces);
    mapping.materials.append(map.materials);
    true
}
