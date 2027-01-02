// Optional WebGPU transmission metadata appended to the maps buffer in
// four-vec4 blocks. Keeps opaque scenes at zero extra upload and lets
// cfg.data[4].w carry the numeric f32 base offset (0 when absent).
namespace gpu_preview;
import .gpu_graph;

fn optics_active(s: const Scene&) -> bool {
    for &m in s.materials {
        if m.transmission > 0 { return true; }
    }
    false
}

fn optics_limits(m: const Material&) -> const u8[:] {
    if m.alpha_blend { return "alpha blending uses CPU"; }
    if m.thickness > 0 { return "material volumes use CPU"; }
    ""
}

// Append one vec4f per material (transmission, transmission_texture slot,
// ior, flags: bit 0 rough_transmission, bit 1 thin sheet thickness == 0)
// and zero-pad the appended section to a multiple of four vec4fs.
fn wgpu_optics(s: const Scene&, maps: float4[>..]&) -> f32 {
    if !optics_active(s) { return 0; }
    let base = maps.len;
    for &m in s.materials {
        let flags: f32 = (if m.rough_transmission { 1.0 } else { 0.0 }) +
                         (if m.thickness == 0 { 2.0 } else { 0.0 });
        maps.push(float4 {
            m.transmission,
            map_slot(m.transmission_texture, m.uv_sets.transmission),
            m.ior,
            flags,
        });
    }
    let extra = (4 - (s.materials.len % 4)) % 4;
    for i in extra { maps.push(float4_0); }
    base
}
