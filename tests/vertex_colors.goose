import shot from "../src";
import binary;

fn triangle(m: Mesh&) {
    let n = v(0,0,1);
    mesh_vertex(m,v(-1,-0.5,0),n,float2_0);
    mesh_vertex(m,v(1,-0.5,0),n,float2_0);
    mesh_vertex(m,v(0,1,0),n,float2_0);
    mesh_face(m,0,1,2);
    assert(m.colors.len == 0 && !paint_vertex(m,3,float4_1));
    assert(!paint_vertex(m,0,float4 { 1,-0.01,0,1 }));
    assert(paint_vertex(m,0,float4 { 1,0,0,0 }));
    assert(m.colors[1] == float4_1 && m.colors[2] == float4_1);
    assert(paint_vertex(m,1,float4 { 0,1,0,0.5 }));
    assert(paint_vertex(m,2,float4 { 0,0,1,1 }));
}

fn center(s: const Scene&, pass: Pass) -> float3 {
    var pixels: float3[>..] = [];
    let cfg = Render { width:65,height:65,spp:1,bounces:1,pass:pass };
    render(s,cfg,pixels);
    pixels[32*65+32]
}

fn verify_render(m: const Mesh&) {
    var s = Scene {};
    s.camera = Camera { eye:v(0,0,3),aim:float3_0,fov:45 };
    instance(s,add_mesh(s,m),Transform {},Material { albedo:float3_1 });
    assert(length(center(s,Pass.Albedo)-rgb(1.0/3)) < 0.00001);
    assert(length(center(s,Pass.VertexAlpha)-rgb(0.5)) < 0.00001);
    point_light(s,v(0,0,3),rgb(18));
    let painted = center(s,Pass.Beauty);
    assert(painted.x > 0.1);
    s.materials[0].albedo = v(0.9,0.6,0.3);
    let tex,problem = texture_rgba(s,1,1,[128,192,64,204],false);
    assert(problem == "");
    s.materials[0].texture = tex;
    let base = v(0.9*128,0.6*192,0.3*64)/255;
    assert(length(center(s,Pass.Albedo)-base/3) < 0.00001);
    s.materials[0].alpha = 0.5;
    s.materials[0].alpha_mask = true;
    s.materials[0].alpha_cutoff = 0.19;
    assert(length(center(s,Pass.Albedo)-base/3) < 0.00001);
    s.materials[0].alpha_cutoff = 0.21;
    assert(center(s,Pass.Albedo) == float3_0);
    s.materials[0].texture = -1;
    s.materials[0].alpha_cutoff = 0.26;
    assert(center(s,Pass.Albedo) == float3_0);
    s.materials[0].alpha_cutoff = 0.24;
    assert(length(center(s,Pass.Albedo)-s.materials[0].albedo/3) < 0.00001);
    s.materials[0] = Material { albedo:float3_1 };
    s.colors[0] = float4 { 0,1,0,1 };
    s.colors[2] = s.colors[0];
    let green = center(s,Pass.Beauty);
    assert(green.y > painted.y && green.x < painted.x);
    s.colors[1].y = binary::f32_of_bits(0x7fc00000);
    assert(validate(s) != "");
}

fn shapes(m: const Mesh&) {
    var scene = Scene {};
    let id = add_mesh(scene,m);
    instance(scene,id,Transform {},Material { albedo:float3_1 });
    let changes = [rig::Delta { 2,v(0,0,1) }];
    let targets = [MorphTarget { "Raise",changes[..],0.5 }];
    let issue,_ = save_morphs(scene,"build/paint-morph.glb",id,targets);
    assert(issue == "");
    var posed = Scene {};
    assert(load_scene(posed,"build/paint-morph.glb") == "");
    assert(posed.colors == m.colors && abs(posed.positions[2].z-0.5) < 1e-6);
    var arm = rig::Skeleton {};
    rig::joint(arm,-1,float3_0);
    let weights = [rig::Weights { links:[rig::Influence { 0,1 }] };3];
    let times: f32[2] = [0,1];
    let keys = [rig::Pose {},rig::Pose { translation:v(2,0,0) }];
    assert(save_rig("build/paint-arm.glb",m,Material {},arm,weights,["Root"],times,keys) == "");
    assert(load_scene_at(posed,"build/paint-arm.glb",0,0.5) == "");
    assert(posed.colors == m.colors && abs(posed.positions[2].x-1) < 1e-6);
    var copy = Mesh {};
    rig::morph(copy,m,[rig::Morph { changes[..],0.7 }]);
    assert(copy.colors == m.colors && copy.positions[2].z == 0.7);
}

fn seams() {
    var edit = cage::Model { has_colors:true };
    for p in [v(0,0,0),v(1,0,0),v(1,1,0),v(0,1,0)] { cage::point(edit,p); }
    cage::face(edit,[cage::Corner { 0 },cage::Corner { 1 },cage::Corner { 2 }]);
    cage::face(edit,[cage::Corner { 0 },cage::Corner { 2 },cage::Corner { 3 }]);
    edit.corners[3].color = float4 { 0.3,1,0,0.4 };
    assert(cage::seal(edit) == "");
    var map = cage::RenderMap {};
    var render_mesh = Mesh {};
    assert(cage::triangulate(render_mesh,map,edit) == "");
    assert(render_mesh.positions.len == 5 && map.vertices == [0,1,2,0,3]);
    assert(render_mesh.colors[3] == edit.corners[3].color && render_mesh.colors[0] == float4_1);
    assert(save_mesh(render_mesh,"build/paint-seam.glb") == "");
    var round = Mesh {};
    assert(load_mesh(round,"build/paint-seam.glb") == "");
    assert(round.positions == render_mesh.positions && round.colors == render_mesh.colors);
    var fine = cage::Model {};
    var info = subdivision::Result {};
    assert(subdivision::evaluate(fine,info,edit) == "" && fine.has_colors);
    assert(fine.corners[0].color == float4_1 && fine.corners[12].color == edit.corners[3].color);
    assert(fine.corners[13].color == (float4_1+edit.corners[3].color)*0.5);
    assert(abs(fine.corners[14].color.w-0.8) < 1e-6);
    subdivide(round,1);
    assert(round.colors.len == round.positions.len);
}

fn main() {
    var m = Mesh {};
    triangle(m);
    verify_render(m);
    assert(save_mesh(m,"build/paint-alone.glb") == "");
    shapes(m);
    seams();
    var plain = Mesh {};
    box(plain,float3_1);
    var s = Scene {};
    instance(s,add_mesh(s,plain),at(v(-2,0,0)),Material {});
    instance(s,add_mesh(s,m),Transform {},Material { albedo:float3_1 });
    instance(s,add_mesh(s,plain),at(v(2,0,0)),Material {});
    assert(s.positions.len == s.colors.len && !s.meshes[0].has_color && s.meshes[1].has_color);
    assert(s.colors[0] == float4_1 && s.colors[s.colors.len-1] == float4_1);
    for path in ["build/paint.glb","build/paint.gltf"] {
        assert(save_scene(s,path) == "");
        var other = Scene {};
        assert(load_scene(other,path) == "" && other.colors == s.colors && other.meshes == s.meshes);
    }
    assert(cost::save(s,"build/paint-cost.glb","build/paint-cost.json") == "");
    var shell = Mesh {};
    triangle(shell);
    assert(solidify(shell,0.1) == "" && shell.colors.len == 18);
    for c,i in shell.colors {
        let j = if i < 6 { i%3 } else { (((i-6)/4)+((i-6)%4)/2)%3 };
        assert(c == m.colors[j]);
    }
    var cloth = garment::State {};
    assert(garment::bind(cloth,m).status == garment::Status.Ok);
    assert(garment::step(cloth).status == garment::Status.Ok);
    assert(garment::surface(shell,cloth) && shell.colors == m.colors);
    m.colors[0].x = binary::f32_of_bits(0x7fc00000);
    assert(garment::bind(cloth,m).status == garment::Status.BadMesh);
    m.colors[0].x = 1;
    m.colors.pop();
    assert(garment::bind(cloth,m).status == garment::Status.BadMesh);
    assert(save_mesh(m,"build/malformed.glb") != "");
    print("linear RGBA, alpha masking, textured centroid, seams, morph and skin passed");
}
