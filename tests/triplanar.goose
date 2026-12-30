import shot from "../src";

fn solid(s: Scene&, color: float3) -> i32 {
    let i,e = texture_linear(s,1,1,[color]);
    assert(e == "");
    i
}

fn point(pos: float3, n: float3) -> SamplePoint {
    SamplePoint { pos,n,float2_0,n,true,float2_0,float4_1,false,0 }
}

fn read_sample(s: const Scene&, m: const Material&, pt: SamplePoint) -> Pigment {
    sample_material(s,m,pt)
}

fn compare(a: float3, b: float3) { assert(distance(a,b) < 0.00001); }

fn mappings() {
    var s = Scene {};
    let x = v(1,0,0);
    let y = v(0,1,0);
    let z = v(0,0,1);
    let a = triplanar::Mapping { space:triplanar::Space.Object,sharpness:2,
        x_color:solid(s,x),y_color:solid(s,y),z_color:solid(s,z) };
    let flat = solid(s,v(0.5,0.5,1));
    var m = Material { albedo:float3_1,normal_texture:flat,projection:a };
    let p = v(0.13,0.61,0.76);
    var mesh = Mesh {};
    var info = rock::Info {};
    assert(rock::build(mesh,info,rock::Profile { levels:2 }) == "");
    mesh.uvs.clear();
    instance(s,add_mesh(s,mesh),Transform {},m);
    assert(validate(s) == "");
    for axis in [x,y,z] {
        for n in [axis,-axis] {
            compare(read_sample(s,m,point(p,n)).albedo,axis);
            compare(triplanar::normal(s,m,0,p,n),n);
        }
    }
    let slope = normalize(v(-2,1,-1));
    compare(read_sample(s,m,point(p,slope)).albedo,v(4,1,1)/6);
    compare(triplanar::normal(s,m,0,p,slope),slope);
    let c = read_sample(s,m,point(p,normalize(v(1,0.999,0)))).albedo;
    let d = read_sample(s,m,point(p,normalize(v(1,1.001,0)))).albedo;
    assert(distance(c,d) < 0.002 && c.x > d.x);
    m.normal_texture = solid(s,v(1,0.5,1));
    for n,i in [x,-x,y,-y,z,-z] {
        let t = [-z,z,x,-x,x,-x][i];
        compare(triplanar::normal(s,m,0,p,n),normalize(n+t));
    }
    var colors: float3[>..] = [];
    var normals: float3[>..] = [];
    s.camera = Camera { eye:v(2,1.5,3),aim:float3_0,fov:33 };
    render(s,Render { width:80,height:60,spp:1,pass:Pass.Albedo },colors);
    render(s,Render { width:80,height:60,spp:1,pass:Pass.Normal },normals);
    var checks = 0;
    for color,i in colors {
        if color == float3_0 { continue; }
        let n = normals[i]*2-float3_1;
        compare(color,n*n);
        checks++;
    }
    print("verified smooth three-axis rock colors on ",checks," pixels");
    assert(checks > 500);
    assert(save_scene(s,"build/live-projection.glb") != "");
    let keep = s.materials.len;
    assert(triplanar::bake(s,0,64,64) != "" && keep == s.materials.len);
    s.materials[0].projection.sharpness = 0;
    assert(validate(s) != "");
    var layout = unwrap::Layout {};
    assert(unwrap::pack(mesh,layout,unwrap::Settings { width:32,height:32,density:500,target:0 }) != "");
    assert(mesh.uvs.len == 0);
    assert(unwrap::pack(mesh,layout,unwrap::Settings { width:512,height:512,density:52,angle:7,target:0 }) == "");
    assert(mesh.uvs.len == mesh.positions.len);
}

fn moving() {
    var s = Scene {};
    var quad = Mesh {};
    panel(quad);
    let ramp,e = texture_linear(s,2,1,[v(0.1,0.2,0.3),v(0.4,0.8,0.9)]);
    assert(e == "");
    var m = Material { albedo:float3_1,roughness:1,metallic:1,
        texture:ramp,metallic_roughness_texture:ramp,occlusion_texture:ramp,
        projection:triplanar::Mapping { space:triplanar::Space.Object,tiles:2 } };
    instance(s,add_mesh(s,quad),Transform {},m);
    let z = v(0,0,1);
    let p = v(0.125,0,0);
    let old = read_sample(s,m,point(p,z));
    compare(old.albedo,v(0.1,0.2,0.3));
    let offset = v(0.25,0,0);
    s.instances[0].transform = at(offset);
    compare(read_sample(s,m,point(p+offset,z)).albedo,old.albedo);
    m.projection.space = triplanar::Space.World;
    let shifted = read_sample(s,m,point(p+offset,z));
    compare(shifted.albedo,v(0.4,0.8,0.9));
    compare(v(shifted.occlusion,shifted.roughness,shifted.metallic),shifted.albedo);
    compare(read_sample(s,m,point(p+offset*2,z)).albedo,old.albedo);
    m.projection = triplanar::Mapping {};
    var pt = point(p+offset,z);
    pt.uv = float2 { 0.25,0.5 };
    compare(sample_material(s,m,pt).albedo,old.albedo);
}

fn atlas() {
    var s = Scene {};
    var quad = Mesh {};
    panel(quad);
    for uv in quad.uvs { quad.uvs1.push(float2 { uv.y,uv.x }); }
    let ramp,e = texture_linear(s,2,1,[v(0.1,0.2,0.3),v(0.4,0.8,0.9)]);
    let n = solid(s,v(0.7,0.57,1));
    assert(e == "");
    let src = add_material(s,Material { albedo:float3_1,roughness:1,metallic:1,
        texture:ramp,normal_texture:n,normal_scale:1.6,metallic_roughness_texture:ramp,occlusion_texture:ramp,
        projection:triplanar::Mapping { space:triplanar::Space.Object } });
    let r = spin(v(0,0,1),0.17);
    instance(s,add_mesh(s,quad),Transform { rotation:r,scale:v(-1.25,0.8,1) },src);
    let camera = Camera { eye:v(0,0,2.4),aim:float3_0,ortho_height:0.6 };
    s.camera = camera;
    var before: float3[>..] = [];
    var after: float3[>..] = [];
    var scene = Scene {};
    for pass,i in [Pass.Albedo,Pass.Roughness,Pass.Metallic,Pass.Normal] {
        let cfg = Render { width:37,height:31,spp:1,pass:pass };
        s.instances[0].material = src;
        render(s,cfg,before);
        if i == 0 {
            assert(triplanar::bake(s,0,128,128,0,1) == "");
            let m = s.materials[s.instances[0].material];
            assert(m.projection.space == triplanar::Space.UV && m.uv_sets.normal == 1 && m.normal_scale == 1);
            assert(save_scene(s,"build/triplanar.glb") == "");
            assert(load_scene(scene,"build/triplanar.glb") == "");
            scene.camera = camera;
        }
        render(scene,cfg,after);
        var worst: f32 = 0;
        for v0,k in before { worst = max(worst,distance(v0,after[k])); }
        print("GLB pass ",i," max error ",worst);
        assert(worst < 0.015);
    }
}

fn main() {
    mappings();
    moving();
    atlas();
}
