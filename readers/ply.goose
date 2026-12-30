// Minimal external project reader for the exact ASCII PLY layout below.
// Only XYZ vertices and triangular faces. Reject additional properties.
namespace ply;
import shot from "../src";

let readers = [importer::Reader {
    name: "ascii-ply", suffixes: [".ply"], features: ["positions","triangles","smooth-normals"],
    options: ["units","color-file"]
}];

fn line(bytes: const u8[:], at: i64&, log: importer::Result&) -> const u8[:] {
    loop {
        log.line += 1;
        let start = at;
        while at < bytes.len && bytes[at] != '\n' { at++; }
        let row = trim(bytes[start..at]);
        if at < bytes.len { at++; }
        if !starts_with(row,"comment ") { return row; }
    }
}

fn count(row: const u8[:], kind: const u8[:]) -> i64 {
    var at = 0;
    if asset::token(row,at) != "element" || asset::token(row,at) != kind { return -1; }
    let n,ok = parse_int(asset::token(row,at));
    if !ok || n <= 0 || n > 10000000 || at != row.len { return -1; }
    n
}

fn triple(row: const u8[:]) -> float3, bool {
    var at = 0;
    let x,a = parse_flt(asset::token(row,at));
    let y,b = parse_flt(asset::token(row,at));
    let z,c = parse_flt(asset::token(row,at));
    if !a || !b || !c || at != row.len || !asset::fits_float(x) || !asset::fits_float(y) || !asset::fits_float(z) {
        return float3_0,false;
    }
    return v(x as f32,y as f32,z as f32),true;
}

fn read(model: Scene&, file: const importer::File&, log: importer::Result&) -> const u8[:] {
    let units = importer::option(file,"units","m");
    if units != "m" && units != "cm" { return "expected units=m or units=cm"; }
    let data = file.bytes;
    var at = 0;
    if line(data,at,log) != "ply" || line(data,at,log) != "format ascii 1.0" {
        return "expected ASCII PLY 1.0";
    }
    let vertices = count(line(data,at,log),"vertex");
    if vertices < 3 { return "invalid PLY vertex count"; }
    for column in ["property float x","property float y","property float z"] {
        if line(data,at,log) != column { return "expected float x, y and z"; }
    }
    let faces = count(line(data,at,log),"face");
    if faces < 1 { return "invalid PLY face count"; }
    if line(data,at,log) != "property list uchar int vertex_indices" || line(data,at,log) != "end_header" {
        return "expected only vertex_indices";
    }
    var mesh = Mesh {};
    for i in vertices {
        let p,ok = triple(line(data,at,log));
        if !ok { return "invalid PLY position"; }
        mesh_vertex(mesh,if units == "cm" { p*0.01 } else { p },float3_0,float2_0);
    }
    for i in faces {
        let row = line(data,at,log);
        var j = 0;
        if asset::token(row,j) != "3" { return "only triangular faces are supported"; }
        var indices: i64[3] = [0;3];
        for &idx in indices {
            let n,ok = parse_int(asset::token(row,j));
            if !ok || n < 0 || n >= vertices { return "face index outside vertex list"; }
            idx = n;
        }
        if j != row.len { return "unexpected data after triangle"; }
        let a = mesh.positions[indices[0]];
        let b = mesh.positions[indices[1]];
        let c = mesh.positions[indices[2]];
        let area = length_sq(cross(b-a,c-a));
        if !is_finite(area) || !(area > 0) { return "degenerate triangle"; }
        mesh_face(mesh,indices[0],indices[1],indices[2]);
    }
    if trim(data[at..]).len > 0 { log.line++; return "unexpected PLY records"; }
    log.line = 0;
    var color = v(0.08,0.6,0.48);
    let paint = importer::option(file,"color-file");
    if paint.len > 0 && !file.geometry_only {
        var bytes: u8[>..] = [];
        if !read_file(paint,bytes) { return "cannot read color-file"; }
        importer::dependency(log,paint,bytes[..]);
        let rgb,ok = triple(trim(bytes));
        if !ok || !nonnegative(rgb) || !nonnegative(float3_1-rgb) { return "expected three linear color values in [0,1]"; }
        color = rgb;
    }
    let id = add_mesh(model,mesh);
    asset::generate_normals(model,model.meshes[id]);
    instance(model,id,Transform {},Material { albedo:color,roughness:0.72 });
    ""
}
