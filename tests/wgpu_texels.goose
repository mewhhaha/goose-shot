// Three 2048-square RGB maps use 144 MiB as float3. Their decoded
// channel values can be represented exactly by a small lookup table.
import shot from "../src";
import binary;

fn make_maps(s: Scene&) {
    let n = 2048*2048;
    for c in [v(0.032,0.12,0.21),v(0.5,0.5,1),v(0,0.32,0.18)] {
        let start = s.texels.len;
        s.textures.push(Texture.Image { start,2048,2048,false });
        s.texels.resize(start+n,c);
    }
    for y in 2048 {
        for x in 2048 {
            let i = y*2048+x;
            let u = (x+y/4)%256;
            let v0 = (y+x/4)%256;
            let seam = u < 9 || v0 < 9;
            if seam { s.texels[i] = v(0.82,0.52,0.18); }
            else if (x/256+y/256)%2 == 0 { s.texels[i] = v(0.03,0.43,0.46); }
            if u < 5 { s.texels[n+i] = v(0.68,0.5,0.96); }
            if seam { s.texels[2*n+i] = v(0,0.19,0.84); }
        }
    }
}

fn large_maps() {
    var s = Scene {};
    make_maps(s);
    assert(validate_textures(s) == "");
    let cfg = Render { width:80,height:56,spp:1,bounces:1 };
    let area = Window { 0,0,80,56 };
    assert(gpu_preview::wgpu_limits(s,cfg,area) == "");
    var maps: float4[>..] = [];
    var pixels: float3[>..] = [];
    assert(gpu_preview::wgpu_maps(s,maps,pixels));
    let n = 2048*2048;
    let packed = 256+(n+2)/3;
    assert(maps.len == 12 && pixels.len == packed+2*n);
    assert(maps[0].w == 2 && maps[4].w == 0 && maps[8].w == 0);
    assert(maps[4].x == packed && maps[8].x == packed+n);
    // Lossless or decline. No room for all three after the 257th value.
    for j in 3 {
        for i in 257 { s.texels[j*n+i] = rgb(i/257.0); }
    }
    maps.clear();
    pixels.clear();
    assert(!gpu_preview::wgpu_maps(s,maps,pixels));
    assert(pixels.len*12 <= 134217728);
    for i in 6 { s.textures.push(Texture.Image { 0,2048,2048,false }); }
    assert(gpu_preview::wgpu_limits(s,cfg,area) == "WebGPU texels exceed 128 MiB");
}

fn exact_codes() {
    // Both signs of zero and adjacent f32 values get separate entries.
    // Index 255 in all three lanes exercises the largest possible code.
    var input: float3[>..] = [];
    for i in 256 {
        var bits = 0x3f800000 + (i as u32);
        if i == 0 { bits = 0; }
        if i == 1 { bits = 0x80000000; }
        input.push(rgb(binary::f32_of_bits(bits)));
    }
    var out: float3[>..] = [];
    assert(gpu_preview::palette_image(input,256,out));
    for p,i in input { assert(binary::bits_of_f32(out[i].x) == binary::bits_of_f32(p.x)); }
    assert(out[256+255/3].x == 16777215);
}

fn check_planes(n: i64) {
    var s = Scene {};
    var rgba: u8[>..] = [];
    for i in n {
        for x in [i,i*3,255-(i%256),i*5] { rgba.push((x%256) as u8); }
    }
    let id,err = texture_rgba(s,n,1,rgba,true);
    assert(id == 0 && err == "" && s.texels.len == n*2);
    var out: float3[>..] = [v(9,8,7)];
    assert(gpu_preview::palette_image(s.texels,n,out));
    let stride = 256+(n+2)/3;
    assert(out.len == 1+2*stride && out[0] == v(9,8,7));
    for plane in 2 {
        let start = 1+plane*stride;
        for i in n {
            let word = out[start+256+i/3];
            let j = (if i%3 == 0 { word.x } else if i%3 == 1 { word.y } else { word.z }) as u32;
            let color = v(out[start+(j&255)].x,out[start+((j>>8)&255)].x,out[start+(j>>16)].x);
            let ref = s.texels[plane*n+i];
            assert(binary::bits_of_f32(color.x) == binary::bits_of_f32(ref.x));
            assert(binary::bits_of_f32(color.y) == binary::bits_of_f32(ref.y));
            assert(binary::bits_of_f32(color.z) == binary::bits_of_f32(ref.z));
        }
    }
    // A wide alpha plane must also roll back a successful RGB plane.
    for i in 257 { s.texels[n+i] = rgb(i/257.0); }
    let old = out.len;
    assert(!gpu_preview::palette_image(s.texels,n,out));
    assert(out.len == old && out[0] == v(9,8,7));
}

fn draw(s: Scene&, f: Frame) {
    make_maps(s);
    var tile = Mesh {};
    rounded_box(tile,v(1.95,1.56,0.65),0.17,8);
    instance(s,add_mesh(s,tile),Transform { translation:v(0,0.8,0),rotation:spin(v(0,1,0),-0.18) },
             Material { albedo:float3_1,texture:0,normal_texture:1,metallic_roughness_texture:2,
                        metallic:1,roughness:1,clearcoat:0.23 });
    var ground = Mesh {};
    plane(ground,8,7);
    instance(s,add_mesh(s,ground),Transform {},Material { albedo:v(0.12,0.15,0.20),roughness:0.6 });
    point_light(s,v(-1.6,4,3.8),v(115,106,94));
    s.camera = orbit(v(0,0.80,0),4.3,0.34+0.12*f.number,0.45,33);
    s.environment = v(0.12,0.15,0.21);
}

fn main() {
    if args().len == 1 {
        exact_codes();
        for n in [1023,1024,1025] { check_planes(n); }
        large_maps();
        print("WebGPU lossless RGB, alpha, compact upload and fallback passed");
        return;
    }
    film(Film { title:"Inlaid tile",frames:2,fps:24 },draw);
}
