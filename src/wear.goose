namespace wear;
import .baker;

// Clone only the binding. Both source materials and all source images
// remain available to other placements, including unmodified props.
fn bind(s: Scene&, instance_id: i64, exposed: i32, mask: Mask) -> const u8[:] {
    if instance_id < 0 || instance_id >= s.instances.len { return "unknown wear instance"; }
    let item = s.instances[instance_id];
    if item.original >= 0 { return "reset the active variant before applying wear"; }
    let layer = Layer { instance_id,item.material,exposed,mask };
    let err = check_layer(s,instance_id,layer);
    if err.len > 0 { return err; }
    var m = s.materials[item.material];
    m.wear_layer = s.wear_layers.len as i32;
    s.wear_layers.push(layer);
    let id = atlas::copy_material(s,item.material,m);
    s.instances[instance_id].material = id;
    ""
}

// Bake just the mixed channels. Vertex colors (including the mask)
// remain available on the mesh, so do not premultiply them into color.
fn evaluate(s: const Scene&, pt: baker::Point, var raw: baker::Maps) -> baker::Maps {
    let m .= s.materials[s.instances[pt.instance_id].material];
    let mixed = shade(s,m,pt.surface);
    raw.color = mixed.albedo;
    raw.roughness = mixed.roughness;
    raw.metallic = mixed.metallic;
    raw
}

fn bake(s: Scene&, instance_id: i64, width: i64 = 512, height: i64 = 512,
        padding: i64 = 4, uv_set: u8 = 0) -> const u8[:] {
    if instance_id < 0 || instance_id >= s.instances.len { return "unknown wear instance"; }
    let item = s.instances[instance_id];
    if item.original >= 0 { return "reset the active variant before baking wear"; }
    if item.material < 0 || item.material >= s.materials.len { return "unknown wear material"; }
    var m = s.materials[item.material];
    if m.wear_layer < 0 { return "this instance has no wear layer"; }
    m.wear_layer = -1;
    m.albedo = float3_1;
    m.roughness = 1;
    m.metallic = 1;
    let settings = baker::Settings { width,height,padding,uv_set,baker::Channels { emission:false } };
    baker::bake_with(s,instance_id,settings,m,evaluate)
}
