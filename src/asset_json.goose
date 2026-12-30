// Read a glTF document using Goose's JSON scanner. The root must be an
// object. Reuse the caller's node and string buffers, including on error.
// Returning a growable diagnostic alongside a Node? through json::parse
// would enable relocation lookups on every memory access in goosew -35,
// even in unrelated render loops.
namespace asset;
import json;

struct Container { index: i64, last: i64, count: i64, object: bool }

fn gltf_json(text: const u8[:], doc: json::Node[>..]&, decoded: u8[>..]&,
             preserve_extras: bool = true) -> json::Node? {
    var r = json::reader(text);
    if json::peek(r) != '{' { return null; }
    r.pos += 1;
    let start = doc.len;
    doc.push(json::Node { null, null, "", json::Value.Null });
    var stack: Container[>..<] = [];
    stack.push(Container { start, -1, 0, true });
    while stack.len > 0 {
        let i = stack.len-1;
        let parent = stack[i];
        let end: u8 = if parent.object { '}' } else { ']' };
        let next = json::peek(r);
        if next == end {
            r.pos += 1;
            doc[parent.index].val = if parent.object { json::Value.Obj { parent.count } }
                                    else { json::Value.Arr { parent.count } };
            stack.pop();
            continue;
        }
        if parent.count != 0 {
            if next != ',' { return null; }
            r.pos += 1;
        }
        let name = if parent.object { json::read_string(r,decoded) } else { "" };
        if parent.object {
            if json::peek(r) != ':' { return null; }
            r.pos += 1;
        }
        let ch = json::peek(r);
        // Retain application metadata as a validated JSON slice, including
        // exact integer spelling. It is opaque to the model reader.
        let opaque = preserve_extras && name == "extras";
        let nested = !opaque && (ch == '{' || ch == '[');
        var val = json::Value.Null;
        if opaque {
            let at = r.pos;
            json::skip(r);
            val = json::Value.Str { text[at..r.pos] };
        } else if nested { r.pos += 1; }
        else if ch == '"' { val = json::Value.Str { json::read_string(r,decoded) }; }
        else if ch == 'n' { json::word(r,"null"); }
        else if ch == 't' || ch == 'f' { val = json::Value.Bool { json::read_bool(r) }; }
        else if ch == '-' || (ch >= '0' && ch <= '9') {
            let number = json::scan_number(text,r.pos);
            if number.end <= r.pos { return null; }
            r.pos = number.end;
            val = if number.is_int { json::Value.Int { number.int } } else { json::Value.Num { number.value } };
        } else { return null; }
        if r.error.len != 0 { return null; }
        let index = doc.len;
        let node .= doc.push(json::Node { null, null, name, val });
        if parent.last >= 0 { doc[parent.last].next .= node; }
        else { doc[parent.index].first .= node; }
        stack[i].last = index;
        stack[i].count += 1;
        if nested { stack.push(Container { index,-1,0,ch == '{' }); }
    }
    if !json::finish(r) { return null; }
    return doc[start];
}
