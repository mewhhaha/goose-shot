import shot from "../src";

fn compare(cache: frame_cache::State&, s: const Scene&, cfg: Render, expected: frame_cache::Change,
           crop: Window = Window {}, fixed_input: bool = false, reuse: bool = true) {
    var actual: float3[>..] = [];
    var fresh: float3[>..] = [];
    assert(validate(s) == "");
    assert(render_sample(cache,s,cfg,actual,crop,reuse,fixed_input) == expected);
    render(s,cfg,fresh,crop);
    assert(bytes_of(actual[..]) == bytes_of(fresh[..]));
}

fn main() {
    var world = World {};
    var tree = Tree {};
    var grid = ShadowGrid {};
    var shaders = Shading {};
    var cache = frame_cache::State { world,tree,grid,shaders };
    let rebuild = frame_cache::Change.Rebuild;
    let project_only = frame_cache::Change.CameraOnly;
    let keep = frame_cache::Change.Unchanged;
    var s = Scene {};
    s.camera = Camera { eye: v(0,0,3), aim: float3_0, focus: 3 };
    var m = Mesh {};
    panel(m);
    let id = add_mesh(s,m);
    instance(s,id,Transform {},Material { albedo: v(0.7,0.5,0.25) });
    point_light(s,v(1,2,2),rgb(25));
    var cfg = Render { width: 83, height: 55, spp: 3, jobs: 3 };
    compare(cache,s,cfg,rebuild);
    compare(cache,s,cfg,keep);
    cfg.seed = 13;
    s.exposure = 1.4;
    s.environment = v(0.7,0.1,0.2);
    compare(cache,s,cfg,keep,Window { 11,7,48,30 });

    // Switch between pinhole and per-lens projection in both directions.
    s.camera.eye.x = 0.21;
    compare(cache,s,cfg,project_only);
    s.camera.aperture = 0.12;
    compare(cache,s,cfg,project_only);
    s.camera.blades = 5;
    compare(cache,s,cfg,project_only);
    // An orthographic exposure uses a fixed edge plan even with an open
    // aperture. Rebuild only that plan as the span or projection changes.
    s.camera.ortho_height = 2.5;
    compare(cache,s,cfg,project_only);
    compare(cache,s,cfg,keep,Window { 11,7,48,30 });
    s.camera.ortho_height = 1.3;
    compare(cache,s,cfg,project_only);
    s.camera.ortho_height = 0;
    compare(cache,s,cfg,project_only);
    s.camera.aperture = 0.0;
    compare(cache,s,cfg,project_only);
    compare(cache,s,cfg,keep);

    // Every input to preparation can change without changing its length.
    s.normals[0].x = 0.25;
    compare(cache,s,cfg,rebuild);
    s.positions[0].y += 0.17;
    compare(cache,s,cfg,rebuild);
    s.uvs[1].y += 0.2;
    compare(cache,s,cfg,rebuild);
    swap(s.faces[0],s.faces[1]);
    compare(cache,s,cfg,rebuild);
    s.instances[0].transform.translation.x = 0.2;
    compare(cache,s,cfg,rebuild);
    // The old vertex snapshot is stale after a simultaneous pose and
    // shape change, even if the shape returns to its earlier values.
    let saved = s.positions[2];
    s.instances[0].transform.translation.x = 0.25;
    s.positions[2].x += 0.3;
    compare(cache,s,cfg,rebuild);
    s.positions[2] = saved;
    compare(cache,s,cfg,rebuild);
    compare(cache,s,cfg,keep);
    s.lights[0].center.x = -1.5;
    compare(cache,s,cfg,rebuild);
    s.materials[0].camera_visible = false;
    compare(cache,s,cfg,rebuild);
    s.materials[0].camera_visible = true;
    compare(cache,s,cfg,rebuild);

    // A material index is part of preparation. The actual texture
    // values, like the environment, are sampled again at exposure.
    let t, err = texture_linear(s,1,1,[v(0.6,0.7,0.8)]);
    assert(err.len == 0);
    compare(cache,s,cfg,rebuild);
    s.materials[0].texture = t;
    compare(cache,s,cfg,rebuild);
    s.texels[0] = v(0.1,0.8,0.4);
    compare(cache,s,cfg,keep);

    // Exercise both the point-light grid and the general BVH.
    cfg.bounces = 3;
    compare(cache,s,cfg,rebuild);
    directional(s,v(-1,0,-1),0.266,rgb(5));
    compare(cache,s,cfg,rebuild);
    s.suns[0].irradiance *= 0.6;
    compare(cache,s,cfg,rebuild);
    s.camera.fov = 52.0;
    compare(cache,s,cfg,project_only);
    cfg.width = 69;
    compare(cache,s,cfg,rebuild);
    cfg.pass = Pass.Depth;
    compare(cache,s,cfg,rebuild);
    s.camera.fov = 42.0;
    compare(cache,s,cfg,project_only);
    s.camera.ortho_height = 1.9;
    compare(cache,s,cfg,project_only);
    compare(cache,s,cfg,keep);
    s.camera.ortho_height = 0;
    compare(cache,s,cfg,project_only);
    cfg.pass = Pass.UV;
    compare(cache,s,cfg,rebuild);
    compare(cache,s,cfg,rebuild,Window {},true);
    compare(cache,s,cfg,keep,Window {},true);
    compare(cache,s,cfg,rebuild,Window {},false,false);
    compare(cache,s,cfg,rebuild);
    // The active material and mesh can stay unchanged while a variant
    // starts requiring a different UV chart on the same primitive.
    var maps = Scene {};
    var panel_mesh = Mesh {};
    panel(panel_mesh);
    for uv in panel_mesh.uvs { panel_mesh.uvs1.push(float2 { uv.y,1-uv.x }); }
    panel_mesh.uvs[3] = float2 { 1,0.4 };
    let image,issue = texture_linear(maps,1,1,[v(0.8,0.5,0.9)]);
    assert(issue == "");
    instance(maps,add_mesh(maps,panel_mesh),Transform {},Material { normal_texture:image });
    var other = Material { anisotropy:0.8,anisotropy_texture:image };
    other.uv_sets.anisotropy = 1;
    let brush = add_material(maps,other);
    assert(asset::finish_frames(maps,[]) == "");
    assert(add_variant(maps,"Grain") == "" && bind_variant(maps,0,"Grain",0) == "");
    maps.camera = Camera { eye:v(0,0,2),aim:float3_0,ortho_height:0.9 };
    cfg.pass = Pass.Normal;
    compare(cache,maps,cfg,rebuild);
    compare(cache,maps,cfg,rebuild);
    compare(cache,maps,cfg,keep);
    let first = resume::pose(17,maps);
    assert(world.tangents.len == 4);
    maps.variant_maps[0].material = brush;
    assert(resume::pose(17,maps) != first);
    compare(cache,maps,cfg,rebuild);
    assert(world.tangents.len == 0);
    compare(cache,maps,cfg,keep);
    assert(select_variant(maps,"Grain") == "");
    let pt = surface(world,0,float3_0,v(0,0,-1),0.25,0.25);
    var finish_map = finish(other);
    brush_frame(finish_map,other,world,0,pt.n,float2 { 1,0 },pt.tangent);
    assert(distance(finish_map.tangent,v(0,-1,0)) < 1e-6);
    // Same material ID, map index and export chart. Only the image kind
    // changes. The active procedural normal uses triangle gradients.
    assert(select_variant(maps,"") == "");
    maps.variant_maps[0].material = 0;
    maps.materials[0].anisotropy = 0.8;
    let n = v(0.8,0.5,0.9);
    let pattern = pattern_texture(maps,Pattern { kind:PatternKind.Checker,a:n,b:n });
    compare(cache,maps,cfg,rebuild);
    compare(cache,maps,cfg,keep);
    assert(world.tangents.len == 4);
    swap(maps.textures[image],maps.textures[pattern]);
    compare(cache,maps,cfg,rebuild);
    assert(world.tangents.len == 0);
    swap(maps.textures[image],maps.textures[pattern]);
    compare(cache,maps,cfg,rebuild);
    assert(world.tangents.len == 4);
    print("frame cache tests passed");
}
