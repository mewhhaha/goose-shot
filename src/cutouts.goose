// Camera and BVH rays share filtering and coverage. For BLEND, keep
// the nearest passing fragment independently on every sample. The mean
// of these samples composites layers in depth order without a sort.
import .textures;
import .sampling;
import binary;

struct MaskFace {
    origin: float3, u: float3, v: float3,
    uv: float2, du: float2, dv: float2,
    alpha: f32, cutoff: f32, first: i64 = -1, width: i64 = 0, height: i64 = 0, alpha_u: f32 = 0, alpha_v: f32 = 0,
    sampler: TextureSampler = TextureSampler {},
    interior: u32 = 0, corners: u32[3] = [0;3],
    blend: bool = false, cull: bool = false, normal: float3 = float3_0,
}

struct MaskProbe {
    indices: const i32[:] = [],
    faces: const MaskFace[:] = [],
    pixels: const float3[:] = [],
    sample_key: i64 = -1,
}

fn blended_scene(s: const Scene&) -> bool {
    for &m in s.materials { if m.alpha_blend { return true; } }
    false
}

fn masked_scene(s: const Scene&) -> bool {
    for &m in s.materials { if m.alpha_mask || m.alpha_blend { return true; } }
    return false;
}

fn corner_id(object: i32, p: float3) -> u32 {
    let h = mix_bits((object as u32) + 0x4cf5ad43);
    let x = mix_bits(h ^ binary::bits_of_f32(p.x+0.0));
    let y = mix_bits(x ^ binary::bits_of_f32(p.y+0.0));
    mix_bits(y ^ binary::bits_of_f32(p.z+0.0))
}

// A ray exactly on a shared edge can hit both incident triangles. Use
// the unordered, nonzero-weight corners of the crossing so both test the
// same sample, even across a UV seam. World positions and instance IDs
// also survive --matte-solo compaction, unlike the index in the BVH.
fn crossing(face: const MaskFace&, u: f32, v: f32) -> u32 {
    if u > 1e-6 && v > 1e-6 && 1-u-v > 1e-6 { return face.interior; }
    var id: u32 = 0;
    if 1-u-v > 1e-6 { id += face.corners[0]; }
    if u > 1e-6 { id += face.corners[1]; }
    if v > 1e-6 { id += face.corners[2]; }
    id
}

// A distinct variate per crossing is essential. Two 50% cards transmit
// 25% of the background, even for rays that visit both at the same UV.
// A deterministic half-opacity contour defines a single depth or pick.
fn mask_visible(face: const MaskFace&, pixels: const float3[:], u: f32, v: f32, key: i64, camera: bool = false) -> bool {
    let alpha = face.alpha+face.alpha_u*u+face.alpha_v*v;
    let cutoff = if !face.blend { face.cutoff } else if key < 0 { 0.5 }
                 else { uniform((key as u32) ^ (if camera { face.interior } else { crossing(face,u,v) })) };
    if face.first < 0 { return alpha >= cutoff; }
    let uv = face.uv + face.du*u + face.dv*v;
    if !texture::finite2(uv) { return alpha >= cutoff; }
    let opacity = texture::filtered(pixels,face.first,face.width,face.height,uv,face.sampler).x;
    return alpha*opacity >= cutoff;
}

fn mask_pixel(cam: const View&, mask: MaskProbe, idx: i32, x: i64, y: i64, q: f32) -> bool {
    let face .= mask.faces[idx];
    if !face.blend && face.first < 0 && face.alpha_u == 0 && face.alpha_v == 0 { return face.alpha >= face.cutoff; }
    let ray = camera_ray(cam,x,y);
    if face.cull && dot(face.normal,ray) >= 0 { return false; }
    let delta = (camera_origin(cam,x,y)-face.origin) + ray*(1.0/q);
    let key = if mask.sample_key < 0 { -1 } else { mask.sample_key + y*cam.width + x };
    return mask_visible(face,mask.pixels,dot(face.u,delta),dot(face.v,delta),key,true);
}
