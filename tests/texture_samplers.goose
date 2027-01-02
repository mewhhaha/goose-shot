import shot from "../src";

fn check_edges() {
    // The pair of texel centres is at .25 and .75. A repeating edge
    // averages both texels. Mirrored and clamped edges extend just one.
    let pixels = [v(1,0,0),v(0,0,1)];
    let automatic = TextureSampler { mag:AUTO_FILTER,minify:AUTO_FILTER };
    assert(automatic != (TextureSampler {}));
    for minifying in [false,true] {
        assert(texture::filtered(pixels,0,2,1,float2_0,automatic,minifying) == v(0.5,0,0.5));
    }
    let mirror = TextureSampler { wrap_s:33648,mag:9728 };
    let near: f32[4] = [0.49999997,-0.49999997,0.5,-0.50000006];
    for u,i in near {
        let c = texture::filtered(pixels,0,2,1,float2 { u,0 },mirror);
        assert(c == (if i < 2 { pixels[0] } else { pixels[1] }));
    }
    for mode in [10497,33071,33648] {
        let bilinear = TextureSampler { wrap_s: mode as i32 };
        let nearest = TextureSampler { wrap_t: mode as i32, mag: 9728, minify: 9987 };
        let points: f32[10] = [-1.25,-0.75,-0.25,0.0,0.25,0.75,1.0,1.25,1.75,2.25];
        for u,i in points {
            let red: f32[10] = if mode == 10497 { [0.0,1,0,0.5,1,0,0.5,1,0,1] }
                      else if mode == 33071 { [1.0,1,1,1,1,0,0,0,0,0] }
                      else { [0.0,0,1,1,1,0,0,0,1,1] };
            let horizontal = texture::filtered(pixels,0,2,1,float2 { u,0 },bilinear);
            let vertical = texture::filtered(pixels,0,1,2,float2 { 0,u },nearest);
            assert(horizontal == v(red[i],0,1-red[i]));
            assert(vertical == (if red[i] >= 0.5 { pixels[0] } else { pixels[1] }));
            assert(texture::filtered(pixels,0,1,2,float2 { 0,u },nearest,true) == horizontal);
        }
    }
}

// Colour, alpha coverage, camera and shadow intersections must sample
// the same edge. An alpha of 0.5 would fail this mask's 0.75 threshold.
fn covered(s: Scene&) {
    let edge = sample_material(s,s.materials[0],float2 { 0,0.5 },float3_0);
    assert(edge.albedo == v(1,0,0) && edge.alpha == 1);
    var w = World {};
    bake(w,s);
    var tree = Tree {};
    build_tree(tree,w,s.materials);
    prepare_masks(tree,w,s);
    for shadow in [false,true] {
        let hit = trace(tree,v(0,0,2),v(0,0,-1),10,-1,shadow);
        assert(hit.id >= 0);
    }
    s.camera = Camera { eye:v(0,0,2),aim:float3_0,fov:90 };
    var color: float3[>..] = [];
    render(s,Render { width:9,height:9,spp:1,pass:Pass.Albedo },color);
    assert(color[40] == v(1,0,0));
}

fn repack() {
    var s = Scene {};
    let id,err = texture_linear(s,2,1,[v(0,0,1),v(0,1,0)]);
    let scalar,issue = texture_linear(s,1,1,[v(0.5,0,0)]);
    assert(err.len == 0 && issue.len == 0);
    let clamped = TextureSampler { wrap_s:33071,minify:9987 };
    let mirrored = TextureSampler { wrap_t:33648,mag:9728 };
    s.textures[id] = Texture.Image { 0,2,1,false,clamped };
    s.textures[scalar] = Texture.Image { 2,1,1,false,mirrored };
    let packed = add_material(s,Material { metallic:1,metallic_roughness_texture:id });
    let empty = add_material(s,Material {});
    for index in [packed,empty] {
        assert(roughness_map(s,index,scalar) == "");
        let result = finish::source(s,s.materials[index].metallic_roughness_texture);
        assert(result.sampler == (if index == packed { clamped } else { mirrored }));
    }
    assert(sample_material(s,s.materials[packed],float2 { -0.25,0 },float3_0).metallic == 1);
}

// Two pixel sets with identical offsets and several samplers. Caches
// must share planes and mip levels across aliases but not across stores.
fn shared_maps() {
    var s = Scene {};
    var model = Scene {};
    var maps = Scene {};
    let _,a = texture_rgba(model,2,1,[255,0,0,255,0,0,255,0]);
    let _,b = texture_rgba(maps,2,1,[255,255,255,0,0,128,255,255]);
    assert(a == "" && b == "");
    var mesh = Mesh {};
    rectangle(mesh,float3_0,v(2,0,0),v(0,2,0));
    let id = add_mesh(s,mesh);
    for group in 2 {
        for wrap in [33071,33648,10497] {
            let mode = TextureSampler { wrap_s:wrap as i32 };
            let index = s.textures.len as i32;
            s.textures.push(Texture.Image { 0,2,1,true,mode });
            var m = Material { texture:index,alpha_mask:true };
            if wrap == 10497 { m.normal_texture = index; }
            else { m.metallic_roughness_texture = index; }
            instance(s,id,at(v(0,0,group)),m);
        }
    }
    s.file_images = FileImages.Shared { 0,3,6,model.texels,maps.texels };
    var w = World {};
    bake(w,s);
    var tree = Tree {};
    build_tree(tree,w,s.materials);
    prepare_masks(tree,w,s);
    assert(tree.opacity.len == 4 && tree.opacity[0].x == 1 && tree.opacity[2].x == 0);
    var store = Shading {};
    assert(gloss::prepare(store,s).images == 4);
    assert(store.mip_links[0].data == store.mip_links[1].data);
    assert(store.mip_links[0].data != store.mip_links[3].data);
    assert(store.mip_links[2].normal >= 0);
    assert(gloss::prepare(store,s).reused);
    // Reassign a sampler to a different source. Unchanged bytes in
    // both stores must not lead to reuse of the previous link table.
    s.file_images = FileImages.Shared { 0,2,6,model.texels,maps.texels };
    let reduced = gloss::prepare(store,s);
    assert(!reduced.reused && reduced.images == 3);
    assert(store.mip_links[2].normal == store.mip_links[5].normal);
}

fn main() {
    check_edges();
    shared_maps();
    repack();
    var s = Scene {};
    let id,err = texture_rgba(s,2,1,[255,0,0,255,0,0,255,0]);
    assert(err.len == 0);
    let mode = TextureSampler { wrap_s:33071,wrap_t:33648,minify:9987 };
    s.textures[id] = Texture.Image { 0,2,1,true,mode };
    var mesh = Mesh {};
    rectangle(mesh,float3_0,v(2,0,0),v(0,2,0));
    for &uv in mesh.uvs { uv = float2 { 0,0.5 }; }
    instance(s,add_mesh(s,mesh),Transform {},Material {
        albedo:float3_1,texture:id,alpha_mask:true,alpha_cutoff:0.75 });
    covered(s);
    assert(save_scene(s,"build/mask-sampler.glb") == "");
    var copy = Scene {};
    assert(load_scene(copy,"build/mask-sampler.glb") == "");
    covered(copy);
    s.textures[id] = Texture.Image { 0,2,1,true,TextureSampler { wrap_t:123 } };
    assert(validate_textures(s).len > 0);
    assert(save_scene(s,"build/bad-sampler.glb").len > 0);
    print("Sampler boundaries, alpha mask, shadow and GLB round trip passed");
}
