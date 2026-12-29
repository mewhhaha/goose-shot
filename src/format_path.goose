// File format selection is ASCII case-insensitive. Pass a lowercase suffix.
namespace file_format;
import std;

fn has_suffix(path: const u8[:], ext: const u8[:]) -> bool {
    if path.len < ext.len { return false; }
    for ch, i in ext {
        let c = path[path.len - ext.len + i];
        if c != ch && !(ascii::is_alpha(c) && (c | 32) == ch) { return false; }
    }
    return true;
}

// Bound per-axis arithmetic and decoded storage before allocating an image.
fn texture_size(w: i64, h: i64) -> bool {
    w > 0 && h > 0 && w <= 65535 && h <= 65535 && w * h <= 67108864
}
