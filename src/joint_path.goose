// Joint names can repeat under different parents. A leading slash selects
// an absolute path, with JSON Pointer escapes for literal '/' and '~'.
namespace joint_path;
import .rig;

fn component(name: const u8[:], path: const u8[:]) -> bool {
    var i = 0;
    for c in name {
        if i >= path.len { return false; }
        if c == '/' || c == '~' {
            let code = if c == '/' { '1' } else { '0' };
            if path[i] != '~' || i+1 >= path.len || path[i+1] != code { return false; }
            i++;
        } else if c != path[i] { return false; }
        i++;
    }
    i == path.len
}

fn matches<Source>(s: const Source&, names: const u8[:][:], var id: i32,
           path: const u8[:]) -> bool {
    if path[0] != '/' { return names[id] == path; }
    var end = path.len;
    while end > 0 && id >= 0 {
        var first = end;
        while first > 0 && path[first-1] != '/' { first--; }
        if first == 0 || !component(names[id],path[first..end]) { return false; }
        end = first-1;
        id = s.joints[id].parent;
    }
    end == 0 && id == -1
}

// -1 means missing or an invalid name table. -2 means ambiguous.
fn find<Source>(s: const Source&, names: const u8[:][:], path: const u8[:]) -> i32 {
    if names.len != s.joints.len || path.len == 0 { return -1; }
    var found: i32 = -1;
    for i in names.len {
        if matches(s,names,i as i32,path) {
            if found >= 0 { return -2; }
            found = i as i32;
        }
    }
    found
}

fn write<Source>(out: u8[>..]&, s: const Source&, names: const u8[:][:], var id: i32) -> bool {
    if id < 0 || id >= s.joints.len || names.len != s.joints.len { return false; }
    var chain: i32[>..] = [];
    while id >= 0 {
        chain.push(id);
        id = s.joints[id].parent;
    }
    out.clear();
    for i in chain.len {
        out.push('/');
        for c in names[chain[chain.len-i-1]] {
            if c == '~' { out.append("~0"); }
            else if c == '/' { out.append("~1"); }
            else { out.push(c); }
        }
    }
    true
}
