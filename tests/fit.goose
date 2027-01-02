import shot from "../src";

// Measure the result with the renderer's actual world vertices, including
// near-plane depth and the displaced perspective of a lens sample.
fn margin(s: const Scene&, width: i64, height: i64, lens: float2 = float2_0) -> f32 {
    let cam = view(s.camera,width,height,float2 { 0.5,0.5 },lens);
    var w = World {};
    bake(w,s);
    var inset: f32 = 1.0;
    var near: f32 = 1e30;
    var far: f32 = -1e30;
    for vertex in w.vertices {
        let q = project(cam,vertex.p);
        assert(q.z >= cam.near && finite3(q));
        near = min(near,q.z);
        far = max(far,q.z);
        let x: f32 = (q.x+0.5)/width;
        let y: f32 = (q.y+0.5)/height;
        inset = min(inset,min(min(x,1.0-x),min(y,1.0-y)));
    }
    assert(abs((far+near)*0.5-s.camera.focus) <= s.camera.focus*0.0001);
    assert(inset >= 0.0598);
    return inset;
}

fn translated() {
    var s = Scene {};
    var m = Mesh {};
    panel(m);
    let id = add_mesh(s,m);
    let center = v(10000,20000,50000);
    instance(s,id,Transform { translation: center, scale: v(800,600,1) },Material {});
    point_light(s,v(5,6,7),rgb(2));
    let lamp = s.lights[0];
    let obj = s.instances[0];
    let pos = s.positions[0];
    let camera = Camera { eye: v(0,0,2), aim: float3_0, fov: 90.0 };
    for width in [100,400] {
        s.camera = camera;
        assert(fit_camera(s,width,200) == "");
        assert(s.camera.fov == camera.fov && s.camera.near == camera.near);
        assert(distance(s.camera.aim,center) < 0.01);
        // Vertical half-FOV is 45 degrees. The limiting axis changes
        // between portrait and landscape, while the mesh stays put.
        let expected = max(800.0*200/width,600.0)/1.76;
        assert(abs(s.camera.focus-expected) < 0.06);
        assert(margin(s,width,200) < 0.0602);
        assert(s.lights[0] == lamp && s.instances[0] == obj && s.positions[0] == pos);
    }
}

fn depth_and_lens() {
    var s = Scene {};
    var m = Mesh {};
    box(m,v(2,1,1));
    let id = add_mesh(s,m);
    instance(s,id,Transform { v(7,11,330), spin(v(1,2,1),1.2), v(-2.0,3,9) },Material {});
    instance(s,id,Transform { v(9,7,320), spin(v(3,-1.0,2),0.4), v(5,6,2) },Material {});
    let original = Camera { eye: v(8,3,6), aim: v(2,-4.0,1), up: v(1,2,3), fov: 43.0 };
    let before = view(original,151,87);
    for aperture in [0,2] {
        s.camera = original;
        s.camera.aperture = aperture;
        assert(fit_camera(s,151,87) == "");
        let after = view(s.camera,151,87);
        assert(distance(before.forward,after.forward) < 0.00001);
        assert(distance(before.right,after.right) < 0.00001);
        assert(s.camera.aperture == aperture && s.camera.fov == original.fov);
        let inset = margin(s,151,87);
        if aperture == 0 { assert(inset < 0.0602); }
        for lens in [float2 { 1,0 },float2 { 0,1 },float2 { -1.0,0 },float2 { 0,-1.0 }] {
            assert(margin(s,151,87,lens) >= 0.0598);
        }
    }
}

fn near_and_invalid() {
    var s = Scene {};
    let camera = Camera { eye: v(0,0,2), aim: float3_0, near: 0.5 };
    s.camera = camera;
    assert(fit_camera(s,100,100) != "" && s.camera == camera);
    var m = Mesh {};
    panel(m);
    instance(s,add_mesh(s,m),Transform { scale: v(0.001,0.001,1) },Material {});
    assert(fit_camera(s,0,100) != "" && s.camera == camera);
    assert(fit_camera(s,100,100) == "");
    assert(s.camera.near == camera.near && s.camera.focus >= camera.near);
    assert(margin(s,100,100) > 0.49);
    // Picking starts on the near plane and ignores hits within 1e-6.
    var w = World {};
    bake(w,s);
    var tree = Tree {};
    build_tree(tree,w);
    let cam = view(s.camera,101,101);
    let ray = camera_ray(cam,50,50);
    let hit = trace(tree,cam.eye+ray*cam.near,ray,1e30,-1,false);
    assert(hit.id >= 0);
    s.camera = camera;
    s.instances[0].transform.scale.x = 1e38;
    s.positions[0].x = -10.0;
    assert(fit_camera(s,100,100) != "" && s.camera == camera);
}

fn indexed_bounds() {
    // The only triangle uses vertices spanning two words of the mask.
    // The unused points include the first element in the accessor.
    var m = Mesh {};
    for i in 65 { mesh_vertex(m,v(5000,0,0),v(0,0,1),float2_0); }
    m.positions[31] = v(-1.0,-1.0,0);
    m.positions[32] = v(1,-1.0,0);
    m.positions[63] = v(0,1,0);
    mesh_face(m,31,32,63);
    assert(save_mesh(m,"build/fit-outlier.gltf") == "");

    var s = Scene {};
    assert(load_scene(s,"build/fit-outlier.gltf") == "");
    s.camera = Camera { eye: v(0,0,5), aim: float3_0, fov: 90 };
    assert(fit_camera(s,100,100) == "");
    assert(distance(s.camera.aim,float3_0) < 0.0001);
    assert(abs(s.camera.focus-1.0/0.88) < 0.0001);
    assert(s.positions.len == 65 && s.positions[0].x == 5000 && s.faces[0] == int3 { 31,32,63 });

    var audit = qa::State {};
    let cam = view(s.camera,100,100);
    qa::check(audit,s,cam,0);
    assert(audit.current.issues == 0 && audit.history[0].visible);
    // Conversely an unused point in frame must not keep an offscreen
    // triangle visible, or suppress the transition out of the picture.
    for &p in m.positions { p = v(0,1,0); }
    m.positions[31] = v(20,-1.0,0);
    m.positions[32] = v(22,-1.0,0);
    m.positions[63] = v(21,1,0);
    assert(save_mesh(m,"build/fit-ghost.gltf") == "");
    assert(load_scene(s,"build/fit-ghost.gltf") == "");
    qa::check(audit,s,cam,1);
    assert(audit.current.offscreen == 1 && audit.current.visibility == 1 && !audit.history[0].visible);

    // Distinct meshes can select different faces from the same buffer.
    // The following two instances share a mesh and use different poses.
    s.positions[0] = v(-1.0,-1.0,0);
    s.positions[1] = v(1,-1.0,0);
    s.faces.push(int3 { 0,1,2 });
    s.meshes.push(MeshRange { 0,65,1,1 });
    s.instances.push(Instance { mesh: 1, material: 0 });
    s.instances.push(Instance { 1,0,at(v(0,0,6)) });
    qa::check(audit,s,cam,2);
    assert(audit.current.checked == 3 && audit.current.offscreen == 2 && audit.current.near == 1);
    assert(!audit.history[0].visible && audit.history[1].visible && !audit.history[2].visible);
}

// A world-space skin can reappear as an extra root after static export.
// Model that exact hierarchy change with a second unbound instance.
fn extra_root() {
    var s = Scene {};
    var post = Mesh {};
    box(post,v(0.1,2.4,0.1));
    instance(s,add_mesh(s,post),at(v(0,1.2,0)),Material {});
    let parent = add_node(s,-1,Transform {},"Stand");
    add_node(s,parent,s.instances[0].transform,"Post",0);
    var sign = Mesh {};
    panel(sign);
    instance(s,add_mesh(s,sign),at(v(0.73,1.95,0)),Material {});
    assert(evaluate_nodes(s) == "");
    assert(save_scene(s,"build/fit-roots.glb") == "");
    var reload = Scene {};
    assert(load_scene(reload,"build/fit-roots.glb") == "");
    assert(reload.instances.len == 2 && s.positions == reload.positions);
    for f,i in reload.instances {
        let before = s.instances[1-i];
        assert(f.mesh == before.mesh && f.material == before.material && f.transform == before.transform);
    }
    s.camera = orbit(v(0,0.82,0),3.6,1.08,0.47,33);
    let start = s.camera;
    reload.camera = start;
    assert(fit_camera(s,384,480) == "" && fit_camera(reload,384,480) == "");
    assert(s.camera == reload.camera);
    // Previewing a different material should not shift the framing.
    let alt = add_material(s,Material { roughness: 0.19 });
    assert(add_variant(s,"Polished") == "");
    assert(bind_variant(s,0,"Polished",alt) == "");
    assert(select_variant(s,"Polished") == "" && s.instances[0].material == alt);
    s.camera = start;
    assert(fit_camera(s,384,480) == "" && s.camera == reload.camera);
}

// Two instances can also share the same visible mesh.
fn reordered() {
    var s = Scene {};
    var m = Mesh {};
    box(m,v(0.9,0.3,1.3));
    let id = add_mesh(s,m);
    instance(s,id,Transform { v(0.24,2.1,1.7), spin(v(1,2,-1.0),0.7), v(-2.0,1.3,0.6) },Material {});
    instance(s,id,Transform { v(1.7,1.6,0.25), spin(v(0,1,1),2.1), v(1.7,2.1,0.5) },s.instances[0].material);
    let a = s.instances[0];
    let b = s.instances[1];
    let cam = orbit(v(0,0.82,0),3.6,1.08,0.47,33);
    for parallel in [false,true] {
        s.camera = cam;
        if parallel { s.camera.ortho_height = 2.0; }
        else { s.camera.aperture = 0.035; }
        let start = s.camera;
        s.instances[0] = a;
        s.instances[1] = b;
        assert(fit_camera(s,384,480) == "");
        let before = s.camera;
        s.camera = start;
        s.instances[0] = b;
        s.instances[1] = a;
        assert(fit_camera(s,384,480) == "");
        assert(s.instances[0] == b && s.instances[1] == a);
        assert(s.camera == before);
        margin(s,384,480);
    }
}

fn main() {
    extra_root();
    reordered();
    indexed_bounds();
    translated();
    depth_and_lens();
    near_and_invalid();
    print("camera fit tests passed");
}
