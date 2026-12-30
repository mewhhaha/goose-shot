// Camera and BVH visibility use the same material cutoff and repeat
// filtering. Only masked triangles need UV gradients or an opacity test.
import .textures;

struct MaskFace {
    origin: float3, u: float3, v: float3,
    uv: float2, du: float2, dv: float2,
    alpha: f32, cutoff: f32, first: i64 = -1, width: i64 = 0, height: i64 = 0, alpha_u: f32 = 0, alpha_v: f32 = 0,
}

struct MaskProbe {
    indices: const i32[:] = [],
    faces: const MaskFace[:] = [],
    pixels: const float3[:] = [],
}

fn masked_scene(s: const Scene&) -> bool {
    for &m in s.materials { if m.alpha_mask { return true; } }
    return false;
}

fn mask_visible(face: const MaskFace&, pixels: const float3[:], u: f32, v: f32) -> bool {
    let alpha = face.alpha+face.alpha_u*u+face.alpha_v*v;
    if face.first < 0 { return alpha >= face.cutoff; }
    let uv = face.uv + face.du*u + face.dv*v;
    if !texture::finite2(uv) { return alpha >= face.cutoff; }
    let opacity = texture::bilinear(pixels,face.first,face.width,face.height,uv,false).x;
    return alpha*opacity >= face.cutoff;
}

fn mask_pixel(cam: const View&, mask: MaskProbe, idx: i32, x: i64, y: i64, q: f32) -> bool {
    let face .= mask.faces[idx];
    if face.first < 0 && face.alpha_u == 0 && face.alpha_v == 0 { return face.alpha >= face.cutoff; }
    let delta = (camera_origin(cam,x,y)-face.origin) + camera_ray(cam,x,y)*(1.0/q);
    return mask_visible(face,mask.pixels,dot(face.u,delta),dot(face.v,delta));
}
