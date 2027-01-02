namespace asset;
import .asset_buffers;
import dictionary;

fn looks_table(item: json::Node?) -> json::Node? {
    json::member(json::member(item,"extensions"),"KHR_materials_variants")
}

fn read_variant_names(s: Scene&, root: json::Node&, required: bool) -> const u8[:] {
    let ext = looks_table(root);
    if !ext && !required { return ""; }
    let list = json::member(ext,"variants");
    if array_len(list) <= 0 { return "missing glTF variant names"; }
    var seen = dictionary<const u8[:],i32> {};
    var item = array_first(list);
    while item {
        let label,ok = json::as_string(json::member(item,"name"));
        if !ok || label.len == 0 || !events::valid_text(label) { return "invalid variant name"; }
        if !seen.insert(label,s.variant_names.len as i32) { return "duplicate variant name"; }
        s.variant_names.push(LookName { s.look_text.len,label.len });
        s.look_text.append(label);
        item .= item.next;
    }
    ""
}

// Resolve a glTF mapping once per primitive, before an implicit material
// can be confused with a named source slot. Validate overrides' maps too.
fn read_mappings(s: Scene&, item: json::Node&, materials: i64, primitive: i64,
                 uv0: i64, uv1: i64) -> i32,const u8[:] {
    let ext = looks_table(item);
    if !ext { return -1,""; }
    let list = json::member(ext,"mappings");
    if array_len(list) <= 0 { return -1,"missing glTF variant mappings"; }
    var group = array_first(list);
    var head: i32 = -1;
    var seen = dictionary<i64,i32> {};
    while group {
        let mat = integer(json::member(group,"material"));
        if mat < 0 || mat >= materials { return -1,"invalid glTF variant material"; }
        for slot in MAP_SLOTS {
            let m .= s.materials[mat];
            if map_texture(m,slot) < 0 { continue; }
            let selected = map_uv(m,slot);
            if (selected == 0 && uv0 < 0) || (selected == 1 && uv1 < 0) {
                return -1,missing_uv(mat,primitive,selected);
            }
        }
        let ids = json::member(group,"variants");
        if array_len(ids) <= 0 { return -1,"empty glTF variant mapping"; }
        var id = array_first(ids);
        while id {
            let index = integer(id);
            if index < 0 || index >= s.variant_names.len { return -1,"invalid glTF variant index"; }
            if !seen.insert(index,mat as i32) { return -1,"duplicate primitive variant"; }
            s.variant_maps.push(VariantMap { index as i32,mat as i32,head });
            head = (s.variant_maps.len-1) as i32;
            id .= id.next;
        }
        group .= group.next;
    }
    return head,"";
}

struct LookKey { mesh: i32, material: i32, mapping: i32, tangent: i32, tail: i64 = -1 }
fn hash(k: LookKey) -> u64 {
    let look = hash_combine(hash_combine(::hash(k.mesh),::hash(k.material)),hash_combine(::hash(k.mapping),::hash(k.tangent)));
    hash_combine(look,::hash(k.tail))
}

fn write_mappings(out: u8[>..]&, s: const Scene&, head: i32) {
    if head < 0 { return; }
    var list: i32[>..] = [];
    var at = head;
    while at >= 0 {
        list.push(at);
        at = s.variant_maps[at].next;
    }
    out.append(",\"extensions\":{\"KHR_materials_variants\":{\"mappings\":[");
    for i in list.len {
        let entry = s.variant_maps[list[list.len-i-1]];
        if i > 0 { out.push(','); }
        format(out,"{\"material\":",entry.material,",\"variants\":[",entry.variant,"]}");
    }
    out.append("]}}");
}

fn write_variant_names(out: u8[>..]&, s: const Scene&) {
    if s.variant_names.len == 0 { return; }
    out.append("\"KHR_materials_variants\":{\"variants\":[");
    for entry,i in s.variant_names {
        if i > 0 { out.push(','); }
        out.append("{\"name\":");
        json::format_string(out,looks::text(s,entry));
        out.push('}');
    }
    out.append("]}");
}
