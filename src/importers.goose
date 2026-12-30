// Static, project-local readers. Compile a descriptor table and a Goose
// callback into a film. No runtime loading or global mutable registry.
namespace importer;
import .inspect;
import .format_path;
import .image_png;
import json;

struct Reader {
    name: const u8[:],
    suffixes: const u8[:][..8],
    options: const u8[:][..16] = [],
    features: const u8[:][..16] = [],
}

struct Settings {
    options: const u8[:][..16] = [], // key=value
    require: const u8[:][..16] = [],
}

struct File {
    reader: const u8[:], path: const u8[:], bytes: const u8[:],
    settings: Settings, geometry_only: bool,
}

root struct Result {
    error: u8[>..] = [], line: i64 = 0,
    related: u8[>..] = [], // JSON string list, excluding brackets
    observed: u8[>..] = [], // parallel list of byte counts and checksums, or null
}

fn native(path: const u8[:]) -> bool {
    file_format::has_suffix(path,".obj") || file_format::has_suffix(path,".gltf") ||
    file_format::has_suffix(path,".glb")
}

fn tag(name: const u8[:]) -> bool {
    if name.len == 0 { return false; }
    for ch in name {
        if !ascii::is_alpha(ch) && !(ch >= '0' && ch <= '9') && ch != '-' && ch != '_' { return false; }
    }
    true
}

fn contains(list: const u8[:][:], key: const u8[:]) -> bool {
    for name in list { if key == name { return true; } }
    false
}

fn check_tags(list: const u8[:][:]) -> bool {
    for name,i in list { if !tag(name) || contains(list[..i],name) { return false; } }
    true
}

fn check(readers: const Reader[:]) -> const u8[:] {
    for &reader,i in readers {
        if !tag(reader.name) || reader.suffixes.len == 0 ||
           !check_tags(reader.options) || !check_tags(reader.features) {
            return "invalid input reader name, suffix list, features or options";
        }
        for ext,j in reader.suffixes {
            if ext.len < 2 || ext[0] != '.' || !tag(ext[1..]) { return "expected a lowercase .suffix"; }
            for c in ext { if c >= 'A' && c <= 'Z' { return "reader suffix must be lowercase"; } }
            if native(ext) || contains(reader.suffixes[..j],ext) { return "duplicate or reserved reader suffix"; }
            for &earlier in readers[..i] {
                if earlier.name == reader.name || contains(earlier.suffixes[..],ext) {
                    return "duplicate reader name or suffix";
                }
            }
        }
    }
    return "";
}

fn strings(out: u8[>..]&, list: const u8[:][:]) {
    out.push('[');
    for name,i in list {
        if i > 0 { out.push(','); }
        json::format_string(out,name);
    }
    out.push(']');
}

fn describe(readers: const Reader[:]) {
    var out: u8[>..] = [];
    out.append("{\"version\":1,\"readers\":[");
    for &reader,i in readers {
        if i > 0 { out.push(','); }
        out.append("{\"name\":");
        json::format_string(out,reader.name);
        out.append(",\"suffixes\":");
        strings(out,reader.suffixes[..]);
        out.append(",\"options\":");
        strings(out,reader.options[..]);
        out.append(",\"features\":");
        strings(out,reader.features[..]);
        out.push('}');
    }
    out.append("]}");
    print(out);
}

fn option(file: const File&, key: const u8[:], fallback: const u8[:] = "") -> const u8[:] {
    for pair in file.settings.options {
        let name,value,ok = split_once(pair,'=');
        if ok && name == key { return value; }
    }
    fallback
}

fn related_path(result: Result&, path: const u8[:]) {
    if result.related.len > 0 {
        result.related.push(',');
        result.observed.push(',');
    }
    json::format_string(result.related,path);
}

// Existing path-only readers can still report files. A manifest build
// repeats discovery exports once it has a snapshot of these paths.
fn dependency(result: Result&, path: const u8[:]) {
    related_path(result,path);
    result.observed.append("null");
}

// Fingerprint the borrowed bytes now, before the reader reuses its buffer.
// Never reopen the path here. It may have changed since read_file.
fn dependency(result: Result&, path: const u8[:], bytes: const u8[:]) {
    related_path(result,path);
    let table = png::crc_table();
    format(result.observed,"[",bytes.len,",",png::crc32(bytes,table),",",png::adler(bytes),"]");
}

fn problem(result: Result&, path: const u8[:], reader: const u8[:], reason: const u8[:]) -> bool {
    format(result.error,path," [",reader,"] ");
    if result.line > 0 { format(result.error,"line ",result.line," "); }
    result.error.append(reason);
    false
}

fn config(reader: const Reader&, settings: const Settings&) -> const u8[:] {
    for feature in settings.require {
        if !contains(reader.features[..],feature) { return "required input feature unavailable"; }
    }
    for pair,i in settings.options {
        let key,value,ok = split_once(pair,'=');
        if !ok || value.len == 0 || !contains(reader.options[..],key) { return "unknown reader option or missing value"; }
        for other in settings.options[..i] {
            let name,_,_ = split_once(other,'=');
            if name == key { return "duplicate reader option"; }
        }
    }
    return "";
}

fn decode<Read>(model: Scene&, path: const u8[:], readers: const Reader[:], result: Result&,
                settings: Settings, geometry_only: bool) -> bool {
    result.error.clear();
    result.related.clear();
    result.observed.clear();
    result.line = 0;
    let bad = check(readers);
    if bad.len > 0 { return problem(result,path,"registry",bad); }
    if native(path) {
        if settings.options.len+settings.require.len > 0 {
            return problem(result,path,"built-in","reader settings require a custom format");
        }
        let issue = ::read_model_file(model,path,!geometry_only);
        if issue.len > 0 { return problem(result,path,"built-in",issue); }
        return true;
    }
    for &reader in readers {
        for ext in reader.suffixes {
            if !file_format::has_suffix(path,ext) { continue; }
            let bad_options = config(reader,settings);
            if bad_options.len > 0 { return problem(result,path,reader.name,bad_options); }
            var data: u8[>..] = [];
            if !read_file(path,data) { return problem(result,path,reader.name,"unable to read input file"); }
            let file = File { reader.name,path,data[..],settings,geometry_only };
            let issue = Read(model,file,result);
            if issue.len > 0 { return problem(result,path,reader.name,issue); }
            let invalid = ::validate(model);
            if invalid.len > 0 { return problem(result,path,reader.name,invalid); }
            if model.nodes.len > 0 {
                let hierarchy = asset::resolve_nodes(model,true);
                if hierarchy.len > 0 { return problem(result,path,reader.name,hierarchy); }
            }
            return true;
        }
    }
    return problem(result,path,"registry","unregistered input suffix");
}

// Preserve the reader name even for failures after a successful decode,
// such as a singular transform encountered while flattening a mesh.
fn source_name(path: const u8[:], readers: const Reader[:]) -> const u8[:] {
    for &reader in readers {
        for ext in reader.suffixes {
            if file_format::has_suffix(path,ext) { return reader.name; }
        }
    }
    "built-in"
}

fn load_scene<Read>(scene: Scene&, path: const u8[:], readers: const Reader[:],
                    result: Result&, settings: Settings = Settings {}) -> bool {
    var model = Scene {};
    if !decode(model,path,readers,result,settings,false,Read) { return false; }
    let issue = ::apply_model(scene,model);
    if issue.len > 0 { return problem(result,path,source_name(path,readers),issue); }
    true
}

fn load_mesh<Read>(mesh: Mesh&, path: const u8[:], readers: const Reader[:],
                   result: Result&, settings: Settings = Settings {}) -> bool {
    var model = Scene {};
    if !decode(model,path,readers,result,settings,true,Read) { return false; }
    let issue = ::flatten_model(mesh,model);
    if issue.len > 0 { return problem(result,path,source_name(path,readers),issue); }
    true
}

fn unavailable(model: Scene&, file: const File&, result: Result&) -> const u8[:] {
    return "no project readers registered";
}
