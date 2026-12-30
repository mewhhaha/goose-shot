// Display-referred RGB8 and scene-linear float32 outputs. Each input image
// is tightly packed from the top left. The caller owns color management.
import .image_png;
import .format_path;
import vec;
import os;

fn image::dimensions(width: i64, height: i64, count: i64) -> bool {
    width > 0 && height > 0 && width <= 2147483647 && height <= 2147483647 && width * height == count
}

fn save_rgb(path: const u8[:], width: i64, height: i64, pixels: const u8[:], srgb: bool = true) -> const u8[:] {
    var out: u8[>..] = [];
    let err = image::encode_rgb(out,path,width,height,pixels,srgb);
    if err.len > 0 { return err; }
    if !write_file_atomic(path, out) { return "unable to write RGB image"; }
    return "";
}

// Save user-supplied straight RGBA8 bytes. The alpha channel is linear.
fn save_rgba(path: const u8[:], width: i64, height: i64, pixels: const u8[:], srgb: bool = true) -> const u8[:] {
    if !file_format::has_suffix(path,".png") { return "expected a .png file"; }
    if pixels.len%4 != 0 || !image::dimensions(width,height,pixels.len/4) {
        return "expected four bytes per pixel and positive image dimensions";
    }
    var out: u8[>..] = [];
    png::encode(out,width,height,pixels,srgb,true);
    if !write_file_atomic(path,out) { return "unable to write RGBA image"; }
    return "";
}

fn image::encode_rgb(out: u8[>..]&, path: const u8[:], width: i64, height: i64,
                     pixels: const u8[:], srgb: bool) -> const u8[:] {
    if pixels.len % 3 != 0 || !image::dimensions(width, height, pixels.len / 3) {
        return "expected three bytes per pixel and positive image dimensions";
    }
    if file_format::has_suffix(path, ".png") {
        png::encode(out, width, height, pixels, srgb);
    } else if file_format::has_suffix(path, ".ppm") {
        format(out, "P6\n", width, " ", height, "\n255\n");
        out.append(pixels);
    } else { return "expected a .png or .ppm file"; }
    return "";
}

fn image::pfm(out: u8[>..]&, width: i64, height: i64, pixels: const float3[:]) {
    // Goose packs float3 as three adjacent floats, little-endian on Wasm
    // and x64. Negative scale signals that byte order. PFM starts at bottom.
    format(out, "PF\n", width, " ", height, "\n-1.0\n");
    for y in height {
        let start = (height - 1 - y) * width;
        out.append(bytes_of(pixels[start..start + width]));
    }
}

fn image::attribute(out: u8[>..]&, name: const u8[:], kind: const u8[:], size: u32) {
    out.append(name);
    out.push(0);
    out.append(kind);
    out.push(0);
    binary::write_u32le(out, size);
}

fn image::exr(out: u8[>..]&, width: i64, height: i64, pixels: const float3[:]) {
    // OpenEXR version 2, single-part scanline storage, no compression.
    binary::write_u32le(out, 20000630);
    binary::write_u32le(out, 2);
    attribute(out, "channels", "chlist", 55);
    for channel in "BGR" {
        out.push(channel);
        out.push(0);
        binary::write_u32le(out, 2);  // FLOAT
        binary::write_u32le(out, 0);  // pLinear and three reserved bytes
        binary::write_u32le(out, 1);
        binary::write_u32le(out, 1);
    }
    out.push(0);
    attribute(out, "compression", "compression", 1);
    out.push(0);
    for window in ["dataWindow", "displayWindow"] {
        attribute(out, window, "box2i", 16);
        binary::write_u32le(out, 0);
        binary::write_u32le(out, 0);
        binary::write_u32le(out, (width - 1) as u32);
        binary::write_u32le(out, (height - 1) as u32);
    }
    attribute(out, "lineOrder", "lineOrder", 1);
    out.push(0);
    attribute(out, "pixelAspectRatio", "float", 4);
    binary::write_f32le(out, 1.0);
    attribute(out, "screenWindowCenter", "v2f", 8);
    binary::write_u64le(out, 0);
    attribute(out, "screenWindowWidth", "float", 4);
    binary::write_f32le(out, 1.0);
    out.push(0);

    // Every offset addresses the chunk's Y coordinate. Within each scanline
    // OpenEXR stores full channel planes in alphabetical order.
    let first = out.len + 8 * height;
    let bytes = 12 * width;
    for y in height {
        binary::write_u64le(out, (first + y * (bytes + 8)) as u64);
    }
    var planes: f32[>..] = [];
    planes.resize(3 * width, 0.0);
    for y in height {
        binary::write_u32le(out, y as u32);
        binary::write_u32le(out, bytes as u32);
        let row = pixels[y * width..(y + 1) * width];
        for p, x in row {
            planes[x] = p.z;
            planes[width + x] = p.y;
            planes[width * 2 + x] = p.x;
        }
        out.append(bytes_of(planes));
    }
}

fn save_linear(path: const u8[:], width: i64, height: i64, pixels: const float3[:]) -> const u8[:] {
    var out: u8[>..] = [];
    let err = image::encode_linear(out,path,width,height,pixels);
    if err.len > 0 { return err; }
    if !write_file_atomic(path, out) { return "unable to write linear image"; }
    return "";
}

fn image::encode_linear(out: u8[>..]&, path: const u8[:], width: i64, height: i64,
                        pixels: const float3[:]) -> const u8[:] {
    if !image::dimensions(width, height, pixels.len) {
        return "expected one float3 per pixel and positive image dimensions";
    }
    if file_format::has_suffix(path, ".exr") {
        if width * 12 > 2147483647 { return "EXR scanline exceeds the byte limit"; }
        image::exr(out, width, height, pixels);
    } else if file_format::has_suffix(path, ".pfm") {
        image::pfm(out, width, height, pixels);
    } else { return "expected an .exr or .pfm file"; }
    return "";
}
