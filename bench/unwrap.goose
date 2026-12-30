import shot from "../src";

fn model(s: Scene&, curved: bool) {
    var m = Mesh {};
    let radius: f32 = 0.44;
    var seams: unwrap::Seam[>..] = [];
    if curved {
        cylinder(m,radius,1,24,true);
        seams.push(unwrap::Seam { 0,25 });
    } else { box(m,float3_1); }
    var out = unwrap::Layout {};
    let cfg = unwrap::Settings { width:128,height:128,density: if curved { 43 } else { 36 },gutter:4 };
    assert(unwrap::pack(m,out,cfg,seams) == "");
    let wood = Pattern { kind: PatternKind.Wood,seed: 31,a: v(0.06,0.013,0.005),b: v(0.82,0.425,0.15),
                         scale: v(0.88,1,0.88),offset: v(-0.2,0.17,0.44) };
    let id = pattern_texture(s,wood);
    let xf = Transform { v(if curved { 0.79 } else { -0.56 },0,0),spin(v(0,1,0),0.56),float3_1 };
    instance(s,add_mesh(s,m),xf,Material { albedo: float3_1,texture: id,uv_sets: UVSets { base_color: 1 } });
    let _,err = bake_texture(s,s.instances.len-1,128,128,2);
    assert(err == "");
}

// Hide padding in the two swatches so the four-pixel gutters stay visible.
// The render samples the actual GLB including both rings of edge dilation.
fn coverage(s: const Scene&, mask: u8[>..]&) {
    for item in s.instances {
        let mesh = s.meshes[item.mesh];
        var corners: BakeCorner[>..] = [];
        assert(atlas::corners(s,mesh,item.transform,128,128,corners,1) == "");
        let start = mask.len;
        mask.resize(start+128*128,0);
        let source = BakeSource { Pattern { PatternKind.Checker },true,float2_1,float2_0,1,0 };
        var pixels: float3[>..] = [];
        pixels.resize(128*128,float3_0);
        for f in s.faces[mesh.first_face..mesh.first_face+mesh.face_count] {
            let b = mesh.first_vertex;
            atlas::triangle(source,128,128,corners[f.x-b],corners[f.y-b],corners[f.z-b],pixels,mask[start..]);
        }
    }
}

fn main() {
    var original = Scene {};
    model(original,false);
    model(original,true);
    let path = "build/wood.glb";
    var s = Scene {};
    assert(save_scene(original,path) == "" && load_scene(s,path) == "");
    var mask: u8[>..] = [];
    coverage(s,mask);
    var floor = Mesh {};
    plane(floor,160,160);
    instance(s,add_mesh(s,floor),at(v(0,-0.5,0)),Material { albedo: v(0.135,0.202,0.23),roughness: 0.79 });
    let target = v(0,0,0);
    s.camera = Camera { eye: v(0,3.8,7.2),aim: target,ortho_height: 1.82 };
    s.environment = v(0.36,0.39,0.42);
    area_light(s,v(-3,4.5,4),target,v(0,1,0),2.2,2.8,v(104,95,85));
    area_light(s,v(3.2,4.9,-1.7),target,v(0,1,0),2.2,2.5,v(51,72,97));
    area_light(s,v(3.1,2.8,3),target,v(0,1,0),3,3,v(31,35,39));
    area_light(s,v(0,0.64,4.7),v(0,-0.2,0),v(0,1,0),5,2,v(39,44,55));
    var cfg = Render { width: 420,height: 256,spp: 32,bounces: 1,jobs: 2 };
    var color: float3[>..] = [];
    render(s,cfg,color);
    var plate: float3[>..] = [];
    for y in 256 {
        for i in 2 {
            let item = s.instances[i];
            let texture = s.materials[item.material].texture;
            for x in 256 {
                let uv = float2 { (x/2+0.5)/128,(y/2+0.5)/128 };
                let color = texture::sample(s,texture,uv,float3_0);
                plate.push(if mask[128*128*i+128*(y/2)+x/2] == 1 { color } else { v(0.012,0.023,0.034) });
            }
            if i == 0 { plate.append(color[420*y..420*(y+1)]); }
        }
    }
    cfg.width = 932;
    assert(save_frame("build/unwrap.png",cfg,Grade { denoise: 0.24 },plate) == "");
}
