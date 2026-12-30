import shot from "../src";

fn check(s: Scene&, span: f32 = 0) {
    let mask = s.materials[0];
    assert(mask.alpha_mask && mask.alpha_cutoff == 0.5 && mask.alpha == 0.75);
    let sample = sample_material(s,mask,float2 { 0.25,0.25 },float3_0);
    assert(sample.alpha == 0.75);
    assert(sample_material(s,mask,float2 { 0.75,0.25 },float3_0).alpha == 0);
    var w = World {};
    bake(w,s);
    var tree = Tree {};
    build_tree(tree,w,s.materials);
    prepare_masks(tree,w,s);
    var color: float3[>..] = [];
    var depth: float3[>..] = [];
    let cfg = Render { width: 33,height: 33,spp: 1,jobs: 4,pass: Pass.Albedo };
    s.camera = Camera { eye: v(0,0,2), aim: float3_0, fov: 90, ortho_height: span };
    render(s,cfg,color);
    var z = cfg;
    z.pass = Pass.Depth;
    render(s,z,depth);
    let cam = view(s.camera,33,33);
    for y in [12,20] {
        for x in [12,20] {
            let solid = x == y;
            let ray = camera_ray(cam,x,y);
            let origin = camera_origin(cam,x,y);
            let hit = trace(tree,origin,ray,100.0,-1,false);
            assert(hit.id >= 0);
            assert(w.facets[hit.id].object == (if solid { 0 } else { 1 }));
            let p = origin + ray*2.0;
            let shadow = trace(tree,p-v(0,0,0.5),v(0,0,1),1.0,-1,true);
            assert((shadow.id >= 0) == solid);
            let i = y*33+x;
            assert(length(color[i] - (if solid { v(1,0,0) } else { v(0,1,0) })) < 0.0001);
            assert(abs(depth[i].x - (if solid { 2.0 } else { 3.0 })) < 0.0001);
        }
    }
    // At the center of the checker the filtered opacity is 0.5. It
    // must combine with the factor before both visibility tests.
    for cutoff in [0.374,0.375,0.376] {
        s.materials[0].alpha_cutoff = cutoff as f32;
        let visible = cutoff <= 0.375;
        render(s,cfg,color);
        assert((color[16*33+16].x == 1) == visible);
        prepare_masks(tree,w,s);
        let h = trace(tree,cam.eye,camera_ray(cam,16,16),100.0,-1,false);
        assert(h.id >= 0 && (w.facets[h.id].object == 0) == visible);
    }
    // A card hidden from the camera must still cast a patterned shadow.
    s.materials[0] = mask;
    s.materials[0].camera_visible = false;
    render(s,cfg,color);
    assert(color[12*33+12].y == 1);
    build_tree(tree,w,s.materials);
    prepare_masks(tree,w,s);
    let behind = trace(tree,camera_origin(cam,12,12),camera_ray(cam,12,12),100.0,-1,false);
    assert(behind.id >= 0 && w.facets[behind.id].object == 1);
    build_tree(tree,w);
    prepare_masks(tree,w,s);
    for x in [12,20] {
        let p = camera_origin(cam,x,12) + camera_ray(cam,x,12)*2.0;
        let shadow = trace(tree,p-v(0,0,0.5),v(0,0,1),1.0,-1,true);
        assert((shadow.id >= 0) == (x == 12));
    }
    s.materials[0] = mask;
    // Both sides of the cutoff and equality. A factor-only mask and
    // OPAQUE must not depend on the presence of the RGBA map.
    s.materials[0].texture = -1;
    for factor in [0.49,0.5,0.51] {
        s.materials[0].alpha = factor as f32;
        render(s,cfg,color);
        assert(color[16*33+16].x == (if factor < 0.5 { 0.0 } else { 1.0 }));
    }
    s.materials[0] = mask;
    s.materials[0].alpha_mask = false;
    render(s,cfg,color);
    assert(color[12*33+20].x == 1);
    s.materials[0] = mask;
    point_light(s,v(0,0,2),v(5,5,5));
    var beauty = cfg;
    beauty.pass = Pass.Beauty;
    render(s,beauty,color);
    assert(color[12*33+20].y > 0.0 && color[12*33+12].x > 0.0);
    s.lights.clear();
}

fn main() {
    var s = Scene {};
    let bytes: u8[16] = [255,255,255,255, 255,255,255,0, 255,255,255,0, 255,255,255,255];
    let tex, issue = texture_rgba(s,2,2,bytes);
    assert(issue == "");
    var mesh = Mesh {};
    rectangle(mesh,float3_0,v(2,0,0),v(0,2,0));
    let id = add_mesh(s,mesh);
    instance(s,id,Transform {},Material { albedo: v(1,0,0),texture: tex,alpha: 0.75,alpha_mask: true });
    instance(s,id,Transform { translation: v(0,0,-1),scale: v(2,2,1) },Material { albedo: v(0,1,0) });
    check(s);
    check(s,4);
    for path in ["build/cutouts.glb","build/cutouts.gltf"] {
        assert(save_scene(s,path) == "");
        var other = Scene {};
        assert(load_scene(other,path) == "");
        assert(other.textures.len == 1 && other.texels.len == 8);
        check(other);
    }
    print("cutout visibility tests passed");
}
