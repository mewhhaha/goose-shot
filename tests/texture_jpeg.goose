import interchange from "../src";

// Two one-bit Huffman codes. The DC code denotes a 9-bit difference and
// the AC code ends the block. With unit quantizers ±256 means gray 160/96.
fn tables(data: u8[>..]&) {
    data.append([255,196,0,38]);
    for id in [0,16] {
        data.push(id as u8);
        data.push(1);
        for i in 15 { data.push(0); }
        data.push(if id == 0 { 9 } else { 0 });
    }
}

fn start_jpeg(data: u8[>..]&) {
    data.append([255,216, 255,219,0,67,0]);
    for i in 64 { data.push(1); }
}

fn scan(data: u8[>..]&, id: u8) {
    data.append([255,218,0,8,1,id,0,0,63,0]);
}

fn restart_image() -> u8[>..] {
    var data: u8[>..] = [];
    start_jpeg(data);
    data.append([255,192,0,11,8,0,8,0,16,1,1,17,0]);
    tables(data);
    data.append([255,221,0,4,0,1]); // Restart after each block.
    scan(data, 1);
    data.append([0x40,0x1f, 255,208, 0x3f,0xdf, 255,217]);
    return data;
}

fn check_restart() {
    var data = restart_image();
    let path = "build/jpeg-gray.JpG";
    assert(write_file(path, data));
    var pixels: u8[>..] = [];
    let width, height, err = load_rgb(path, pixels);
    assert(err == "" && width == 16 && height == 8 && pixels.len == 384);
    for value, i in pixels { assert(value == (if (i/3)%16 < 8 { 160 } else { 96 })); }

    data[72] = 193; // Extended sequential, still 8-bit.
    let ew,eh,extended = jpeg::decode(data, pixels);
    assert(extended == "" && ew == 16 && eh == 8);
    data[72] = 192;
    for n in data.len {
        let w,h,error = jpeg::decode(data[..n], pixels);
        assert(w == 0 && h == 0 && error != "");
    }
    // Zero quantizer, unsupported frames, progressive spectral mismatch,
    // 12-bit samples, four channels, invalid sampling, overfull table, unknown component,
    // missing table, wrong restart number, missing restart and missing EOI.
    for change in [int2 { 7,0 }, int2 { 72,195 }, int2 { 72,201 }, int2 { 72,194 },
                   int2 { 75,12 }, int2 { 80,4 }, int2 { 82,0 }, int2 { 89,2 },
                   int2 { 135,4 }, int2 { 136,17 },
                   int2 { 143,209 }, int2 { 142,0 }, int2 { 147,0 }] {
        let saved = data[change.x];
        data[change.x] = change.y as u8;
        let w,h,error = jpeg::decode(data, pixels);
        assert(w == 0 && h == 0 && error != "");
        data[change.x] = saved;
    }
    data[76] = 255;
    data[78] = 255;
    assert(write_file(path, data));
    let bw,bh,bad = load_rgb(path, pixels);
    assert(bw == 0 && bh == 0 && bad != "");
    assert(pixels.len == 384 && pixels[0] == 160 && pixels[24] == 96);
}

fn check_separate_scans() {
    var data: u8[>..] = [];
    start_jpeg(data);
    data.append([255,192,0,17,8,0,8,0,8,3,1,17,0,2,17,0,3,17,0]);
    tables(data);
    for id in 1..4 {
        scan(data, id as u8);
        if id == 2 { data.append([0x3f,0xdf]); }
        else { data.append([0x40,0x1f]); }
    }
    data.append([255,217]);
    var pixels: u8[>..] = [];
    let w,h,err = jpeg::decode(data, pixels);
    assert(err == "" && w == 8 && h == 8 && pixels.len == 192);
    let rgb: u8[3] = [205,148,103];
    for i in 64 { assert(pixels[3*i..3*i+3] == rgb); }
}

// Original procedural RGB test cards encoded independently with libjpeg.
// Channel c is (17*x + 7*y + 31*c + 5*x*y) mod 256 at quality 84.
// The reference CRC covers the decoded RGB bytes in top-to-bottom order.
fn color_420() -> u8[>..] {
    var data: u8[>..] = [];
    var encoded: u8[>..] = [];
    encoded.append("/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAUEBAQEAwUEBAQGBQUGCA0ICAcHCBALDAkNExAUExIQEhIUFx0ZFBYcFhISGiMaHB4f");
    encoded.append("ISEhFBkkJyQgJh0gISD/2wBDAQUGBggHCA8ICA8gFRIVICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAg");
    encoded.append("ICAgICAgICD/wgARCAAJABMDASIAAhEBAxEB/8QAGAAAAwEBAAAAAAAAAAAAAAAAAAIEBQb/xAAVAQEBAAAAAAAAAAAAAAAAAAAD");
    encoded.append("Av/dAAQAAf/aAAwDAQACEAMQAAABmqXOSf/QY54UP//EABsQAAEEAwAAAAAAAAAAAAAAAAQBAgM0ESI1/9oACAEBAAEFAhGRiif/");
    encoded.append("0Nsf/9FB1cn/0oOh/9Mev//Uls//xAAfEQABAgYDAAAAAAAAAAAAAAABABECEhMhIlGRodH/2gAIAQMBAT8BhwMo0/Tr/9CqRZhw");
    encoded.append("PF//xAAdEQACAgEFAAAAAAAAAAAAAAABAgDwAxESIbHR/9oACAECAQE/ASN7kG82if/QQZGUNr37P//EACgQAAECAwQLAAAAAAAA");
    encoded.append("AAAAAAIAAwEEEQUTc8ESIjEyM2JxcpGhsv/aAAgBAQAGPwJsru8ed4Yr/9ByDzxvRHf1tFofG3ov/9Goyp05Jcae41X/0pLBzX//");
    encoded.append("07N7o5L/1H8U/qK//8QAHxABAAEDBAMAAAAAAAAAAAAAAQARITFBUWHwcaGx/9oACAEBAAE/IW7cijZTK8FSf//QXym5dnUrSwzr");
    encoded.append("Wf/RKmMt6n7p/9Ls8p//0+v2j//UnD//2gAMAwEAAgADAAAAEBf/0DP/xAAcEQEAAgIDAQAAAAAAAAAAAAABIUEAMRGRofD/2gAI");
    encoded.append("AQMBAT8QKMNl6eYCr4c//9DUQfEp7Vz/xAAcEQEAAQQDAAAAAAAAAAAAAAABEQAhMXFBUaH/2gAIAQIBAT8QdBiPUQdYVcqlwBX/");
    encoded.append("0DYQQbibnLGdwaK//8QAGhABAAIDAQAAAAAAAAAAAAAAARExACFBUf/aAAgBAQABPxAN8p9EJfNh1kD0/9BabwnS4KAIMhdITM//");
    encoded.append("0QdUuRU1jfW+Vn//0sT/AP/Tyt//1MWf/9k=");
    assert(base64::decode(data, encoded));
    return data;
}

fn color_422() -> u8[>..] {
    var data: u8[>..] = [];
    var encoded: u8[>..] = [];
    encoded.append("/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAUEBAQEAwUEBAQGBQUGCA0ICAcHCBALDAkNExAUExIQEhIUFx0ZFBYcFhISGiMaHB4f");
    encoded.append("ISEhFBkkJyQgJh0gISD/2wBDAQUGBggHCA8ICA8gFRIVICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAg");
    encoded.append("ICAgICAgICD/wAARCAAKAAsDASEAAhEBAxEB/8QAFgABAQEAAAAAAAAAAAAAAAAABQIG/8QAJhAAAQQABAYDAQAAAAAAAAAAAQID");
    encoded.append("BAUABhESBxQhMUFREyJDYf/EABcBAAMBAAAAAAAAAAAAAAAAAAIDBAX/xAAiEQEAAgEDAwUAAAAAAAAAAAABAhEDABIhBBMxFDJB");
    encoded.append("s+H/2gAMAwEAAhEDEQA/ADcow6zKmUa6WuuFhd2m5FdEKfqtSQNy1nwlO5Ovk6gD2KnT+Wnux7zinaR7Js7JDNfFeLDSx3Qn4W9g");
    encoded.append("I7EDqCCD11w3qM8+6pCUzwRgh490lZROFI1diNHLU+DN6WEZ49rKV3ujGYF8FSEFpVq6qktFZtKWpFRJaSEPNZVkLQ4kaKQoF0gg");
    encoded.append("9wQfONvkKsrTw+pia+MTy4/JPs/zGniDfJ+f2Wj6+J2scq54+vHr/9k=");
    assert(base64::decode(data, encoded));
    return data;
}

fn color_444() -> u8[>..] {
    var data: u8[>..] = [];
    var encoded: u8[>..] = [];
    encoded.append("/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAUEBAQEAwUEBAQGBQUGCA0ICAcHCBALDAkNExAUExIQEhIUFx0ZFBYcFhISGiMaHB4f");
    encoded.append("ISEhFBkkJyQgJh0gISD/2wBDAQUGBggHCA8ICA8gFRIVICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAg");
    encoded.append("ICAgICAgICD/wAARCAAHAAkDAREAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAABQb/xAAjEAACAQIEBwAAAAAAAAAAAAABAgUE");
    encoded.append("BgADETEHFUFRVZTR/8QAFAEBAAAAAAAAAAAAAAAAAAAABP/EACcRAAEDAQcDBQAAAAAAAAAAAAECBBEDABITISIxQRVRU1SRotLT");
    encoded.append("/9oADAMBAAIRAxEAPwAu06eItGy4+RzqFa6WkycmPp2GiM4AJZ26KuoOm52HcPercEpoNsiqZVlpAiSByozpEXeVbXVEZtqa0Kcu");
    encoded.append("CcNBAMbkmYSO03TKjkACYJhJo+WcXPLRXoU/zCsFfkPx+tkdRbejp+9X9bf/2Q==");
    assert(base64::decode(data, encoded));
    return data;
}

fn direct_rgb() -> u8[>..] {
    var data: u8[>..] = [];
    var encoded: u8[>..] = [];
    encoded.append("/9j/7gAOQWRvYmUAZAAAAAAA/9sAQwAFBAQEBAMFBAQEBgUFBggNCAgHBwgQCwwJDRMQFBMSEBISFBcdGRQWHBYSEhojGhweHyEh");
    encoded.append("IRQZJCckICYdICEg/8AAEQgABAAFA1IRAEcRAEIRAP/EABUAAQEAAAAAAAAAAAAAAAAAAAYD/8QAHhAAAQIHAQAAAAAAAAAAAAAA");
    encoded.append("BAIGAAMFBxIhIoH/2gAMA1IARwBCAAA/ABFsmzSDGqmaQPkvnfkRtk2aQY1UzSB8l878hZbJs0gxqpmkD5L535H/2Q==");
    assert(base64::decode(data, encoded));
    return data;
}

fn gray_ac() -> u8[>..] {
    var data: u8[>..] = [];
    var encoded: u8[>..] = [];
    encoded.append("/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAUEBAQEAwUEBAQGBQUGCA0ICAcHCBALDAkNExAUExIQEhIUFx0ZFBYcFhISGiMaHB4f");
    encoded.append("ISEhFBkkJyQgJh0gISD/wgALCAARAAsBAREA/8QAGAAAAgMAAAAAAAAAAAAAAAAAAgQDBQb/3QAEAAL/2gAIAQEAAAABrWf/0JEv");
    encoded.append("/9E81//EABsQAAMAAgMAAAAAAAAAAAAAAAIDBAAFITQ1/9oACAEBAAEFAtcmaaMrTUX/0F8YLgUP/9F3n7Hvf//EACYQAAIBAgQF");
    encoded.append("BQAAAAAAAAAAAAECAwASBAUxgRETITJRImFysrP/2gAIAQEABj8CWaZb3bpHGNXNFJcyWNweqJh7gvt2mv/QhEZueOMIi26SNt44");
    encoded.append("HahHEcvRF7ea3q4edRX/0cXt+Bo/BPqK/8QAHhAAAgICAgMAAAAAAAAAAAAAAREhMQBBEFFxofD/2gAIAQEAAT8h+lxIQOzrygSX");
    encoded.append("IKCeh0VZPc5//9D2KXO2zQyRSzkfQgMD0IFTtLef/9HgYl//2gAIAQEAAAAQP//Qf//RP//EABsQAQEBAAIDAAAAAAAAAAAAAAER");
    encoded.append("IQAxEFGB/9oACAEBAAE/EOxfwA4YYxoqIExXAdXxEjZaaoSIih5//9AfeoyOwYXT7BOB2L35dCMKKBNlf//R8ah//9k=");
    assert(base64::decode(data, encoded));
    return data;
}

fn check_pixels(data: const u8[:], width: i64, height: i64, crc: u32) {
    var pixels: u8[>..] = [];
    let w,h,error = jpeg::decode(data, pixels);
    assert(error == "" && w == width && h == height);
    assert(pixels.len == width*height*3 && png::crc32(pixels, png::crc_table()) == crc);
}

// Store a triangle and the same JPEG as a binary view, an embedded data
// URI, or a percent-escaped sidecar. No external files are needed.
fn asset_fixture(path: const u8[:], jpeg_bytes: const u8[:], source: i64) {
    var bin: u8[>..] = [];
    for p in [v(0,0,0), v(1,0,0), v(0,1,0)] { asset::write3(bin,p); }
    for uv in [float2 { 0,0 }, float2 { 1,0 }, float2 { 0,1 }] {
        binary::write_f32le(bin, uv.x);
        binary::write_f32le(bin, uv.y);
    }
    for _ in 3 { asset::write3(bin, v(0,0,1)); }
    for _ in 3 {
        asset::write3(bin, v(1,0,0));
        binary::write_f32le(bin, 1.0);
    }
    var text: u8[>..] = [];
    text.append("{\"asset\":{\"version\":\"2.0\"},\"bufferViews\":[{\"buffer\":0,\"byteLength\":36,\"target\":34962},");
    text.append("{\"buffer\":0,\"byteOffset\":36,\"byteLength\":24,\"target\":34962},");
    text.append("{\"buffer\":0,\"byteOffset\":60,\"byteLength\":36,\"target\":34962},");
    text.append("{\"buffer\":0,\"byteOffset\":96,\"byteLength\":48,\"target\":34962}");
    if source == 0 {
        format(text, ",{\"buffer\":0,\"byteOffset\":144,\"byteLength\":", jpeg_bytes.len, "}");
        bin.append(jpeg_bytes);
    }
    format(text, "],\"buffers\":[{\"byteLength\":", bin.len);
    if source != 0 {
        text.append(",\"uri\":\"data:application/octet-stream;base64,");
        base64::encode(text,bin);
        text.push('"');
    }
    text.append("}],\"accessors\":[{\"componentType\":5126,\"count\":3,\"type\":\"VEC3\",\"bufferView\":0,");
    text.append("\"min\":[0,0,0],\"max\":[1,1,0]},{\"componentType\":5126,\"count\":3,\"type\":\"VEC2\",\"bufferView\":1},");
    text.append("{\"componentType\":5126,\"count\":3,\"type\":\"VEC3\",\"bufferView\":2},");
    text.append("{\"componentType\":5126,\"count\":3,\"type\":\"VEC4\",\"bufferView\":3}],");
    text.append("\"meshes\":[{\"primitives\":[{\"attributes\":{\"POSITION\":0,\"TEXCOORD_0\":1,\"NORMAL\":2,\"TANGENT\":3},\"material\":0}]}],");
    text.append("\"nodes\":[{\"mesh\":0}],\"scenes\":[{\"nodes\":[0]}],\"scene\":0,");
    text.append("\"materials\":[{\"emissiveTexture\":{\"index\":0},\"emissiveFactor\":[1,1,1],\"normalTexture\":{\"index\":0},");
    text.append("\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":0},");
    text.append("\"metallicRoughnessTexture\":{\"index\":0}}}],\"textures\":[{\"source\":0}],\"images\":[{");
    if source == 0 {
        text.append("\"bufferView\":4,\"mimeType\":\"image/jpeg\"");
    } else if source == 1 || source == 3 {
        if source == 3 { text.append("\"mimeType\":\"image/png\","); }
        text.append("\"uri\":\"data:image/jpeg;base64,");
        base64::encode(text, jpeg_bytes);
        text.push('"');
    } else {
        text.append("\"uri\":\"jpeg%20swatch.JpEg\"");
    }
    text.append("}]}");
    if source != 0 { assert(write_file(path,text)); return; }
    asset::align4(text, ' ');
    asset::align4(bin, 0);
    var out: u8[>..] = [];
    binary::write_u32le(out, asset::GLB_MAGIC);
    binary::write_u32le(out, 2);
    binary::write_u32le(out, (28 + text.len + bin.len) as u32);
    binary::write_u32le(out, text.len as u32);
    binary::write_u32le(out, asset::GLB_JSON);
    out.append(text);
    binary::write_u32le(out, bin.len as u32);
    binary::write_u32le(out, asset::GLB_BIN);
    out.append(bin);
    assert(write_file(path,out));
}

fn check_assets() {
    let source = color_420();
    let swatch = "build/jpeg swatch.JpEg";
    assert(write_file(swatch, source));
    var expected = Scene {};
    let color, e1 = load_texture(expected, swatch);
    let data, e2 = load_texture(expected, swatch, false);
    assert(e1 == "" && color == 0 && e2 == "" && data == 1);
    assert(expected.texels[0] != expected.texels[19*9]);
    var s = Scene {};
    for path, i in ["build/jpeg-view.glb", "build/jpeg-uri.gltf", "build/jpeg-file.gltf"] {
        asset_fixture(path, source, i);
        assert(load_scene(s, path) == "");
        assert(s.textures.len == 2 && s.texels == expected.texels);
        assert(s.materials[0].texture == 0 && s.materials[0].emission_texture == 0);
        assert(s.materials[0].normal_texture == 1 && s.materials[0].metallic_roughness_texture == 1);
    }
    // A re-export to lossless PNG preserves the decoded color and data.
    assert(save_scene(s, "build/jpeg-round.glb") == "");
    assert(load_scene(s, "build/jpeg-round.glb") == "" && s.texels == expected.texels);
    assert(write_file(swatch, source[..source.len-4]));
    assert(load_scene(s, "build/jpeg-file.gltf") != "" && s.texels == expected.texels);
    assert(write_file(swatch, source));
    asset_fixture("build/jpeg-wrong-mime.gltf", source, 3);
    assert(load_scene(s, "build/jpeg-wrong-mime.gltf") == "glTF image MIME type disagrees with data URI");
    assert(s.texels == expected.texels);
}

fn main() {
    check_restart();
    check_separate_scans();
    check_pixels(color_420(), 19, 9, 0xf672fa1d);
    check_pixels(color_422(), 11, 10, 0xc4420f29);
    check_pixels(color_444(), 9, 7, 0x70dd7b6e);
    check_pixels(direct_rgb(), 5, 4, 0xcf55d138);
    check_pixels(gray_ac(), 11, 17, 0xe5357832);
    check_assets();
    print("JPEG tests passed");
}
