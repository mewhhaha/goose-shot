// Thin Wasm32 adapter. The native library owns the raster and topology.
import trace from "../src";

extern fn pixel(i: i32) -> i32;
extern fn allocate(vertices: i32, faces: i32);
extern fn vertex(i: i32, x: f32, y: f32, z: f32, nx: f32, ny: f32, nz: f32);
extern fn triangle(i: i32, a: i32, b: i32, c: i32);

export fn inflate(width: i32, height: i32, height_m: f32, depth: f32, resolution: i32) -> i32 {
    if !trace::valid_size(width,height) { return -1; }
    var mask: u8[>..] = [];
    let w: i64 = width;
    for i in (w*height) {
        let v = pixel(i as i32);
        if v != 0 && v != 1 { return -2; }
        mask.push(v as u8);
    }
    var m = Mesh {};
    let error = trace::inflate(m,mask[..],w,height,height_m,depth,resolution);
    if error == "empty silhouette" { return -3; }
    if error != "" { return -1; }
    allocate(m.positions.len as i32,m.faces.len as i32);
    for p,i in m.positions {
        let n = m.normals[i];
        vertex(i as i32,p.x,p.y,p.z,n.x,n.y,n.z);
    }
    for f,i in m.faces { triangle(i as i32,f.x,f.y,f.z); }
    0
}

fn main() {}
