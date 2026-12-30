import .inspect;

// Move the camera to frame every camera-visible instance. Preserve
// the view direction, roll, field of view, aperture and near plane. Focus
// halfway through the subject. Return an empty string on success.
fn fit_camera(s: Scene&, width: i64, height: i64) -> const u8[:] {
    if width <= 0 || height <= 0 { return "camera fit needs a positive image size"; }
    let issue = validate(s);
    if issue.len > 0 { return issue; }
    return fit_validated(s,width,height);
}

fn fit_validated(s: Scene&, width: i64, height: i64) -> const u8[:] {
    let cam = view(s.camera,width,height);
    if !is_finite(cam.focal) || cam.focal <= 0.0 || !(length_sq(cam.right) > 0.5) ||
       !(length_sq(cam.forward) > 0.5) {
        return "camera fit needs a finite perspective view";
    }

    // Leave 6% clear on each side. In camera axes, both horizontal
    // limits have the form ±(x-center)*sx <= z+retreat. Keep the two
    // tightest constraints, then balance them to find the optical axis.
    // The vertical calculation is independent and shares the retreat.
    let sx = cam.focal / (0.44*width);
    let sy = cam.focal / (0.44*height);
    var left = 0.0;
    var right = 0.0;
    var bottom = 0.0;
    var top = 0.0;
    var front = 0.0;
    var back = 0.0;
    var origin = float3_0;
    var first = true;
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
            if first { first = false; origin = world; }
            let delta = world-origin;
            if !finite3(delta) { return "non-finite vertex during camera fit"; }
            let x = sx*dot(cam.right,delta);
            let y = sy*dot(cam.up,delta);
            let z: f64 = dot(cam.forward,delta);
            left = max(left,-x-z);
            right = max(right,x-z);
            bottom = max(bottom,-y-z);
            top = max(top,y-z);
            front = min(front,z);
            back = max(back,z);
        }
    }

    if first { return "camera fit needs a camera-visible subject"; }
    let x = (right-left)*0.5/sx;
    let y = (top-bottom)*0.5/sy;
    let mid = (front+back)*0.5;
    let half_depth = (back-front)*0.5;
    let pinhole = mid + max(left+right,bottom+top)*0.5;
    // At depth offset h a lens sample shifts the projected point by
    // at most aperture*abs(h)/focus in world units. Solve for enough
    // additional distance to cover the disk without a second scan.
    let blur = s.camera.aperture*half_depth*max(sx,sy);
    var distance = (pinhole + sqrt(pinhole*pinhole+4.0*blur))*0.5;
    // A pick begins at the near plane and trace ignores the first
    // 1e-6 scene units. Leave room for very small or flat subjects.
    distance = max(distance,half_depth+cam.near+2.0e-6);

    // Allow a few float32 rounding steps when writing the fitted pose.
    let world_size = max(abs(origin.x),max(abs(origin.y),abs(origin.z)));
    let magnitude = max(world_size as f64,max(distance,max(abs(x),abs(y))));
    distance += 4.0e-7*magnitude*max(1.0,max(sx,sy));
    if !asset::fits_float(distance) || !asset::fits_float(x) || !asset::fits_float(y) ||
       !asset::fits_float(mid-distance) { return "model is too large to frame"; }
    var fitted = s.camera;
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
