// One indexed rounded box, a floor and a point light. Move the camera,
// then edit the material and texture while the host retains its buffers.
import shot from "../src";

fn draw(s: Scene&, f: Frame) {
    let pose = f.number;
    let edited = pose >= 4 && pose <= 11;
    let changed = pose >= 5 && pose <= 11;
    var ink: float3[>..] = [];
    for y in 16 {
        for x in 16 {
            let stripe = (x+y/4)%8 < 3;
            let a = if changed { v(0.10,0.94,0.48) } else { v(1.0,0.36,0.06) };
            let b = if changed { v(0.42,0.08,0.56) } else { v(0.02,0.17,0.36) };
            ink.push(if ((x/4+y/4)%2 == 0) != stripe { a } else { b });
        }
    }
    let paint,err = texture_linear(s,16,16,ink);
    assert(err == "");
    let finish,issue = texture_linear(s,2,2,[v(0,0.48,1),v(0,1,0.7),v(0,0.9,1),v(0,0.6,0.8)]);
    assert(issue == "");
    var tile = Mesh {};
    rounded_box(tile,v(1.8,1.52,0.58),0.14,5);
    for uv,i in tile.uvs {
        tile.uvs1.push(float2 { 1-uv.y,uv.x });
        assert(paint_vertex(tile,i,float4 { 0.6+0.35*uv.x,0.9,0.7+0.3*uv.y,1 }));
    }
    let surface = Material {
        albedo: if edited { v(0.48,0.96,0.98) } else { float3_1 },
        roughness: if edited { 0.73 } else { 0.47 }, metallic: if edited { 0.5 } else { 0.05 },
        emission: v(0.03,0.012,0.015),clearcoat: 0.17,coat_roughness: 0.32,texture: paint,
        uv_scale: float2 { 1.15,0.92 },uv_offset: float2 { 0.03,-0.05 },uv_rotation: 0.15,
        metallic_roughness_texture: finish,emission_texture: paint,uv_sets: UVSets { base_color: 1 },
    };
    instance(s,add_mesh(s,tile),Transform { translation: v(0,if pose == 15 { 1.18 } else { 0.76 },0),rotation: spin(v(0,1,0),-0.18) },surface);
    var floor = Mesh {};
    plane(floor,8,7);
    instance(s,add_mesh(s,floor),Transform {},Material {
        albedo: v(0.17,0.19,0.25),roughness: 0.62,emission: v(0.009,0.015,0.024)
    });
    let moving = if pose < 3 { pose } else if pose <= 5 { 3 } else if pose <= 11 { 8-pose } else { 0 };
    s.camera = orbit(v(0,0.78,0),4.3,0.11+0.14*moving,0.88,33);
    if pose == 14 { s.camera.ortho_height = 2.8; }
    point_light(s,if pose == 15 { v(-1,0.25,3) } else { v(-1.5,4.0,3.8) },v(102,96,88));
    if pose == 12 { point_light(s,v(2,2,-2),rgb(16)); }
    s.environment = v(0.021,0.032,0.059);
}

fn check() {
    var s = Scene {};
    draw(s,Frame { 0,0,24,16,[] });
    let cfg = Render { width: 128,height: 96,spp: 1,bounces: 1 };
    assert(validate(s) == "");
    assert(gpu_preview::compatible(s,cfg) == "");
    let paint = s.textures[0];
    s.textures[0] = Texture.Image { 0,16,16,false,TextureSampler { mag:AUTO_FILTER,minify:AUTO_FILTER } };
    assert(gpu_preview::compatible(s,cfg) == "");
    s.textures[0] = Texture.Image { 0,16,16,false,TextureSampler { mag:9728,minify:AUTO_FILTER } };
    assert(gpu_preview::compatible(s,cfg) == "custom texture samplers use CPU");
    s.textures[0] = paint;
    assert(decal::place(s,decal::Projector { receiver:0 }) == "");
    assert(gpu_preview::compatible(s,cfg) == "projected decals use CPU");
    assert(decal::remove(s,0,0));
    var other = cfg;
    other.pass = Pass.Depth;
    assert(gpu_preview::compatible(s,other) == "");
    other.pass = Pass.Albedo;
    assert(gpu_preview::compatible(s,other) != "");
    other = cfg;
    other.spp = 4;
    assert(gpu_preview::compatible(s,other) != "");
    other = cfg;
    other.transparent = true;
    assert(gpu_preview::compatible(s,other) != "");
    other = cfg;
    other.filter_gloss = true;
    assert(gpu_preview::compatible(s,other) != "");
    s.lights[0].beam = cutscene::Beam { v(0,0,-1),0,0.1,0.2 };
    assert(gpu_preview::compatible(s,cfg) != "");
    s.lights[0].beam = cutscene::Beam { range:0.5 };
    assert(gpu_preview::compatible(s,cfg) != "");
    s.lights[0].beam = cutscene::Beam {};
    assert(gpu_preview::compatible(s,cfg) == "");
    var records: float4[>..] = [];
    var pixels: float3[>..] = [];
    gpu_preview::pack_maps(s,records,pixels);
    assert(records.len == 16 && pixels.len == 260);
    assert(records[5] == (float4 { 0,16,16,1 }) && records[7] == (float4 { 256,2,2,0 }));
    let m = s.materials[0];
    s.materials[0].alpha_mask = true;
    assert(gpu_preview::compatible(s,cfg) != "");
    s.materials[0] = m;
    s.materials[0].anisotropy = 0.5;
    assert(gpu_preview::compatible(s,cfg) != "");
    s.materials[0] = m;
    s.materials[0].normal_texture = 0;
    assert(gpu_preview::compatible(s,cfg) != "");
    s.materials[0] = m;
    s.materials[0].projection.space = triplanar::Space.Object;
    assert(gpu_preview::compatible(s,cfg) != "");
    s.materials[0] = m;
    s.materials[0].subsurface = 0.5;
    s.materials[0].subsurface_radius = rgb(0.1);
    assert(gpu_preview::compatible(s,cfg) != "");
    s.materials[0] = m;
    s.materials[0].rough_transmission = true;
    s.materials[0].transmission = 0.5;
    assert(gpu_preview::compatible(s,cfg) != "");
    s.materials[0] = m;
    point_light(s,v(1,1,1),float3_1);
    assert(gpu_preview::compatible(s,cfg) != "");
    print("preview capability and packing checks passed");
}

fn main() {
    if args().len == 1 { check(); return; }
    film(Film { title: "Glazed tile",frames: 16,fps: 24 },draw);
}
