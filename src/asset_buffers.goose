namespace asset;
import .asset_write;
import json;

// GLB chunk boundaries and glTF buffer/view/accessor boundaries are checked
// separately. An accessor cannot borrow bytes from an adjacent buffer view.
fn glb_chunks(data: const u8[:]) -> const u8[:], const u8[:], bool {
    if data.len < 20 || binary::u32le(data, 0) != GLB_MAGIC ||
       binary::u32le(data, 4) != 2 || binary::u32le(data, 8) != data.len {
        return "", "", false;
    }
    var json_bytes = data[..0];
    var bin = data[..0];
    var at = 12;
    var index = 0;
    while at < data.len {
        if at + 8 > data.len { return "", "", false; }
        let size: i64 = binary::u32le(data, at);
        let kind = binary::u32le(data, at + 4);
        at += 8;
        if size % 4 != 0 || size > data.len - at { return "", "", false; }
        if index == 0 {
            if kind != GLB_JSON { return "", "", false; }
            json_bytes = data[at..at + size];
        } else if kind == GLB_BIN {
            if index != 1 { return "", "", false; }
            bin = data[at..at + size];
        } else if kind == GLB_JSON { return "", "", false; }
        at += size;
        index++;
    }
    return json_bytes, bin, true;
}

fn array_len(n: json::Node?) -> i64 {
    guard n else { return -1; }
    match n.val { Arr a => a.count, _ => -1 }
}

fn object(n: json::Node?) -> bool {
    guard n else { return false; }
    match n.val { Obj => true, _ => false }
}

fn array_first(n: json::Node?) -> json::Node? {
    guard n else { return null; }
    if array_len(n) < 0 { return null; }
    return n.first;
}

// glTF permits integers written with a decimal point or exponent. -1 means
// omitted and -2 is invalid, so a present bad index never takes a default.
fn integer(n: json::Node?, absent: i64 = -1) -> i64 {
    if !n { return absent; }
    let x, ok = json::as_f64(n);
    if !ok || !(x >= 0.0 && x <= 4294967295.0) || x != floor(x) { return -2; }
    return x as i64;
}

fn scalar(n: json::Node?, absent: f32) -> f32 {
    if !n { return absent; }
    let x, ok = json::as_f64(n);
    if !ok || !fits_float(x) { return -1.0; }
    return x as f32;
}

fn numbers(n: json::Node?, dst: f32[:]) -> bool {
    if !n { return true; }
    if array_len(n) != dst.len { return false; }
    var cur = n.first;
    var i = 0;
    while cur {
        let x, ok = json::as_f64(cur);
        if !ok || !fits_float(x) { return false; }
        dst[i] = x as f32;
        i++;
        cur .= cur.next;
    }
    return true;
}

// Only data URIs or local paths relative to the document are supported.
// Decode percent escapes before checking for absolute paths and '..'.
fn local_uri(path: const u8[:], uri: const u8[:], dest: u8[>..]&) -> bool {
    var base = 0;
    for ch, i in path { if ch == '/' || ch == '\\' { base = i + 1; } }
    dest.append(path[..base]);
    var i = 0;
    var start = base;
    while i < uri.len {
        var ch = uri[i];
        i++;
        if ch == '%' {
            if i + 2 > uri.len { return false; }
            let a = ascii::hex_value(uri[i]);
            let b = ascii::hex_value(uri[i + 1]);
            if a < 0 || b < 0 { return false; }
            ch = (a * 16 + b) as u8;
            i += 2;
        }
        if ch < 32 || ch == '\\' || ch == ':' || ch == '?' || ch == '#' { return false; }
        if ch == '/' {
            if start == dest.len || dest[start..] == ".." { return false; }
            start = dest.len + 1;
        }
        dest.push(ch);
    }
    return start != dest.len && dest[start..] != "..";
}

fn read_uri(path: const u8[:], uri: const u8[:], size: i64, data: u8[>..]&) -> bool {
    if starts_with(uri, "data:") {
        let prefix, payload, comma = split_once(uri, ',');
        if !comma || (prefix != "data:application/octet-stream;base64" &&
                      prefix != "data:application/gltf-buffer;base64") { return false; }
        if payload.len != (size + 2) / 3 * 4 { return false; }
        return base64::decode(data, payload);
    }
    var filename: u8[>..] = [];
    if !local_uri(path, uri, filename) { return false; }
    return read_file(filename, data);
}

struct Buffer { offset: i64, size: i64 }
struct View { bytes: const u8[:], offset: i64, stride: i64 }

fn load_buffers(root: json::Node&, path: const u8[:], bin: const u8[:],
              storage: u8[>..]&, buffers: Buffer[>..]&) -> const u8[:] {
    let source = json::member(root, "buffers");
    var buffer = array_first(source);
    if source && !buffer { return "invalid glTF buffers"; }
    while buffer {
        let size = integer(json::member(buffer, "byteLength"));
        if size <= 0 { return "invalid glTF buffer length"; }
        let member = json::member(buffer, "uri");
        if member {
            let uri, ok = json::as_string(member);
            let start = storage.len;
            if !ok || size + start > 1500000000 || !read_uri(path, uri, size, storage) ||
               storage.len - start != size { return "invalid or unreadable glTF buffer URI"; }
            buffers.push(Buffer { start, size });
        } else {
            if buffers.len != 0 || size > bin.len || bin.len - size > 3 {
                return "glTF buffer does not match the binary chunk";
            }
            buffers.push(Buffer { -1, size });
        }
        buffer .= buffer.next;
    }
    return "";
}

fn load_views(root: json::Node&, buffers: const Buffer[:], bin: const u8[:],
              storage: const u8[:], views: View[>..]&) -> const u8[:] {
    // A wholly implicit mesh may omit both arrays. A present one must
    // be a nonempty array. A bad view index will still fail in stream().
    let source = json::member(root, "bufferViews");
    var item = array_first(source);
    if source && !item { return "invalid glTF buffer views"; }
    while item {
        let id = integer(json::member(item, "buffer"));
        let start = integer(json::member(item, "byteOffset"), 0);
        let len = integer(json::member(item, "byteLength"));
        let stride = integer(json::member(item, "byteStride"), 0);
        if id < 0 || id >= buffers.len || !check_range(start, len, buffers[id].size) ||
           stride < 0 || stride > 252 || stride % 4 != 0 {
            return "invalid glTF buffer view range or stride";
        }
        let base = buffers[id].offset;
        if base < 0 { views.push(View { bin[start..start + len], start, stride }); }
        else { views.push(View { storage[base + start..base + start + len], start, stride }); }
        item .= item.next;
    }
    return "";
}

struct Stream {
    bytes: const u8[:] = "",
    count: i64 = 0,
    stride: i64 = 0,
    component: i64 = 0,
}

fn component_width(component: i64) -> i64 {
    if component == 5120 || component == 5121 { 1 }
    else if component == 5122 || component == 5123 { 2 }
    else { 4 }
}

// Sparse overrides must be tightly packed and strictly increasing. Keep the
// normal interleaved path zero-copy and unpack only a stream with overrides.
fn sparse_stream(views: const View[:], sparse: json::Node&, base: Stream,
                 width: i64, data: u8[>..]&) -> Stream {
    let count = integer(json::member(sparse, "count"));
    let indices = json::member(sparse, "indices");
    let values = json::member(sparse, "values");
    let i = integer(json::member(indices, "bufferView"));
    let j = integer(json::member(values, "bufferView"));
    let io = integer(json::member(indices, "byteOffset"), 0);
    let vo = integer(json::member(values, "byteOffset"), 0);
    let kind = integer(json::member(indices, "componentType"));
    if i < 0 || j < 0 || i >= views.len || j >= views.len ||
       count <= 0 || count > base.count || base.count * width > 536870912 ||
       (kind != 5121 && kind != 5123 && kind != 5125) { return Stream {}; }
    let stride = component_width(kind);
    let iv = views[i];
    let vv = views[j];
    if iv.stride != 0 || vv.stride != 0 || (io + iv.offset) % stride != 0 ||
       (vo + vv.offset) % component_width(base.component) != 0 ||
       !check_range(io, stride * count, iv.bytes.len) ||
       !check_range(vo, width * count, vv.bytes.len) { return Stream {}; }
    let overrides = Stream { iv.bytes[io..], count, stride, kind };
    if base.bytes.len > 0 {
        for row in base.count {
            let at = row * base.stride;
            data.append(base.bytes[at..at + width]);
        }
    } else {
        for i in width * base.count { data.push(0); }
    }
    var previous = -1;
    for row in count {
        let id = read_index(overrides, row);
        if id <= previous || id >= base.count { return Stream {}; }
        for b in width { data[id * width + b] = vv.bytes[vo + row * width + b]; }
        previous = id;
    }
    return Stream { data[..], base.count, width, base.component };
}

// A SCALAR can be an index, a time or a normalized morph weight. Vertex
// UVs are unsigned when packed, but UV deltas can also use signed data.
enum StreamRole { Geometry, Color, Time, Animation, MorphUV, Joints, Weights, Bind }

fn stream(views: const View[:], accessors: json::Node?[:], id: i64, components: i64,
          scratch: u8[>..]&, role: StreamRole = StreamRole.Geometry) -> Stream {
    if id < 0 || id >= accessors.len { return Stream {}; }
    let a = accessors[id];
    let view = integer(json::member(a, "bufferView"));
    let count = integer(json::member(a, "count"));
    let offset = integer(json::member(a, "byteOffset"), 0);
    let component = integer(json::member(a, "componentType"));
    let kind, ok = json::as_string(json::member(a, "type"));
    let normalized_field = json::member(a, "normalized");
    let normalized, is_bool = json::as_bool(normalized_field);
    let sparse = json::member(a, "sparse");
    if !ok || view < -1 || view >= views.len || count <= 0 || offset < 0 ||
       (normalized_field && !is_bool) || (view == -1 && json::member(a, "byteOffset")) { return Stream {}; }
    let source = if view >= 0 { views[view] } else { View { "", 0, 0 } };
    let packed = component >= 5120 && component <= 5123;
    let narrow = component == 5121 || component == 5123;
    if role == StreamRole.Color {
        if (components != 3 && components != 4) || (components == 3 && kind != "VEC3") ||
           (components == 4 && kind != "VEC4") || (!narrow && component != 5126) || normalized != narrow {
            return Stream {};
        }
    } else if role == StreamRole.Joints {
        if components != 4 || kind != "VEC4" || !narrow || normalized { return Stream {}; }
    } else if role == StreamRole.Weights {
        if components != 4 || kind != "VEC4" || (!narrow && component != 5126) || normalized != narrow {
            return Stream {};
        }
    } else if role == StreamRole.Bind {
        if components != 16 || kind != "MAT4" || component != 5126 || normalized || source.stride != 0 {
            return Stream {};
        }
    } else if role == StreamRole.Time || role == StreamRole.Animation {
        if source.stride != 0 || normalized != packed || (!packed && component != 5126) {
            return Stream {};
        }
        if role == StreamRole.Time && (kind != "SCALAR" || packed) { return Stream {}; }
        if components == 1 && kind != "SCALAR" { return Stream {}; }
        if components == 3 && (kind != "VEC3" || packed) { return Stream {}; }
        if components == 4 && kind != "VEC4" { return Stream {}; }
    } else if components == 1 {
        if kind != "SCALAR" || (!narrow && component != 5125) || normalized || source.stride != 0 {
            return Stream {};
        }
    } else if components == 2 {
        let quantized = if role == StreamRole.MorphUV { packed } else { narrow };
        if kind != "VEC2" || (!quantized && component != 5126) || normalized != quantized {
            return Stream {};
        }
    } else if components == 4 {
        if kind != "VEC4" || component != 5126 || normalized { return Stream {}; }
    } else if kind != "VEC3" || component != 5126 || normalized { return Stream {}; }
    let size = component_width(component);
    let width = components * size;
    let stride = if source.stride == 0 { width } else { source.stride };
    if stride < width || (offset + source.offset) % size != 0 ||
       (view >= 0 && !check_range(offset, (count - 1) * stride + width, source.bytes.len)) {
        return Stream {};
    }
    let base = Stream { source.bytes[offset..], count, stride, component };
    if sparse { return sparse_stream(views, sparse, base, width, scratch); }
    // glTF initializes accessors with no bufferView to zero. Retain the
    // sparse expansion budget but reuse one row, even for long channels.
    if view == -1 {
        if count * width > 536870912 { return Stream {}; }
        let start = scratch.len;
        for i in width { scratch.push(0); }
        return Stream { scratch[start..], count, 0, component };
    }
    return base;
}

fn read3(a: Stream, i: i64) -> float3 {
    let at = i * a.stride;
    return v(binary::f32_of_bits(binary::u32le(a.bytes, at)),
             binary::f32_of_bits(binary::u32le(a.bytes, at + 4)),
             binary::f32_of_bits(binary::u32le(a.bytes, at + 8)));
}

fn component_float(a: Stream, at: i64) -> f32 {
    if a.component == 5120 { return max(-1.0, (a.bytes[at] as! i8) / 127.0); }
    if a.component == 5121 { return a.bytes[at] / 255.0; }
    if a.component == 5122 { return max(-1.0, (binary::u16le(a.bytes,at) as! i16) / 32767.0); }
    if a.component == 5123 { return binary::u16le(a.bytes,at) / 65535.0; }
    binary::f32_of_bits(binary::u32le(a.bytes,at))
}

fn read_uv(a: Stream, i: i64) -> float2 {
    let at = i * a.stride;
    float2 { component_float(a,at), component_float(a,at + component_width(a.component)) }
}

fn read_index(a: Stream, i: i64) -> i64 {
    if a.count == 0 { return i; }
    let at = i * a.stride;
    if a.component == 5121 { return a.bytes[at]; }
    if a.component == 5123 { return binary::u16le(a.bytes, at); }
    return binary::u32le(a.bytes, at);
}
