// Inputs are returned top-to-bottom. LDR textures are RGB bytes. HDR
// environments are linear RGB float triples. Alpha is discarded.
import .texture_png;
import .texture_jpeg;
import .texture_hdr;
import os;

fn texture_file::is_jpeg(path: const u8[:]) -> bool {
    file_format::has_suffix(path, ".jpg") || file_format::has_suffix(path, ".jpeg")
}

fn texture_file::decode_rgb(path: const u8[:], data: const u8[:],
                           dst: u8[>..]&) -> i64, i64, const u8[:] {
    if file_format::has_suffix(path, ".png") { return png::decode(data, dst); }
    if is_jpeg(path) { return jpeg::decode(data, dst); }
    if file_format::has_suffix(path, ".ppm") { return ppm(data, dst); }
    return 0,0,"expected a .png, .jpg, .jpeg or .ppm texture";
}

fn texture_file::decode_hdr(path: const u8[:], data: const u8[:],
                           dst: float3[>..]&) -> i64, i64, const u8[:] {
    if file_format::has_suffix(path, ".pfm") { return pfm(data, dst); }
    if file_format::has_suffix(path, ".hdr") || file_format::has_suffix(path, ".rgbe") {
        return radiance(data, dst);
    }
    return 0,0,"expected a .hdr, .rgbe or .pfm environment";
}

// Decode into temporary storage. A failed load preserves the destination.
fn load_rgb(path: const u8[:], pixels: u8[>..]&) -> i64, i64, const u8[:] {
    var data: u8[>..] = [];
    if !read_file(path, data) { return 0,0,"unable to read RGB texture"; }
    var dst: u8[>..] = [];
    let w,h,error = texture_file::decode_rgb(path, data, dst);
    if error.len != 0 { return 0,0,error; }
    pixels.clear();
    pixels.append(dst);
    return w,h,"";
}

fn load_hdr(path: const u8[:], pixels: float3[>..]&) -> i64, i64, const u8[:] {
    var data: u8[>..] = [];
    if !read_file(path, data) { return 0,0,"unable to read HDR environment"; }
    var dst: float3[>..] = [];
    let w,h,error = texture_file::decode_hdr(path, data, dst);
    if error.len != 0 { return 0,0,error; }
    pixels.clear();
    pixels.append(dst);
    return w,h,"";
}
