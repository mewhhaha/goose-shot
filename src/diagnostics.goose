// A film owns one command line. Keep only argument indices and the current
// exposure here, so diagnostics never retain a scene or temporary strings.
namespace diagnostic;
import .events;
import json;
import os;

struct Context {
    enabled: bool = false,
    key: i64 = -1, value: i64 = -1,
    frame: i64 = -1, step: i64 = 0, samples: i64 = 1,
}
var current = Context {};

fn begin(arguments: u8[:][:]) -> bool {
    current = Context {};
    for arg in arguments[1..] {
        if arg == "--json" { current.enabled = true; break; }
    }
    current.enabled
}

fn option(index: i64) {
    current.key = index;
    current.value = -1;
}

fn exposure(frame: i64, step: i64, samples: i64) {
    current.frame = frame;
    current.step = step;
    current.samples = samples;
}

fn text(dst: u8[>..]&, value: const u8[:]) {
    if events::valid_text(value) { json::format_string(dst,value); }
    else { dst.append("null"); }
}

// Numeric bounds are formatted by the parser, never copied from argv.
fn error(message: const u8[:], code: const u8[:] = "", key: const u8[:] = "",
         bounds: const u8[:] = "", parameter: const u8[:] = "", status: i64 = 2) {
    var line: u8[>..] = [];
    let arguments = args();
    var index = current.key;
    var value = current.value;
    if key.len > 0 {
        index = -1;
        value = -1;
        for arg,i in arguments {
            if arg == key { index = i; value = i+1; }
        }
    }
    let kind = if code.len > 0 { code } else if index >= 0 { "invalid_option" }
               else if current.frame >= 0 { "invalid_pose" } else { "invalid_command" };
    line.append("{\"version\":1,\"type\":\"error\",\"code\":");
    text(line,kind);
    line.append(",\"message\":");
    text(line,message);
    if index >= 0 {
        line.append(",\"option\":");
        text(line,arguments[index]);
    }
    if value >= 0 && value < arguments.len {
        let v = arguments[value];
        line.append(",\"value\":");
        text(line,v);
        if index >= 0 && arguments[index] == "--set" {
            let at = position(v,'=');
            if at > 0 {
                line.append(",\"parameter\":");
                text(line,v[..at]);
            }
        }
    }
    if parameter.len > 0 {
        line.append(",\"parameter\":");
        text(line,parameter);
    }
    line.append(bounds);
    if current.frame >= 0 {
        format(line,",\"frame\":",current.frame);
        if current.samples > 1 {
            format(line,",\"sample\":",current.step+1,",\"samples\":",current.samples);
        }
    }
    line.append("}\n");
    write_stderr(line);
    exit(status);
}
