import .inspect;

// Move the camera to frame every camera-visible instance. Preserve
// the view direction, roll, field of view, aperture and near plane. Focus
// halfway through the subject. In parallel projection fit the vertical span
// instead of changing magnification by moving the camera.
fn fit_camera(s: Scene&, width: i64, height: i64) -> const u8[:] {
    if width <= 0 || height <= 0 { return "camera fit needs a positive image size"; }
    let issue = validate(s);
    if issue.len > 0 { return issue; }
    return fit_validated(s,width,height);
}

// A world-space skin can reappear as an extra root on static export.
// Even mesh IDs can change when a morph becomes an ordinary mesh.
// Use the lowest visible default material slot, stable across those
// changes and material previews. Break ties in world space.
fn fit_origin(s: const Scene&) -> float3, bool {
    var slot: i32 = -1;
    var origin = float3_0;
    var mesh: i32 = -1;
    var corner = float3_0;
    for item in s.instances {
        if !s.materials[item.material].camera_visible { continue; }
        let id = looks::original(item);
        if slot >= 0 && id > slot { continue; }
        if item.mesh != mesh {
            // Use an actual indexed vertex, since the support bounds
            // start at zero. Most meshes reference vertex zero early.
            mesh = item.mesh;
            let r = s.meshes[mesh];
            var first = s.faces[r.first_face].x;
            for f in s.faces[r.first_face..r.first_face+r.face_count] {
                first = min(first,min(f.x,min(f.y,f.z)));
                if first == r.first_vertex { break; }
            }
            corner = s.positions[first];
        }
        let xf = item.transform;
        let p = rotate(normalize(xf.rotation),corner*xf.scale) + xf.translation;
        if slot < 0 || id < slot || p.x < origin.x || (p.x == origin.x &&
           (p.y < origin.y || (p.y == origin.y && p.z < origin.z))) {
            origin = p;
            slot = id;
        }
    }
    return origin,slot >= 0;
}

fn fit_validated(s: Scene&, width: i64, height: i64) -> const u8[:] {
    let cam = view(s.camera,width,height);
    if !is_finite(cam.focal) || cam.focal <= 0.0 || !(length_sq(cam.right) > 0.5) ||
       !(length_sq(cam.forward) > 0.5) {
        return "camera fit needs a finite camera view";
    }

    // Leave 6% clear on each side. In camera axes, both horizontal
    // limits have the form ±(x-center)*sx <= z+retreat. Keep the two
    // tightest constraints, then balance them to find the optical axis.
    // The vertical calculation is independent and shares the retreat.
    // With parallel rays the constraints depend only on transverse
    // position. Express each in units of the required vertical span.
    let scale = if cam.orthographic && s.camera.aspect > 0 { (cam.focal as f64)*s.camera.ortho_height }
                else if cam.orthographic { height as f64 } else { cam.focal as f64 };
    let sx = scale / (0.44*width);
    let sy = scale / (0.44*height);
    var left = 0.0;
    var right = 0.0;
    var bottom = 0.0;
    var top = 0.0;
    var front = 0.0;
    var back = 0.0;
    let origin, found = fit_origin(s);
    if !found { return "camera fit needs a camera-visible subject"; }
    var refs = FaceReferences {};
    for item in s.instances {
        if !s.materials[item.material].camera_visible { continue; }
        mark_references(refs,s,item.mesh);
        let r = s.meshes[item.mesh];
        let xf = item.transform;
        let rot = normalize(xf.rotation);
        for p,i in s.positions[r.first_vertex..r.first_vertex+r.vertex_count] {
            if !referenced(refs,i) { continue; }
            let world = rotate(rot,p*xf.scale) + xf.translation;
            // Relative coordinates keep small subjects far from the
            // origin from losing precision in the support calculations.
            let delta = world-origin;
            if !finite3(delta) { return "non-finite vertex during camera fit"; }
            let x = sx*dot(cam.right,delta);
            let y = sy*dot(cam.up,delta);
            let z: f64 = dot(cam.forward,delta);
            let retreat = if cam.orthographic { 0.0 } else { z };
            left = max(left,-x-retreat);
            right = max(right,x-retreat);
            bottom = max(bottom,-y-retreat);
            top = max(top,y-retreat);
            front = min(front,z);
            back = max(back,z);
        }
    }

    let x = (right-left)*0.5/sx;
    let y = (top-bottom)*0.5/sy;
    let mid = (front+back)*0.5;
    let half_depth = (back-front)*0.5;
    let span = max(left+right,bottom+top)*0.5;
    let pinhole = mid+span;
    // At depth offset h a lens sample shifts the projected point by
    // at most aperture*abs(h)/focus in world units. Solve for enough
    // additional distance to cover the disk without a second scan.
    let blur = s.camera.aperture*half_depth*max(sx,sy);
    var distance = if cam.orthographic { half_depth+max(span,cam.near as f64) }
                   else { (pinhole + sqrt(pinhole*pinhole+4.0*blur))*0.5 };
    // Leave room for rounding near the clipping plane on small or flat subjects.
    distance = max(distance,half_depth+cam.near+2.0e-6);

    // Allow a few float32 rounding steps when writing the fitted pose.
    let world_size = max(abs(origin.x),max(abs(origin.y),abs(origin.z)));
    let magnitude = max(world_size as f64,max(distance,max(abs(x),abs(y))));
    distance += 4.0e-7*magnitude*max(1.0,max(sx,sy));
    if !asset::fits_float(distance) || !asset::fits_float(x) || !asset::fits_float(y) ||
       !asset::fits_float(mid-distance) { return "model is too large to frame"; }
    if cam.far > 0 && distance+half_depth > cam.far { return "camera fit exceeds the far plane"; }
    var fitted = s.camera;
    if cam.orthographic {
        let padded = max(1.0e-12,span+8.0e-7*magnitude*max(sx,sy));
        if !asset::fits_float(padded) { return "model is too large to frame"; }
        fitted.ortho_height = padded as f32;
    }
    fitted.eye = origin + (cam.right*(x as f32) + cam.up*(y as f32) + cam.forward*((mid-distance) as f32));
    fitted.focus = distance as f32;
    // Use a longer direction vector for tiny models at large coordinates.
    fitted.aim = fitted.eye + cam.forward*max(fitted.focus,0.001*world_size);
    fitted.up = cam.up;
    let axis2 = length_sq(fitted.aim-fitted.eye);
    if !finite3(fitted.eye) || !is_finite(axis2) || axis2 < 1.0e-12 {
        return "model is too large to frame";
    }
    s.camera = fitted;
    return "";
}
