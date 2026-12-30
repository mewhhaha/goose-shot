import .interchange;
import .render;

fn nonnegative(x: float3) -> bool { finite3(x) && x.x >= 0.0 && x.y >= 0.0 && x.z >= 0.0 }
fn normalized(x: f32) -> bool { x >= 0.0 && x <= 1.0 }

fn validate(s: const Scene&) -> const u8[:] {
    let issue = texture::check_files(s);
    if issue.len > 0 { return issue; }
    return validate_pose(s);
}

// File-backed pixels have already been checked by the caller. Local
// texels, image ranges, materials and scene geometry can change per pose.
fn validate_pose(s: const Scene&) -> const u8[:] {
    let checked = asset::check_scene(s);
    if checked.len > 0 { return checked; }
    let textures = validate_pose_textures(s);
    if textures.len > 0 { return textures; }
    let c = s.camera;
    if !finite3(c.eye) || !finite3(c.aim) || !finite3(c.up) || length_sq(c.aim - c.eye) < 1.0e-12 ||
        !is_finite(c.fov) || c.fov <= 0.0 || c.fov >= 179.99 || !is_finite(c.near) || c.near <= 0.0 ||
        !is_finite(c.aperture) || c.aperture < 0.0 || !is_finite(c.focus) || c.focus <= 0.0 {
        return "invalid camera or lens";
    }
    if !nonnegative(s.environment) || !is_finite(s.exposure) || s.exposure < 0.0 {
        return "invalid environment or exposure";
    }
    for &m in s.materials {
        if !nonnegative(m.albedo) || !nonnegative(m.emission) || !normalized(m.roughness) ||
            !normalized(m.metallic) || !normalized(m.clearcoat) || !normalized(m.coat_roughness) ||
            !normalized(m.transmission) || !is_finite(m.ior) || m.ior < 1.0 {
            return "invalid material color, IOR or lobe weight";
        }
    }
    for &sun in s.suns {
        let d = length_sq(sun.direction);
        if !is_finite(d) || d < 1.0e-32 || !nonnegative(sun.irradiance) ||
           !is_finite(sun.radius_deg) || sun.radius_deg < 0.0 || sun.radius_deg > 90.0 {
            return "invalid directional light, expected a direction, radius in [0,90] and nonnegative irradiance";
        }
    }
    for &l in s.lights {
        if !finite3(l.center) || !nonnegative(l.intensity) || !finite3(l.u) || !finite3(l.v) {
            return "invalid light";
        }
        if (l.u != float3_0 || l.v != float3_0) && length_sq(cross(l.u,l.v)) == 0.0 {
            return "area light must have two independent half-edges";
        }
    }
    return "";
}

fn scout(s: const Scene&, cam: const View&, number: i64) {
    var refs = FaceReferences {};
    for inst, i in s.instances {
        mark_references(refs,s,inst.mesh);
        let t = inst.transform;
        let r = s.meshes[inst.mesh];
        var box = Bounds {};
        var behind = false;
        var visible = false;
        for local,j in s.positions[r.first_vertex..r.first_vertex+r.vertex_count] {
            if !referenced(refs,j) { continue; }
            let p = project(cam, rotate(t.rotation, local*t.scale) + t.translation);
            if p.z < cam.near { behind = true; continue; }
            visible = true;
            box.lo = min3(box.lo,p);
            box.hi = max3(box.hi,p);
        }
        if !visible {
            print("f",number," object ",i," behind camera");
        } else {
            let clipped = behind || box.lo.x < -0.5 || box.lo.y < -0.5 ||
                          box.hi.x >= cam.width-0.5 || box.hi.y >= cam.height-0.5;
            print("f",number," object ",i," bounds [",box.lo.x,",",box.lo.y,"] [",
                  box.hi.x,",",box.hi.y,"] clipped=",clipped);
        }
    }
}

fn pick(s: const Scene&, cam: const View&, x: i64, y: i64) {
    var w = World {};
    bake(w, s);
    var tree = Tree {};
    build_tree(tree, w);
    let ray = camera_ray(cam,x,y);
    let h = trace(tree, cam.eye + ray*cam.near, ray, 1.0e30, -1, false);
    if h.id < 0 { print("background"); return; }
    let f = w.facets[h.id];
    let pt = surface(w, h.id, cam.eye + ray*(h.t+cam.near), ray, h.u, h.v);
    let m .= s.materials[f.material];
    let color = sample_material(s,m,pt.uv,pt.p);
    let normal = mapped_normal(s,m,w,h.id,pt.uv,pt.p,pt.n,-ray);
    print("object=", f.object, " material=", f.material, " triangle=", h.id,
          " depth=", h.t+cam.near, " position=", pt.p, " normal=", normal, " uv=", pt.uv,
          " albedo=", color.albedo, " roughness=", color.roughness,
          " metallic=", color.metallic, " emission=", color.emission);
}
