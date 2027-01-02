import .interchange;
import .subjects;
import .render;
import .pick_lights;
import binary;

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
    if !is_finite(c.aspect) || c.aspect < 0 || !is_finite(c.far) || (c.far != 0 && c.far <= c.near) {
        return "invalid camera aspect or far plane";
    }
    if !is_finite(c.ortho_height) || c.ortho_height < 0 || (c.ortho_height > 0 && c.ortho_height < 1e-12) {
        return "orthographic height must be zero or at least 1e-12";
    }
    if c.blades != 0 && (c.blades < 3 || c.blades > 64) || !is_finite(c.blade_angle_deg) ||
       !is_finite(c.anamorphic_squeeze) || c.anamorphic_squeeze < 1.0 || c.anamorphic_squeeze > 4.0 {
        return "expected 0 or 3–64 blades, a finite blade angle and anamorphic squeeze in [1,4]";
    }
    if !nonnegative(s.environment) || !is_finite(s.exposure) || s.exposure < 0.0 {
        return "invalid environment or exposure";
    }
    for &m in s.materials {
        if !nonnegative(m.albedo) || !nonnegative(m.emission) || !normalized(m.roughness) ||
            !normalized(m.metallic) || !normalized(m.clearcoat) || !normalized(m.coat_roughness) ||
            !normalized(m.subsurface) || !nonnegative(m.subsurface_radius) ||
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
        if !cutscene::valid(l.beam) || ((l.u != float3_0 || l.v != float3_0) && l.beam != (cutscene::Beam {})) {
            return "invalid light range or spot cone";
        }
        if (l.u != float3_0 || l.v != float3_0) && length_sq(cross(l.u,l.v)) == 0.0 {
            return "area light must have two independent half-edges";
        }
    }
    return "";
}

fn inspect::header(line: u8[>..]&, kind: const u8[:], number: i64, cam: const View&) {
    format(line,"{\"type\":\"",kind,"\",\"frame\":",number,",\"width\":",cam.width,",\"height\":",cam.height);
}

fn inspect::vector(line: u8[>..]&, field: const u8[:], value: float3) {
    format(line,",\"",field,"\":[",value.x,",",value.y,",",value.z,"]");
}

fn scout(s: const Scene&, cam: const View&, number: i64) {
    inspect::report_scout(s,cam,number,false);
}

fn inspect::report_scout(s: const Scene&, cam: const View&, number: i64, as_json: bool) -> const u8[:] {
    var subjects = subject::Index {};
    if as_json {
        let issue = subject::index_scene(subjects,s);
        if issue.len > 0 { return issue; }
    }
    var refs = FaceReferences {};
    var line: u8[>..] = [];
    for inst, i in s.instances {
        if !s.materials[inst.material].camera_visible { continue; }
        mark_references(refs,s,inst.mesh);
        let t = inst.transform;
        let r = s.meshes[inst.mesh];
        var box = Bounds {};
        var world = Bounds {};
        var bounded = false;
        var behind = false;
        var visible = false;
        for local,j in s.positions[r.first_vertex..r.first_vertex+r.vertex_count] {
            if !referenced(refs,j) { continue; }
            let point = rotate(t.rotation, local*t.scale) + t.translation;
            if as_json {
                if !finite3(point) { return "non-finite world point in --scout"; }
                if !bounded { world.lo = point; world.hi = point; bounded = true; }
                else { world.lo = min3(world.lo,point); world.hi = max3(world.hi,point); }
            }
            let p = project(cam,point);
            if as_json && !finite3(p) { return "non-finite projection in --scout"; }
            if p.z < cam.near || (cam.far > 0 && p.z > cam.far) { behind = true; continue; }
            if !visible { box.lo = p; box.hi = p; visible = true; }
            else { box.lo = min3(box.lo,p); box.hi = max3(box.hi,p); }
        }
        let clipped = behind || box.lo.x < -0.5 || box.lo.y < -0.5 ||
                      box.hi.x >= cam.width-0.5 || box.hi.y >= cam.height-0.5;
        if as_json {
            line.clear();
            header(line,"scout",number,cam);
            subject::fields(line,subjects,s,i);
            vector(line,"world_origin",t.translation);
            if bounded {
                format(line,",\"world_bounds\":[[",world.lo.x,",",world.lo.y,",",world.lo.z,"],[",
                       world.hi.x,",",world.hi.y,",",world.hi.z,"]]");
            } else { line.append(",\"world_bounds\":null"); }
            format(line,",\"object\":",i,",\"mesh\":",inst.mesh,",\"material\":",inst.material,
                   ",\"behind\":",!visible,",\"clipped\":",clipped);
            if visible {
                format(line,",\"bounds\":[[",box.lo.x,",",box.lo.y,"],[",box.hi.x,",",box.hi.y,"]]",
                       ",\"depth_range\":[",box.lo.z,",",box.hi.z,"]}");
            } else { line.append(",\"bounds\":null,\"depth_range\":null}"); }
            print(line);
        } else if !visible {
            print("f",number," object ",i," behind camera");
        } else {
            print("f",number," object ",i," bounds [",box.lo.x,",",box.lo.y,"] [",
                  box.hi.x,",",box.hi.y,"] clipped=",clipped);
        }
    }
    return "";
}

fn pick(s: const Scene&, cam: const View&, x: i64, y: i64) {
    inspect::report_pick(s,cam,x,y,0,false);
}

fn inspect::report_pick(s: const Scene&, cam: const View&, x: i64, y: i64,
                        number: i64, as_json: bool, lights: bool = false,
                        seed: u32 = 0, filter_gloss: bool = false) -> const u8[:] {
    let origin = camera_origin(cam,x,y);
    let ray = camera_ray(cam,x,y);
    if as_json && (!finite3(origin) || !is_finite(cam.focal) || cam.focal <= 0.0 ||
                   !is_finite(length_sq(ray)) || length_sq(ray) < 0.5) {
        return "invalid camera ray in --pick";
    }
    var w = World {};
    var faces: i32[>..] = [];
    bake_faces(w,s) { face => faces.push(face as i32); };
    var tree = Tree {};
    build_tree(tree,w,s.materials);
    prepare_masks(tree,w,s);
    // The rasterizer includes geometry exactly on the positive near plane.
    // trace uses a strict lower bound, so pass the previous float and keep
    // the original ray origin. The usual self-hit epsilon is for bounces.
    let after = binary::f32_of_bits(binary::bits_of_f32(cam.near)-1);
    let limit: f32 = if cam.far > 0 { binary::f32_of_bits(binary::bits_of_f32(cam.far)+1) } else { 1.0e30 };
    let h = trace(tree, origin, ray, limit, -1, false, after);
    var line: u8[>..] = [];
    if as_json {
        header(line,"pick",number,cam);
        format(line,",\"x\":",x,",\"y\":",y,",\"hit\":",h.id >= 0);
    }
    if h.id < 0 {
        if as_json {
            if lights { line.append(",\"lights\":[]"); }
            line.push('}');
            print(line);
        } else { print("background"); }
        return "";
    }
    let f = w.facets[h.id];
    let scale = s.instances[f.object].transform.scale;
    // bake_faces swaps the last two corners under a reflection. Surface
    // coordinates belong to the authored mesh, before that swap.
    var weights = v(1.0-(h.u+h.v),h.u,h.v);
    if scale.x*scale.y*scale.z < 0.0 { swap(weights.y,weights.z); }
    let pt = surface(w, h.id, origin + ray*h.t, ray, h.u, h.v);
    let m .= s.materials[f.material];
    let toward_eye = -unit(ray);
    var cache = Shading {};
    if filter_gloss {
        gloss::prepare(cache,s);
        cache.mip_screen = gloss::camera(cam);
    }
    let hit = gloss::surface(s,m,w,cache,h.id,pt,toward_eye);
    let color = hit.pigment;
    let normal = hit.normal;
    let reflected = unit(normal*(2.0*dot(normal,toward_eye))-toward_eye);
    var reports: LightReport[>..] = [];
    if lights {
        // Hidden cards are absent only from the camera's acceleration structure.
        if tree.triangles.len < w.facets.len { build_tree(tree,w); prepare_masks(tree,w,s); }
        let key = ((y*cam.width+x) as u32) + seed;
        let problem = probe_lights(reports,s,w,tree,m,color,pt,h.id,normal,toward_eye,reflected,key,origin);
        if problem.len > 0 { return problem; }
    }
    if as_json {
        // Parallel rays measure distance from their own sensor position.
        let depth = h.t;
        let set = if m.texture < 0 && m.emission_texture >= 0 { m.uv_sets.emission } else { m.uv_sets.base_color };
        let uv = texture::transform_uv(m,if set == 1 { pt.uv1 } else { pt.uv }) + m.uv_offset;
        if !finite3(pt.p) || !finite3(pt.g) || !finite3(normal) || !finite3(reflected) ||
           !texture::finite2(pt.uv) || !texture::finite2(pt.uv1) || !texture::finite2(uv) ||
           !finite3(color.albedo) || !is_finite(color.occlusion) || !is_finite(color.alpha) ||
           !finite3(color.emission) || !is_finite(color.roughness) || !is_finite(color.metallic) ||
           !is_finite(color.clearcoat) || !is_finite(color.coat_roughness) ||
           !is_finite(color.transmission) || !is_finite(depth) {
            return "non-finite intersection or material in --pick";
        }
        var subjects = subject::Index {};
        let issue = subject::index_scene(subjects,s);
        if issue.len > 0 { return issue; }
        subject::fields(line,subjects,s,f.object);
        format(line,",\"object\":",f.object,",\"mesh\":",s.instances[f.object].mesh,
               ",\"material\":",f.material,",\"triangle\":",h.id,",\"face\":",faces[h.id],",\"front\":",pt.front,
               ",\"depth\":",depth,",\"distance\":",(depth as f64)*length(ray),
               ",\"units_per_pixel\":",(if cam.orthographic { 1.0 } else { depth as f64 })/cam.focal);
        vector(line,"weights",weights);
        vector(line,"position",pt.p);
        vector(line,"geometric_normal",pt.g);
        vector(line,"normal",normal);
        vector(line,"view_dir",toward_eye);
        vector(line,"reflect_dir",reflected);
        format(line,",\"uv\":[",pt.uv.x,",",pt.uv.y,"],\"texture_uv\":[",uv.x,",",uv.y,"]");
        vector(line,"albedo",color.albedo);
        format(line,",\"vertex_rgba\":[",pt.tint.x,",",pt.tint.y,",",pt.tint.z,",",pt.tint.w,"]");
        format(line,",\"uv1\":[",pt.uv1.x,",",pt.uv1.y,"],\"occlusion\":",color.occlusion);
        format(line,",\"alpha\":",color.alpha);
        vector(line,"emission",color.emission);
        if filter_gloss { vector(line,"gloss_lod",hit.lod); }
        if s.decals.len > 0 {
            line.append(",\"decals\":[");
            var separator = false;
            for &p in s.decals[decal::first(s,f.object)..] {
                if p.receiver != f.object { break; }
                let mark = decal::project(s,p,pt);
                if mark.weight <= 0 { continue; }
                if separator { line.push(','); }
                separator = true;
                format(line,"{\"id\":",p.id,",\"order\":",p.order,",\"uv\":[",mark.uv.x,",",mark.uv.y,
                       "],\"depth\":",mark.depth,",\"weight\":",mark.weight,"}");
            }
            line.push(']');
        }
        if m.projection.space != triplanar::Space.UV {
            let frame = triplanar::frame(s,m.projection,pt.object,pt.p,pt.n);
            if !finite3(frame.p) || !finite3(frame.weights) { return "non-finite triplanar projection in --pick"; }
            vector(line,"triplanar_weights",frame.weights);
            vector(line,"triplanar_position",frame.p);
        }
        if m.rough_transmission { line.append(",\"rough_transmission\":true"); }
        if custom_specular(m) {
            format(line,",\"specular\":",color.specular);
            vector(line,"specular_color",color.specular_color);
        }
        if m.thickness >= 0 {
            format(line,",\"thickness_factor\":",m.thickness,",\"thickness\":",material_thickness(s,m,pt));
            vector(line,"attenuation_color",m.attenuation_color);
            if m.attenuation_distance > 0 { format(line,",\"attenuation_distance\":",m.attenuation_distance); }
        }
        if diffusion_enabled(m) {
            format(line,",\"subsurface\":",m.subsurface);
            vector(line,"subsurface_radius",m.subsurface_radius);
        }
        if m.anisotropy > 0 || m.anisotropy_texture >= 0 {
            format(line,",\"anisotropy\":",color.anisotropy,",\"anisotropy_rotation\":",m.anisotropy_rotation,
                   ",\"anisotropy_direction\":[",color.direction.x,",",color.direction.y,"]");
        }
        if m.sheen_color != float3_0 {
            let fuzz = color.sheen_color;
            format(line,",\"sheen_color\":[",fuzz.x,",",fuzz.y,",",fuzz.z,"],\"sheen_roughness\":",color.sheen_roughness);
        }
        format(line,",\"roughness\":",color.roughness,",\"metallic\":",color.metallic,
               ",\"clearcoat\":",color.clearcoat,",\"coat_roughness\":",color.coat_roughness,
               ",\"transmission\":",color.transmission,",\"ior\":",m.ior,",\"normal_scale\":",m.normal_scale);
        if lights { format_lights(line,reports); }
        line.push('}');
        print(line);
        return "";
    }
    print("object=", f.object, " material=", f.material, " triangle=", h.id,
          " depth=", h.t, " position=", pt.p, " normal=", normal, " uv=", pt.uv,
          " albedo=", color.albedo, " roughness=", color.roughness,
          " metallic=", color.metallic, " emission=", color.emission,
          " face=",faces[h.id]," weights=",weights);
    for &r,i in reports {
        print("light=",i," kind=",r.kind," slot=",r.slot,
              " visibility=",visibility(r)," visible=",r.visible," tested=",r.tested," samples=",r.samples,
              " angle_from_reflect_deg=",r.angle," in_reflection=",r.aligned,
              " rgb=",r.rgb," unoccluded_rgb=",r.unoccluded);
    }
    return "";
}

fn inspect::visibility(r: const LightReport&) -> f32 {
    if r.tested > 0 { (r.visible as f32)/r.tested } else { 0.0 }
}

fn inspect::format_lights(line: u8[>..]&, reports: const LightReport[:]) {
    line.append(",\"lights\":[");
    for &r,i in reports {
        if i > 0 { line.push(','); }
        format(line,"{\"index\":",i,",\"kind\":\"",r.kind,"\",\"slot\":",r.slot,
               ",\"samples\":",r.samples,",\"tested\":",r.tested,",\"visible\":",r.visible,
               ",\"visibility\":",visibility(r),",\"occluded\":",r.tested > 0 && r.visible == 0,
               ",\"partially_occluded\":",r.visible > 0 && r.visible < r.tested,
               ",\"angle_from_reflect_deg\":",r.angle,",\"in_reflection\":",r.aligned,
               ",\"luma\":",luminance(r.rgb),",\"unoccluded_luma\":",luminance(r.unoccluded));
        vector(line,"rgb",r.rgb);
        vector(line,"unoccluded_rgb",r.unoccluded);
        line.push('}');
    }
    line.push(']');
}
