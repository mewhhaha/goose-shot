import binary;
import os;

fn get_word(b: const u8[:], at: i64) -> f32 {
    binary::f32_of_bits(binary::u32le(b, at))
}

fn fixture(scene: Scene&, filename: const u8[:], lambert: bool) {
    var bytes: u8[>..] = [];
    if !read_file(filename, bytes) { abort("unreadable fixture"); }
    assert(bytes.len >= 8);
    let nv: i64 = binary::u32le(bytes, 0);
    let ni: i64 = binary::u32le(bytes, 4);
    assert(nv > 0 && ni > 0 && ni % 3 == 0 && bytes.len == 8 + nv * 32 + ni * 4);
    var m = Mesh {};
    for i in nv {
        let j = 8 + i * 32;
        m.positions.push(v(get_word(bytes, j), get_word(bytes, j+4), get_word(bytes, j+8)));
        m.normals.push(v(get_word(bytes, j+12), get_word(bytes, j+16), get_word(bytes, j+20)));
        m.uvs.push(float2 { get_word(bytes, j+24), get_word(bytes, j+28) });
    }
    for i in ni / 3 {
        let j = 8 + nv * 32 + i * 12;
        m.faces.push(int3 { binary::u32le(bytes, j) as i32, binary::u32le(bytes, j+4) as i32,
                            binary::u32le(bytes, j+8) as i32 });
    }
    let id = add_mesh(scene, m);
    instance(scene, id, Transform {}, Material { albedo: v(0.219, 0.415, 0.36),
             roughness: 0.55, ior: if lambert { 1.0 } else { 1.5 } });
    scene.camera = Camera { eye: v(2,3,7), aim: v(0,0.9,0), fov: 30.0, focus: 7.0 };
    scene.environment = float3_0;
    point_light(scene, v(-3.0,5,4), v(100,90,80));
}
