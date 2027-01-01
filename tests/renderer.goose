import shot from "../src";
import binary;

fn front() -> Camera { Camera { eye: v(0,0,3), aim: float3_0, fov: 50 } }

fn test_bake() {
    var s = Scene {};
    var panel_mesh = Mesh {};
    panel(panel_mesh);
    add_mesh(s,panel_mesh);
    var m = Mesh {};
    mesh_vertex(m,v(0.1,0.2,0.3),float3_0,float2_0);
    mesh_vertex(m,v(1,0,0),v(0,0,2),float2_1);
    mesh_vertex(m,v(0,1,1),v(1,-2,3),float2_0);
    mesh_face(m,0,1,2);
    mesh_face(m,0,0,2);
    let id = add_mesh(s,m);
    for xf in [Transform {}, at(v(1.25,-3,2)),
               Transform { rotation: spin(v(1,1,2),0.7), scale: v(-1.5,2,0.75) }] {
        instance(s,id,xf,Material {});
    }
    var w = World {};
    bake(w,s);
    assert(w.vertices.len == 9 && w.facets.len == 3);
    for instance,i in s.instances {
        let t = instance.transform;
        let q = normalize(t.rotation);
        for p,j in m.positions {
            let vert = w.vertices[3*i+j];
            assert(vert.p == rotate(q,p*t.scale) + t.translation);
            assert(vert.n == unit(rotate(q,m.normals[j]*(float3_1/t.scale))));
            assert(vert.uv == m.uvs[j]);
        }
        let f = w.facets[i];
        let k = (3*i) as i32;
        assert(f.idx.x == k && f.idx.y == k+(if i == 2 { 2 } else { 1 }));
        let a = w.vertices[f.idx.x].p;
        assert(f.normal == unit(cross(w.vertices[f.idx.y].p-a,w.vertices[f.idx.z].p-a)));
    }
}

// A signed zero in a normal is invisible in RGB but changes mesh bytes.
fn test_identity_bits() {
    var m = Mesh {};
    let signs = [0.0, -0.0, -1.0, 1.0];
    for x in signs {
        for y in signs {
            for z in signs {
                let p = v(x as f32,y as f32,z as f32);
                mesh_vertex(m,p,p,float2_0);
            }
        }
    }
    var s = Scene {};
    let t = v(-0.0,-0.0,-0.0);
    instance(s,add_mesh(s,m),at(t),Material {});
    var w = World {};
    bake(w,s);
    for p,i in m.positions {
        let q = rotate(floatq_identity,p);
        let got = w.vertices[i];
        let normal = unit(q);
        let pos = q + t;
        assert(binary::bits_of_f32(pos.x) == binary::bits_of_f32(got.p.x));
        assert(binary::bits_of_f32(pos.y) == binary::bits_of_f32(got.p.y));
        assert(binary::bits_of_f32(pos.z) == binary::bits_of_f32(got.p.z));
        assert(binary::bits_of_f32(normal.x) == binary::bits_of_f32(got.n.x));
        assert(binary::bits_of_f32(normal.y) == binary::bits_of_f32(got.n.y));
        assert(binary::bits_of_f32(normal.z) == binary::bits_of_f32(got.n.z));
    }
}

fn test_reference() {
    // At the centre, radiance from a Lambertian plane lit at normal
    // incidence is albedo * intensity / (pi * distance squared).
    var s = Scene {};
    s.camera = front();
    var m = Mesh {};
    panel(m);
    let paint = v(0.17,0.41,0.71);
    instance(s,add_mesh(s,m),Transform {},Material { albedo: paint, ior: 1.0 });
    point_light(s,s.camera.eye,rgb(28.27433388));
    var cfg = Render { width: 113, height: 97, spp: 1, jobs: 4 };
    var out: float3[>..] = [];
    let center = 48*113+56;
    for pass in [Pass.Beauty, Pass.Depth, Pass.Normal, Pass.Albedo, Pass.UV, Pass.Object,
                 Pass.Geometric, Pass.Position, Pass.Roughness, Pass.Metallic, Pass.Emission, Pass.VertexAlpha] {
        cfg.pass = pass;
        render(s,cfg,out);
        assert(out.len == 113*97);
        let expected = match pass {
            Beauty => paint,
            Depth => rgb(3),
            Normal => v(0.5,0.5,1.0),
            Albedo => paint,
            UV => v(0.5,0.5,0),
            VertexAlpha => float3_1,
            Object => object_color(0),
            Geometric => v(0.5,0.5,1.0),
            Position => float3_0,
            Roughness => rgb(0.5),
            Metallic => float3_0,
            Emission => float3_0,
        };
        assert(distance(out[center],expected) < 0.00002);
        assert(out[0] == (if pass == Pass.Beauty { s.environment } else { float3_0 }));
    }
    assert(validate(s) == "");
    s.materials[0].metallic = -0.1;
    assert(validate(s) != "");
    s.materials[0].metallic = 0.1;
    s.camera.aim = s.camera.eye;
    assert(validate(s) != "");
    s.camera = front();
    s.instances[0].transform.scale.x = 0.0;
    assert(validate(s) != "");
}

fn test_bounds() {
    // Compare the bounded hot-loop conversions with ordinary integer
    // conversions across all supported rows, columns and lookup indices.
    for i in 32769 {
        let x: f32 = i;
        assert(small_index(x) == i);
        let center: f64 = i;
        for dx in [-0.99999, -0.5, -0.00000001, 0.0, 0.00000001, 0.5, 0.99999] {
            let q = center+dx;
            let expected = clamp(ceil(q) as i64,0,32768);
            assert(span_limit(q,32768) == expected);
        }
    }
    assert(small_index(8388607.0) == 8388607);
    assert(span_limit(-1.0e30,151) == 0 && span_limit(1.0e30,151) == 151);
}

fn test_clipping() {
    var s = Scene {};
    s.camera = Camera { eye: float3_0, aim: v(0,0,-1), near: 0.7, fov: 65 };
    var m = Mesh {};
    // The first face crosses the near plane and the second crosses the eye.
    for p in [v(-0.88,-0.73,-1.31),v(0.5,-0.4,-1.92),v(-0.053,0.41,-0.28),
              v(0.69,0.76,-1.1),v(0.543,-0.12,0.15),v(-0.35,0.31,-2.14)] {
        mesh_vertex(m,p,v(0,0,1),float2_0);
    }
    mesh_face(m,0,1,2);
    mesh_face(m,3,4,5);
    instance(s,add_mesh(s,m),Transform {},Material {});
    var w = World {};
    bake(w,s);
    var tree = Tree {};
    build_tree(tree,w);
    let cfg = Render { width: 133, height: 123, pass: Pass.Depth, jobs: 4 };
    var depth: float3[>..] = [];
    render(s,cfg,depth);
    let cam = view(s.camera,cfg.width,cfg.height);
    var hits = 0;
    for y in cfg.height {
        for x in cfg.width {
            let dir = camera_ray(cam,x,y);
            let hit = trace(tree,cam.eye + dir*cam.near,dir,1.0e20,-1,false);
            let d = depth[y*cfg.width+x].x;
            if hit.id < 0 { assert(d == 0.0); }
            else {
                hits += 1;
                assert(d >= cam.near && abs(d-(hit.t+cam.near)) < 0.00001);
            }
        }
    }
    assert(hits > 200 && hits < depth.len-200);
}

fn test_reproducibility() {
    var s = Scene {};
    s.camera = front();
    s.camera.aperture = 0.03;
    var m = Mesh {};
    uv_sphere(m,0.67,32,14);
    instance(s,add_mesh(s,m),at(v(0.13,0,0)),Material { clearcoat: 0.4 });
    area_light(s,v(-1,2,2),float3_0,v(0,1,0),2,2,rgb(37));
    var cfg = Render { width: 97, height: 101, spp: 3, bounces: 3, seed: 11 };
    var a: float3[>..] = [];
    var b: float3[>..] = [];
    render(s,cfg,a);
    cfg.jobs = 4;
    render(s,cfg,b);
    assert(a == b);
    for p in b { assert(nonnegative(p)); }
    cfg.seed = 13;
    render(s,cfg,b);
    assert(a != b);
    cfg.pass = Pass.Depth;
    render(s,cfg,a);
    cfg.jobs = 1;
    render(s,cfg,b);
    assert(a == b);
}

fn test_interpolation() {
    var s = Scene {};
    s.camera = front();
    s.camera.fov = 4;
    var floor = Mesh {};
    rectangle(floor,float3_0,v(3,0,0),v(0,2,0));
    instance(s,add_mesh(s,floor),Transform {},Material { metallic: 0.2, roughness: 0.54 });
    point_light(s,v(0,2,4),v(77,83,65));
    var cfg = Render { width: 215,height: 101,spp: 4, jobs: 3 };
    var a: float3[>..] = [];
    var b: float3[>..] = [];
    render(s,cfg,a);
    cfg.interpolate = false;
    render(s,cfg,b);
    for p,i in a { assert(distance(p,b[i]) < 0.00001); }
    // Alternate between the specialized point loops on a wide flat
    // surface. Light below the horizon must leave emission intact.
    let glow = v(0.125,0.25,0.5);
    for spans in [true,false] {
        cfg.interpolate = spans;
        s.materials[0].emission = float3_0;
        render(s,cfg,a);
        s.materials[0].emission = glow;
        render(s,cfg,b);
        for p,i in a { assert(distance(p+glow,b[i]) < 0.00001); }
        let above = s.lights[0].center;
        s.lights[0].center = v(0,0,-2);
        render(s,cfg,b);
        for p in b { assert(p == glow); }
        s.materials[0].emission = float3_0;
        render(s,cfg,b);
        for p in b { assert(p == float3_0); }
        s.lights[0].center = above;
    }
}

fn test_emission() {
    var s = Scene {};
    s.camera = front();
    s.environment = v(0.01,0.12,0.09);
    var m = Mesh {};
    panel(m);
    let source = v(0.3,1.8,0.4);
    let dark = Material { albedo: float3_0, emission: source, ior: 1.0 };
    instance(s,add_mesh(s,m),Transform {},dark);
    let unused = add_material(s,Material {});
    point_light(s,s.camera.eye,rgb(80));
    var cfg = Render { width: 113, height: 97, spp: 1, bounces: 5, jobs: 4 };
    var w = World {};
    var tree = Tree {};
    var grid = ShadowGrid {};
    var lut = Energy {};
    var shaders = Shading {};
    prepare(s,cfg,w,tree,grid,lut,shaders);
    assert(shaders.emission_only && grid.size == 0 && tree.nodes.len == 0 && shaders.finishes.len == 0);
    var a: float3[>..] = [];
    var b: float3[>..] = [];
    render(s,cfg,a);
    assert(a[0] == s.environment && a[48*113+56] == source);
    cfg.shade_block = 4;
    render(s,cfg,b);
    assert(a == b);
    cfg.pass = Pass.Emission;
    render(s,cfg,b);
    assert(b[0] == float3_0 && b[48*113+56] == source);
    cfg.pass = Pass.Beauty;
    for i in 5 {
        var changed = dark;
        if i == 0 { changed.albedo = rgb(0.2); }
        if i == 1 { changed.metallic = 1.0; }
        if i == 2 { changed.ior = 1.5; }
        if i == 3 { changed.clearcoat = 0.1; }
        if i == 4 { changed.transmission = 0.25; }
        s.materials[0] = changed;
        assert(!only_emission(s,cfg));
    }
    s.materials[0] = dark;
    s.instances[0].material = unused;
    prepare(s,cfg,w,tree,grid,lut,shaders);
    assert(!shaders.emission_only && tree.nodes.len > 0);
    s.lights.clear();
    assert(!only_emission(s,cfg));
    cfg.bounces = 1;
    assert(only_emission(s,cfg));
    directional(s,v(0,0,-1),0,rgb(3));
    assert(!only_emission(s,cfg));
}

// A smooth normal may lean past the eye, at a coarse silhouette or where
// skin stretches. The face in view must still catch the light.
fn test_leaning_normal() {
    for side in [-1,1] {
        var s = Scene {};
        var m = Mesh {};
        let lean = unit(v(0.97*side,0,0.24));
        mesh_vertex(m,v(-1,-1,0),lean,float2_0);
        mesh_vertex(m,v(1,-1,0),lean,float2_0);
        mesh_vertex(m,v(1,1,0),lean,float2_0);
        mesh_vertex(m,v(-1,1,0),lean,float2_0);
        mesh_face(m,0,1,2);
        mesh_face(m,0,2,3);
        instance(s,add_mesh(s,m),Transform {},Material { albedo:v(0.5,0.5,0.5) });
        s.camera = Camera { eye:v(-3*side,0,1.6),aim:float3_0,fov:8 };
        assert(dot(lean,s.camera.eye) < 0);
        directional(s,v(0,0,-1),0,rgb(3));
        var px: float3[>..] = [];
        render(s,Render { width:16,height:16,spp:4,jobs:1 },px);
        for p in px { assert(p.x > 0.05); }
    }
}

fn main() {
    test_leaning_normal();
    test_emission();
    test_bake();
    test_identity_bits();
    test_reference();
    test_bounds();
    test_clipping();
    test_reproducibility();
    test_interpolation();
    var s = Scene {};
    s.camera = front();
    var m = Mesh {};
    panel(m);
    instance(s,add_mesh(s,m),Transform {},Material {});
    s.environment = v(0.35,0.07,0.28);
    var sky: float3[>..] = [];
    render(s,Render { width: 65, height: 97, spp: 17, jobs: 3 },sky);
    for y in 97 { assert(sky[65*y] == sky[0]); }
    print("renderer tests passed");
}
