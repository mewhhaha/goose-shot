// Static and animated glTF cost checks before atomic publication.
namespace cost;
import .asset_gltf;
import .file_info;
import .format_path;

struct Check {
    profile: const u8[:] = "", budgets: const u8[:] = "",
    level: const u8[:] = "LOD0", strict: bool = false,
}

let N = 12;
let names: const u8[:][N] = [
    "unique_vertices","unique_triangles","instance_vertices","instance_triangles",
    "instances","primitives","materials","geometry_bytes","images",
    "encoded_texture_bytes","decoded_texture_bytes","encoded_bytes"
];

struct Contributor {
    kind: const u8[:] = "", id: i64 = -1, value: i64 = 0,
}

struct Totals {
    values: i64[N] = [0;N],
    largest: Contributor[N] = [Contributor {};N],
}

fn add(t: Totals&, index: i64, value: i64, kind: const u8[:], id: i64) {
    t.values[index] += value;
    if value > t.largest[index].value { t.largest[index] = Contributor { kind,id,value }; }
}

fn totals(s: const Scene&, stats: const asset::ExportCosts&, bytes: i64) -> Totals {
    var t = Totals {};
    for mesh,i in stats.meshes {
        let r = s.meshes[i];
        add(t,0,r.vertex_count,"mesh",i);
        add(t,1,r.face_count,"mesh",i);
        add(t,2,r.vertex_count*mesh.placements,"mesh",i);
        add(t,3,r.face_count*mesh.placements,"mesh",i);
        add(t,4,mesh.placements,"mesh",i);
        add(t,5,mesh.primitives,"mesh",i);
        add(t,7,mesh.bytes,"mesh",i);
        add(t,11,mesh.bytes,"mesh",i);
    }
    for i in s.materials.len { add(t,6,1,"material",i); }
    for image,i in stats.images {
        add(t,8,1,"image",i);
        add(t,9,image.bytes,"image",i);
        add(t,10,image.width*image.height*4,"image",i);
        add(t,11,image.bytes,"image",i);
    }
    // Container, alignment, animation channels and any base64 expansion.
    add(t,11,bytes-t.values[11],"overhead",0);
    t
}

fn read_limits(limits: i64[N]&, check: Check) -> const u8[:] {
    if check.budgets.len == 0 && check.profile.len == 0 && !check.strict { return ""; }
    if check.budgets.len == 0 || check.profile.len == 0 { return "supply both --budgets FILE and --profile NAME"; }
    var bytes: u8[>..] = [];
    if !read_file(check.budgets,bytes) { return "unable to read asset budgets"; }
    var doc: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    // A named profile can use "extras" like any other JSON key.
    let root = asset::gltf_json(bytes,doc,decoded,false);
    guard root else { return "invalid asset budgets JSON"; }
    var key = root.first;
    var saw_version = false;
    var saw_profiles = false;
    while key {
        if key.key == "version" && !saw_version { saw_version = true; }
        else if key.key == "profiles" && !saw_profiles { saw_profiles = true; }
        else { return "duplicate or unknown budget document key"; }
        key .= key.next;
    }
    let profiles = json::member(root,"profiles");
    if asset::integer(json::member(root,"version")) != 1 || !asset::object(profiles) {
        return "expected version 1 asset budgets with named profiles";
    }
    guard profiles else { return "missing budget profiles"; }
    var found = false;
    var candidate = profiles.first;
    while candidate {
        if candidate.key == check.profile {
            if found { return "duplicate asset budget profile"; }
            found = true;
            if !asset::object(candidate) || !candidate.first { return "expected nonempty asset budget profile"; }
            var field = candidate.first;
            while field {
                var index = -1;
                for name,i in names { if name == field.key { index = i; } }
                if index < 0 { return "unknown asset budget metric"; }
                if limits[index] >= 0 { return "duplicate asset budget metric"; }
                match field.val {
                    Int x => {
                        if x.v < 0 { return "asset limits must be nonnegative integers"; }
                        limits[index] = x.v;
                    },
                    _ => { return "asset limits must be nonnegative integers"; },
                }
                field .= field.next;
            }
        }
        candidate .= candidate.next;
    }
    if !found { return "unknown asset budget profile"; }
    return "";
}

fn report(out: u8[>..]&, s: const Scene&, stats: const asset::ExportCosts&, bytes: i64,
          check: Check, limits: const i64[N]&) -> bool {
    let t = totals(s,stats,bytes);
    out.append("{\"version\":1,\"profile\":");
    json::format_string(out,check.profile);
    out.append(",\"level\":");
    json::format_string(out,check.level);
    format(out,",\"strict\":",check.strict,",\"texture_estimate\":\"RGBA8, no mipmaps\",\"totals\":{");
    for name,i in names {
        if i > 0 { out.push(','); }
        format(out,"\"",name,"\":",t.values[i]);
    }
    out.append("},\"meshes\":[");
    for m,i in stats.meshes {
        if i > 0 { out.push(','); }
        let r = s.meshes[i];
        format(out,"{\"mesh\":",i,",\"vertices\":",r.vertex_count,",\"triangles\":",r.face_count,
               ",\"instances\":",m.placements,",\"primitives\":",m.primitives,",\"geometry_bytes\":",m.bytes,"}");
    }
    out.append("],\"images\":[");
    for img,i in stats.images {
        if i > 0 { out.push(','); }
        format(out,"{\"image\":",i,",\"texture\":",img.id,",\"srgb\":",img.srgb,
               ",\"width\":",img.width,",\"height\":",img.height,",\"encoded_bytes\":",img.bytes,
               ",\"decoded_bytes\":",img.width*img.height*4,"}");
    }
    out.append("],\"limits\":{");
    var comma = false;
    for name,i in names {
        if limits[i] < 0 { continue; }
        if comma { out.push(','); }
        comma = true;
        format(out,"\"",name,"\":",limits[i]);
    }
    out.append("},\"violations\":[");
    var exceeded = false;
    for name,i in names {
        if limits[i] < 0 || t.values[i] <= limits[i] { continue; }
        if exceeded { out.push(','); }
        exceeded = true;
        let c = t.largest[i];
        format(out,"{\"metric\":\"",name,"\",\"limit\":",limits[i],",\"measured\":",t.values[i],
               ",\"largest\":{\"kind\":\"",c.kind,"\",\"index\":",c.id,",\"value\":",c.value,"}}");
        write_stderr(str("goose-shot: ",check.profile," ",check.level," ",name," ",t.values[i],
                         " > ",limits[i]," (largest ",c.kind," ",c.id," contributes ",c.value,")\n"));
    }
    format(out,"],\"within_budget\":",!exceeded,"}\n");
    !exceeded
}

fn overlap(a: const u8[:], b: const u8[:]) -> bool {
    if b.len == 0 { return false; }
    var left: i64[6] = [0;6];
    var right: i64[6] = [0;6];
    a == b || (wt_stat(a,left) != 0 && wt_stat(b,right) != 0 && left[4] == right[4] && left[5] == right[5])
}

// A strict failure writes a report and leaves the previous model untouched.
fn save(s: const Scene&, model: const u8[:], path: const u8[:], check: Check = Check {},
        times: const f32[:] = [], poses: const Transform[:] = [], materials: MaterialKeys = MaterialKeys {}) -> const u8[:] {
    let glb = file_format::has_suffix(model,".glb");
    if !glb && !file_format::has_suffix(model,".gltf") { return "asset budgets require GLB or glTF"; }
    if !file_format::has_suffix(path,".json") || !regular_or_missing(path) || !regular_or_missing(model) ||
       overlap(path,model) || overlap(path,check.budgets) || overlap(model,check.budgets) {
        return "choose distinct files for model, asset report (.json) and budgets";
    }
    if check.level.len == 0 || !events::valid_text(check.level) || !events::valid_text(check.profile) {
        return "invalid level or profile name";
    }
    var limits: i64[N] = [-1; N];
    let invalid = read_limits(limits,check);
    if invalid.len > 0 { return invalid; }
    let issue = asset::check_scene(s);
    if issue.len > 0 { return issue; }
    var targets: asset::TransformTarget[>..] = [];
    if times.len != 0 || poses.len != 0 {
        let err = asset::transform_targets(s,times,poses,targets,true,materials.targets.len > 0);
        if err.len > 0 { return err; }
    }
    var data: u8[>..] = [];
    var stats = asset::ExportCosts { enabled: true };
    let clip = asset::TransformClip { times,poses,targets[..],"",materials };
    let problem = asset::encode_document(data,s,glb,clip,stats);
    if problem.len > 0 { return problem; }
    var text: u8[>..] = [];
    let ok = report(text,s,stats,data.len,check,limits);
    if !write_file_atomic(path,text) { return "unable to write asset cost report"; }
    if !ok && check.strict { return "asset budget exceeded"; }
    if !write_file_atomic(model,data) { return "unable to write model file"; }
    return "";
}
