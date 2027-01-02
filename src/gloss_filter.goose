namespace gloss;
import .gloss_mips;

// Intersect infinitesimal pixel offsets with the triangle's tangent
// plane. A planar derivative remains valid at primitive silhouettes and
// does not require the neighboring pixel to hit the same triangle.
struct Footprint { x: float2 = float2_0, y: float2 = float2_0 }

fn footprint(store: const Shading&, w: const World&, id: i32, p: float3, wo: float3) -> Footprint {
    let cam .= store.mip_screen;
    let f .= w.facets[id];
    let cosine = dot(wo,f.normal);
    if abs(cosine) < 1e-8 { return Footprint {}; }
    let depth = if cam.ortho { 1.0 } else { dot(p-cam.eye,cam.forward) };
    let dx = (cam.x-wo*(dot(cam.x,f.normal)/cosine))*depth;
    let dy = (cam.y-wo*(dot(cam.y,f.normal)/cosine))*depth;
    if id < store.patches.len {
        let patch .= store.patches[id];
        return Footprint { float2 { dot(dx,patch.du),dot(dx,patch.dv) },float2 { dot(dy,patch.du),dot(dy,patch.dv) } };
    }
    // A pick query has a ray tree but no camera patches.
    let a = w.vertices[f.idx.x].p;
    let u = w.vertices[f.idx.y].p-a;
    let v0 = w.vertices[f.idx.z].p-a;
    let area = dot(cross(u,v0),f.normal);
    if area <= 1e-20 { return Footprint {}; }
    let du = cross(v0,f.normal)/area;
    let dv = cross(f.normal,u)/area;
    Footprint { float2 { dot(dx,du),dot(dx,dv) },float2 { dot(dy,du),dot(dy,dv) } }
}

fn lookup(store: const Shading&, level: i64, uv: float2, mode: TextureSampler) -> float3 {
    let l .= store.mip_levels[level];
    texture::filtered(store.mip_pixels[..],l.first,l.width,l.height,uv,mode,true)
}

struct Value { active: bool = false, mean: float3 = float3_0, lod: f32 = 0 }

// Smaller footprints use the ordinary magnification sampler. The gloss
// filter opts into mipmaps. Use the specified texel and level filters
// when present, otherwise crossfade adjacent levels in log space.
fn sample(store: const Shading&, s: const Scene&, m: const Material&, w: const World&, id: i32,
          pt: const SamplePoint&, fp: Footprint, map: i32, set: u8, normal: bool = false) -> Value {
    if map < 0 || map >= store.mip_links.len { return Value {}; }
    let link = store.mip_links[map];
    let start = if normal { link.normal } else { link.data };
    if start < 0 { return Value {}; }
    let second = set == 1;
    let f = w.facets[id].idx;
    let a = if second { w.uvs1[f.x] } else { w.vertices[f.x].uv };
    let b = if second { w.uvs1[f.y] } else { w.vertices[f.y].uv };
    let c = if second { w.uvs1[f.z] } else { w.vertices[f.z].uv };
    let u = b-a;
    let v0 = c-a;
    if normal {
        // A collapsed chart has no tangent frame. The geometric normal
        // is the fallback here too, with no manufactured variance.
        let det = u.x*v0.y-u.y*v0.x;
        if abs(det) < 1e-20 || !is_finite(det) { return Value {}; }
    }
    var size = float2_0;
    var mode = TextureSampler {};
    var first: i64 = 0;
    match s.textures[map] {
        Image img => {
            size = float2 { img.width,img.height };
            mode = img.sampler;
            first = img.first;
        },
        Procedural _ => { return Value {}; },
    }
    let x = texture::transform_uv(m,u*fp.x.x+v0*fp.x.y)*size;
    let y = texture::transform_uv(m,u*fp.y.x+v0*fp.y.y)*size;
    let d2 = max(length_sq(x),length_sq(y));
    if d2 <= 1 || !is_finite(d2) { return Value {}; }
    let q = texture::transform_uv(m,if second { pt.uv1 } else { pt.uv })+m.uv_offset;
    if !texture::finite2(q) { return Value {}; }
    let count = store.mip_levels[start].count;
    let lod = clamp(trig::log2(d2)*0.5,0.0,count as f32);
    let nearest = mode.minify == 9984 || mode.minify == 9985;
    let lo = floor(if nearest { lod+0.5 } else { lod }) as i64;
    let lower = if lo == 0 {
        encode(texture::filtered(image_pixels(s,map),first,size.x as i64,size.y as i64,q,mode,true),normal)
    } else { lookup(store,start+lo-1,q,mode) };
    if nearest || lo == count { return Value { true,lower,lod }; }
    let upper = lookup(store,start+lo,q,mode);
    Value { true,lerp(lower,upper,lod-lo),lod }
}

// The mean length of a distribution of unit vectors shrinks with its
// spread. Add the unresolved per-axis variance to squared GGX width,
// then convert back to perceptual roughness. Leave flat maps exact.
fn broaden(rough: f32, variance: f32) -> f32 {
    if variance <= 0 { return rough; }
    sqrt(sqrt(min(1.0,sq(sq(rough))+variance)))
}

struct Surface { pigment: Pigment, normal: float3, lod: float3 = float3_0 }

fn surface(s: const Scene&, m: const Material&, w: const World&, store: const Shading&,
           id: i32, pt: const SamplePoint&, wo: float3, filter: bool = true) -> Surface {
    var out = unmarked(s,m,w,store,id,pt,wo,filter);
    if s.decals.len > 0 { decal::apply(s,pt,wo,out.pigment,out.normal); }
    out
}

fn unmarked(s: const Scene&, m: const Material&, w: const World&, store: const Shading&,
            id: i32, pt: const SamplePoint&, wo: float3, filter: bool) -> Surface {
    let uv = if m.uv_sets.normal == 1 { pt.uv1 } else { pt.uv };
    if !filter || !supported(m) || store.mip_levels.len == 0 {
        return Surface { texture::unmarked(s,m,pt,wo),mapped_normal(s,m,w,id,uv,pt.p,pt.n,wo,pt.tangent) };
    }
    let fp = footprint(store,w,id,pt.p,wo);
    let base = sample(store,s,m,w,id,pt,fp,m.metallic_roughness_texture,m.uv_sets.metallic_roughness);
    let coat = if m.coat_roughness_texture < 0 { Value {} }
               else { sample(store,s,m,w,id,pt,fp,m.coat_roughness_texture,m.uv_sets.coat_roughness) };
    let amount = if m.coat_roughness_texture == m.clearcoat_texture && m.uv_sets.coat_roughness == m.uv_sets.clearcoat {
        coat
    } else { sample(store,s,m,w,id,pt,fp,m.clearcoat_texture,m.uv_sets.clearcoat) };
    // Avoid reading the full-size map again for a material whose only
    // inputs are a normal and the now-filtered metallic/roughness slot.
    var sample0 = if (base.active || m.metallic_roughness_texture < 0) && m.texture < 0 &&
                     m.emission_texture < 0 && m.occlusion_texture < 0 && !has_layer_maps(m) {
        var p = texture::factors(m);
        p.albedo *= xyz(pt.tint);
        p.alpha *= pt.tint.w;
        p
    } else { texture::unmarked(s,m,pt,wo) };
    if base.active {
        sample0.roughness = m.roughness*sqrt(max(0.0,base.mean.y));
        sample0.metallic = m.metallic*base.mean.z;
    }
    if coat.active { sample0.coat_roughness = m.coat_roughness*sqrt(max(0.0,coat.mean.y)); }
    if amount.active { sample0.clearcoat = m.clearcoat*amount.mean.x; }
    let normal = sample(store,s,m,w,id,pt,fp,m.normal_texture,m.uv_sets.normal,true);
    var n = pt.n;
    if normal.active && m.normal_scale != 0 {
        let mapped,valid = texture::apply_normal(m,w,id,pt.n,wo,normal.mean,pt.tangent);
        n = mapped;
        let spread = max(0.0,1.0-length_sq(normal.mean)-0.000002);
        if valid && spread > 0 {
            // A bilinear footprint reduces the variance of uncorrelated
            // texels by (2/3)². Split the remaining spread over two axes.
            let variance = min(1.0,(2.0/9.0)*spread*sq(m.normal_scale));
            sample0.roughness = broaden(sample0.roughness,variance);
            if sample0.clearcoat > 0 { sample0.coat_roughness = broaden(sample0.coat_roughness,variance); }
        }
    } else { n = mapped_normal(s,m,w,id,uv,pt.p,pt.n,wo,pt.tangent); }
    Surface { sample0,n,v(base.lod,coat.lod,normal.lod) }
}
