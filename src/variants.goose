// Primitive overrides are immutable, backwards-linked lists. Imported
// instances of a shared primitive keep the same map, even across poses.
import .types;
import .events;
import dictionary;

fn hash(entry: VariantMap) -> u64 {
    hash_combine(hash_combine(::hash(entry.variant),::hash(entry.material)),::hash(entry.next))
}

fn looks::text(s: const Scene&, entry: LookName) -> const u8[:] {
    if entry.offset < 0 || entry.offset > s.look_text.len ||
       entry.size < 0 || entry.size > s.look_text.len-entry.offset { return ""; }
    s.look_text[entry.offset..entry.offset+entry.size]
}

fn material_name(s: const Scene&, index: i64) -> const u8[:] {
    if index < 0 || index >= s.material_names.len { return ""; }
    looks::text(s,s.material_names[index])
}

fn name_material(s: Scene&, index: i64, name: const u8[:]) -> const u8[:] {
    if index < 0 || index >= s.materials.len { return "unknown material index"; }
    if !events::valid_text(name) { return "invalid material name"; }
    if index >= s.material_names.len { s.material_names.resize(index+1,LookName {}); }
    s.material_names[index] = LookName { s.look_text.len,name.len };
    s.look_text.append(name);
    ""
}

fn variant_name(s: const Scene&, index: i64) -> const u8[:] {
    if index < 0 || index >= s.variant_names.len { return ""; }
    looks::text(s,s.variant_names[index])
}

fn looks::find(s: const Scene&, name: const u8[:]) -> i32 {
    for entry,i in s.variant_names {
        if looks::text(s,entry) == name { return i as i32; }
    }
    -1
}

fn add_variant(s: Scene&, name: const u8[:]) -> const u8[:] {
    if name.len == 0 || !events::valid_text(name) { return "invalid variant name"; }
    if looks::find(s,name) >= 0 { return "duplicate variant name"; }
    s.variant_names.push(LookName { s.look_text.len,name.len });
    s.look_text.append(name);
    ""
}

// Add a single override without disturbing other placements of the mesh.
fn bind_variant(s: Scene&, primitive: i64, name: const u8[:], material: i32) -> const u8[:] {
    if primitive < 0 || primitive >= s.instances.len { return "unknown variant primitive"; }
    if material < 0 || material >= s.materials.len { return "unknown variant material"; }
    if s.materials[material].projection.space != triplanar::Space.UV { return "bake the projection before assigning a variant"; }
    if s.materials[material].shader_id >= 0 { return "bake the shader before assigning a variant"; }
    if s.materials[material].wear_layer >= 0 { return "bake wear before assigning a variant"; }
    let id = looks::find(s,name);
    if id < 0 { return "unknown variant name"; }
    let head = s.instances[primitive].mapping;
    var at = head;
    while at >= 0 {
        if at >= s.variant_maps.len || s.variant_maps[at].next >= at { return "invalid variant list"; }
        if s.variant_maps[at].variant == id { return "duplicate primitive variant"; }
        at = s.variant_maps[at].next;
    }
    s.instances[primitive].mapping = s.variant_maps.len as i32;
    s.variant_maps.push(VariantMap { id,material,head });
    ""
}

// Export always uses the original binding. Previewing a second look first
// restores the original on every primitive that has no override in it.
fn looks::original(item: Instance) -> i32 {
    if item.original >= 0 { item.original } else { item.material }
}

fn select_variant(s: Scene&, name: const u8[:]) -> const u8[:] {
    let id = if name.len == 0 { -1 } else { looks::find(s,name) };
    if id < 0 && name.len > 0 { return "unknown variant name"; }
    let issue = looks::validate(s);
    if issue.len != 0 { return issue; }
    for &item in s.instances {
        item.material = looks::original(item);
        item.original = -1;
        if id < 0 { continue; }
        var at = item.mapping;
        while at >= 0 {
            let entry = s.variant_maps[at];
            if entry.variant == id {
                item.original = item.material;
                item.material = entry.material;
                break;
            }
            at = entry.next;
        }
    }
    ""
}

fn looks::validate(s: const Scene&) -> const u8[:] {
    if s.material_names.len > s.materials.len { return "invalid material name table"; }
    for entry in s.material_names {
        let label = text(s,entry);
        if label.len != entry.size || !events::valid_text(label) { return "invalid material name"; }
    }
    var labels = dictionary<const u8[:],i32> {};
    for entry,i in s.variant_names {
        let name = text(s,entry);
        if name.len == 0 || !events::valid_text(name) { return "invalid variant name"; }
        if !labels.insert(name,i as i32) { return "duplicate variant name"; }
    }
    for entry,i in s.variant_maps {
        if entry.next < -1 || entry.next >= i || entry.variant < 0 || entry.variant >= s.variant_names.len {
            return "invalid variant list";
        }
        if entry.material < 0 || entry.material >= s.materials.len { return "unknown variant material"; }
        if s.materials[entry.material].projection.space != triplanar::Space.UV { return "bake the projection before assigning a variant"; }
        if s.materials[entry.material].shader_id >= 0 { return "bake the shader before assigning a variant"; }
        if s.materials[entry.material].wear_layer >= 0 { return "bake wear before assigning a variant"; }
    }
    var seen: i32[>..] = [];
    var checked: bool[>..] = [];
    seen.resize(s.variant_names.len,-1);
    checked.resize(s.variant_maps.len,false);
    for item in s.instances {
        if item.material < 0 || item.material >= s.materials.len { return "invalid mesh or material index"; }
        if item.original < -1 || item.original >= s.materials.len { return "invalid default material"; }
        let head = item.mapping;
        if head < -1 || head >= s.variant_maps.len { return "invalid variant list"; }
        if head < 0 || checked[head] { continue; }
        checked[head] = true;
        var at = head;
        while at >= 0 {
            let entry = s.variant_maps[at];
            if seen[entry.variant] == head { return "duplicate primitive variant"; }
            seen[entry.variant] = head;
            at = entry.next;
        }
    }
    ""
}
