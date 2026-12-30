namespace triplanar;
import .baker;

// Freeze the entire projection at the current object transform. Bake
// linear multipliers and leave the material factors and vertex tint live.
fn bake(s: Scene&, instance_id: i64, width: i64 = 512, height: i64 = 512,
        padding: i64 = 4, uv_set: u8 = 0) -> const u8[:] {
    if instance_id < 0 || instance_id >= s.instances.len { return "unknown triplanar instance"; }
    let item = s.instances[instance_id];
    if item.material < 0 || item.material >= s.materials.len { return "unknown triplanar material"; }
    var m = s.materials[item.material];
    let a = m.projection;
    if a.space == Space.UV { return "no active triplanar projection"; }
    let issue = check(m,s.textures.len);
    if issue.len > 0 { return issue; }
    let color = m.texture >= 0 || a.x_color >= 0 || a.y_color >= 0 || a.z_color >= 0;
    let orm = m.metallic_roughness_texture >= 0;
    let c = baker::Channels { color,m.emission_texture >= 0,orm,orm,m.occlusion_texture >= 0,m.normal_texture >= 0 };
    m.projection = Mapping {};
    let cfg = baker::Settings { width,height,padding,uv_set,c };
    return baker::bake_with(s,instance_id,cfg,m) { scene,pt,raw => raw };
}
