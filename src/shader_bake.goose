namespace shader;
import .shader_eval;
import .baker;

// Bake selected outputs and use the original material for the others.
// No camera direction is invented for eye-dependent channels.
fn paint(s: const Scene&, pt: baker::Point, var raw: baker::Maps) -> baker::Maps {
    let m .= s.materials[s.instances[pt.instance_id].material];
    let source = texture::from_maps(s,m,pt.surface.uv,pt.surface.p,pt.surface.uv1);
    let sample = shade(s,m.shader_id,pt.surface,float3_0,source);
    raw.color = sample.albedo;
    raw.roughness = sample.roughness;
    raw.metallic = sample.metallic;
    raw.emission = sample.emission;
    raw
}

fn bake(s: Scene&, instance_id: i64, cfg: baker::Settings = baker::Settings {}) -> const u8[:] {
    let index,missing = binding(s,instance_id);
    if missing.len > 0 { return missing; }
    let problem = validate(s);
    if problem.len > 0 { return problem; }
    let p = s.shader_programs[s.shader_bindings[index].program];
    let o = p.outputs;
    let c = cfg.channels;
    let choices = [c.color,c.roughness,c.metallic,c.emission];
    for id,i in [o.color,o.roughness,o.metallic,o.emission] {
        if id < 0 || !choices[i] { continue; }
        let node = s.shader_operations[p.start+id];
        if (node.flags & EYE) != 0 {
            if i == 0 { return issue(node.source,"base color depends on view direction"); }
            if i == 1 { return issue(node.source,"roughness depends on view direction"); }
            if i == 2 { return issue(node.source,"metallic depends on view direction"); }
            return issue(node.source,"emission depends on view direction");
        }
    }
    var m = s.materials[s.instances[instance_id].material];
    m.shader_id = -1;
    if c.color { m.albedo = float3_1; }
    if c.roughness { m.roughness = 1; }
    if c.metallic { m.metallic = 1; }
    if c.emission { m.emission = float3_1; }
    baker::bake_with(s,instance_id,cfg,m,paint)
}

// An explicit choice for a core glTF consumer. Retain the original
// factors and texture slots without sampling any graph operation.
fn fallback(s: Scene&, instance_id: i64) -> const u8[:] {
    let index,missing = binding(s,instance_id);
    if missing.len > 0 { return missing; }
    let item = s.instances[instance_id];
    if item.original >= 0 { return "reset the active variant before removing a shader"; }
    var m = s.materials[item.material];
    m.shader_id = -1;
    atlas::bind_material(s,instance_id,m);
    ""
}
