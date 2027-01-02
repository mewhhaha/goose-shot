// Pack optional triplanar mappings and receiver-local projected decals into
// the tail of the WebGPU maps buffer in groups of four float4s. The base
// offset rides in cfg.panorama.w (0 when no projections are present).
namespace gpu_preview;
import .gpu_preview;

const PROJ_MAX_DECALS: i64 = 4096;
const PROJ_MAX_RECEIVER_DECALS: i64 = 256;
const PROJ_COORD_LIMIT: f32 = 1e12;
const PROJ_SCALE_MIN: f32 = 1e-12;
const PROJ_MAP_GROUPS: i64 = 65536;

fn proj_abs3(a: float3) -> float3 { v(abs(a.x),abs(a.y),abs(a.z)) }

fn proj_pack_table(maps: float4[>..]&, values: const i32[:]) {
    var i: i64 = 0;
    while i < values.len {
        let a: f32 = values[i];
        let b: f32 = if i+1 < values.len { values[i+1] } else { 0 };
        let c: f32 = if i+2 < values.len { values[i+2] } else { 0 };
        let d: f32 = if i+3 < values.len { values[i+3] } else { 0 };
        maps.push(float4 { a,b,c,d });
        i += 4;
    }
}

fn wgpu_projection_limits(s: const Scene&) -> const u8[:] {
    var tri_count: i64 = 0;
    var mat_limit: i64 = 0;
    for &m,i in s.materials {
        let p .= m.projection;
        if p.space == triplanar::Space.UV { continue; }
        if m.alpha_mask || m.unlit_base || has_layer_maps(m) {
            return "triplanar textures require opaque PBR inputs without layered maps";
        }
        if p.tiles > PROJ_COORD_LIMIT || peak(proj_abs3(p.offset)) > PROJ_COORD_LIMIT ||
           max(abs(m.uv_scale.x),abs(m.uv_scale.y)) > PROJ_COORD_LIMIT ||
           max(abs(m.uv_offset.x),abs(m.uv_offset.y)) > PROJ_COORD_LIMIT ||
           abs(m.normal_scale) > PROJ_COORD_LIMIT {
            return "extreme triplanar coordinates use CPU";
        }
        tri_count += 1;
        mat_limit = i+1;
    }
    if s.decals.len > PROJ_MAX_DECALS { return "too many WebGPU decals"; }
    var prev_receiver: i32 = -1;
    var run: i64 = 0;
    for &p in s.decals {
        if p.receiver < 0 || p.receiver >= s.instances.len || p.receiver < prev_receiver {
            return "unsorted or invalid WebGPU decal receiver";
        }
        if p.receiver == prev_receiver { run += 1; }
        else { prev_receiver = p.receiver; run = 1; }
        if run > PROJ_MAX_RECEIVER_DECALS { return "too many WebGPU decals on one receiver"; }
        let depth = max(p.ahead,p.behind);
        let radius2 = (0.25*length_sq(p.size)+depth*depth)*1.00001;
        if !is_finite(radius2) || p.size.x < PROJ_SCALE_MIN || p.size.y < PROJ_SCALE_MIN ||
           p.size.x > PROJ_COORD_LIMIT || p.size.y > PROJ_COORD_LIMIT ||
           depth > PROJ_COORD_LIMIT || peak(proj_abs3(p.center)) > PROJ_COORD_LIMIT {
            return "extreme decal projector bounds use CPU";
        }
    }
    if tri_count == 0 && s.decals.len == 0 { return ""; }
    var inst_count: i64 = 0;
    var obj_limit: i64 = 0;
    var di: i64 = 0;
    for &inst,obj in s.instances {
        let first = di;
        while di < s.decals.len && s.decals[di].receiver == obj { di += 1; }
        let has_decal = di > first;
        let obj_tri = s.materials[inst.material].projection.space == triplanar::Space.Object;
        if !has_decal && !obj_tri { continue; }
        let t = inst.transform;
        let sx = abs(t.scale.x);
        let sy = abs(t.scale.y);
        let sz = abs(t.scale.z);
        if peak(proj_abs3(t.translation)) > PROJ_COORD_LIMIT ||
           min(sx,min(sy,sz)) < PROJ_SCALE_MIN || max(sx,max(sy,sz)) > PROJ_COORD_LIMIT {
            return "extreme projection instance transform uses CPU";
        }
        inst_count += 1;
        obj_limit = obj+1;
    }
    let raw = 2+(mat_limit+3)/4+tri_count*2+(obj_limit+3)/4+inst_count*3+s.decals.len*9;
    let total = ((raw+3)/4)*4;
    if total/4 > PROJ_MAP_GROUPS {
        return "WebGPU projection metadata exceeds buffer limit";
    }
    ""
}

fn wgpu_pack_projections(s: const Scene&, maps: float4[>..]&) -> f32 {
    var mat_slots: i32[>..] = [];
    var tri_count: i64 = 0;
    var mat_limit: i64 = 0;
    for &m,i in s.materials {
        if m.projection.space == triplanar::Space.UV { continue; }
        tri_count += 1;
        mat_limit = i+1;
        mat_slots.resize(mat_limit,0);
        mat_slots[i] = tri_count as i32;
    }
    if tri_count == 0 && s.decals.len == 0 { return 0; }
    var obj_slots: i32[>..] = [];
    var inst_ids: i64[>..] = [];
    var decal_firsts: i64[>..] = [];
    var decal_counts: i64[>..] = [];
    var obj_limit: i64 = 0;
    var di: i64 = 0;
    for &inst,obj in s.instances {
        let first = di;
        while di < s.decals.len && s.decals[di].receiver == obj { di += 1; }
        let count = di-first;
        let obj_tri = s.materials[inst.material].projection.space == triplanar::Space.Object;
        if count == 0 && !obj_tri { continue; }
        inst_ids.push(obj);
        decal_firsts.push(first);
        decal_counts.push(count);
        obj_limit = obj+1;
        obj_slots.resize(obj_limit,0);
        obj_slots[obj] = inst_ids.len as i32;
    }
    let inst_count = inst_ids.len;
    let raw = 2+(mat_limit+3)/4+tri_count*2+(obj_limit+3)/4+inst_count*3+s.decals.len*9;
    let total = ((raw+3)/4)*4;
    let base = maps.len;
    maps.push(float4 { mat_limit,tri_count,obj_limit,inst_count });
    maps.push(float4 { s.decals.len,total,0,0 });
    proj_pack_table(maps,mat_slots);
    for &m in s.materials {
        let p .= m.projection;
        if p.space == triplanar::Space.UV { continue; }
        let sharp = if p.space == triplanar::Space.Object { -p.sharpness } else { p.sharpness };
        let sx: f32 = if p.x_color >= 0 { p.x_color+1 } else { 0 };
        let sy: f32 = if p.y_color >= 0 { p.y_color+1 } else { 0 };
        let sz: f32 = if p.z_color >= 0 { p.z_color+1 } else { 0 };
        maps.push(float4 { p.offset.x,p.offset.y,p.offset.z,p.tiles });
        maps.push(float4 { sharp,sx,sy,sz });
    }
    proj_pack_table(maps,obj_slots);
    for obj,k in inst_ids {
        let t = s.instances[obj].transform;
        let rot = normalize(t.rotation);
        maps.push(float4 { t.translation.x,t.translation.y,t.translation.z,decal_firsts[k] });
        maps.push(float4 { rot.x,rot.y,rot.z,rot.w });
        maps.push(float4 { t.scale.x,t.scale.y,t.scale.z,decal_counts[k] });
    }
    for &p in s.decals {
        let depth = max(p.ahead,p.behind);
        let radius2 = (0.25*length_sq(p.size)+depth*depth)*1.00001;
        let n = decal::axis(p.outward);
        let x = decal::axis(cross(decal::axis(p.up),n));
        let extent = max(depth,max(p.size.x,p.size.y));
        let allowance = min(0.0001*depth,0.000002*extent);
        let min_d = -p.behind-allowance;
        let max_d = p.ahead+allowance;
        let cos_cutoff = trig::cos(p.cutoff_deg*0.01745329252);
        let mask_code: f32 = if p.mask < 0 { 0 } else {
            let ch: i32 = match p.channel { Red => 0, Green => 1, Blue => 2, Alpha => 3 };
            (p.mask+1)*4+ch
        };
        let a .= p.paint;
        let cmap: f32 = if a.color_map < 0 { 0 } else { a.color_map+1 };
        let nmap: f32 = if a.normal_map < 0 { 0 } else { a.normal_map+1 };
        let dn = if a.normal_map < 0 { decal::axis(a.normal) } else { float3 { 0,0,1 } };
        let nmix: f32 = if a.normal_map < 0 && a.normal.x == 0 && a.normal.y == 0 { 0 } else { a.normal_mix };
        maps.push(float4 { p.center.x,p.center.y,p.center.z,radius2 });
        maps.push(float4 { n.x,n.y,n.z,min_d });
        maps.push(float4 { x.x,x.y,x.z,max_d });
        maps.push(float4 { p.size.x,p.size.y,cos_cutoff,p.edge });
        maps.push(float4 { p.opacity,mask_code,cmap,nmap });
        maps.push(float4 { a.color.x,a.color.y,a.color.z,a.color_mix });
        maps.push(float4 { a.emission.x,a.emission.y,a.emission.z,a.emission_mix });
        maps.push(float4 { a.roughness,a.roughness_mix,a.metallic,a.metallic_mix });
        maps.push(float4 { dn.x,dn.y,dn.z,nmix });
    }
    while ((maps.len-base)&3) != 0 { maps.push(float4_0); }
    assert(maps.len-base == total);
    base
}
