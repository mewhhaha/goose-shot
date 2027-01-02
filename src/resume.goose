// Local, per-frame checkpoints for interrupted sequences. Only the
// --resume path reads the program or computes scene and file checksums.
namespace resume;
import .options;
import binary;
import os;

let MAGIC = "goose-shot/1\n";

struct Receipt {
    present: bool = false,
    signature: u64 = 0,
    length: u64 = 0,
    checksum: u64 = 0,
}

fn include<T>(seed: u64, values: const T[:]) -> u64 {
    hash_combine(seed,hash(bytes_of(values)))
}

// Keep scheduling and the requested frame range out of the key. A
// short render can be extended with a different number of workers.
fn sequence(spec: const Film&, opt: const Options&, model: const Scene&, maps: const Scene&) -> u64 {
    let a = args();
    var file: u8[>..] = [];
    if !read_file(a[0],file) { fail("--resume needs read access to the film executable"); }
    var cfg = spec.render;
    cfg.jobs = 1;
    var key = include(hash(file[..]),[cfg]);
    key = include(key,[spec.grade]);
    key = include(key,[opt.crop]);
    key = hash_combine(key,hash(opt.extension));
    key = include(key,[spec.frames,spec.fps,opt.temporal,opt.clip]);
    key = include(key,[opt.shutter,opt.aperture]);
    for p in spec.params { key = hash_combine(key,hash(p.value)); }
    key = include(key,model.texels[..]);
    include(key,maps.texels[..])
}

// Tag only frames that actually used the device, including a partial
// shutter. Pure CPU fallback frames can resume on a CPU-only host.
fn device(key: u64, opt: const Options&) -> u64 {
    if opt.preview_link != gpu_preview::Link.Device && opt.preview_link != gpu_preview::Link.Wgpu { return key; }
    include(hash_combine(key,hash(opt.preview_id)),[opt.preview_strict])
}

// Hash evaluated data, including procedural geometry and anything a
// custom draw function read. Never include a borrowed buffer address.
fn pose(seed: u64, s: const Scene&) -> u64 {
    var key = include(seed,s.positions[..]);
    key = include(key,s.normals[..]);
    key = include(key,s.uvs[..]);
    key = include(key,s.uvs1[..]);
    key = include(key,s.colors[..]);
    key = include(key,s.tangents[..]);
    key = include(key,s.tangent_streams[..]);
    if s.variant_maps.len > 0 { key = include(key,s.variant_maps[..]); }
    key = include(key,s.faces[..]);
    key = include(key,s.meshes[..]);
    key = include(key,s.materials[..]);
    key = include(key,s.wear_layers[..]);
    if s.decals.len > 0 { key = include(key,s.decals[..]); }
    key = include(key,s.shader_programs[..]);
    key = include(key,s.shader_operations[..]);
    key = include(key,s.shader_parameters[..]);
    key = include(key,s.shader_bindings[..]);
    key = include(key,s.shader_values[..]);
    key = include(key,s.instances[..]);
    key = include(key,s.lights[..]);
    key = include(key,s.suns[..]);
    key = include(key,s.textures[..]);
    key = include(key,s.texels[..]);
    key = include(key,[s.camera]);
    key = include(key,[s.environment]);
    key = include(key,[s.exposure,s.environment_rotation,s.environment_strength]);
    key = hash_combine(key,hash(s.environment_texture));
    match s.file_images {
        None => {},
        Shared b => { key = include(key,[b.first,b.split,b.end]); },
    }
    key
}

fn lookup(path: const u8[:], stamp: const u8[:]) -> Receipt {
    var info: i64[6] = [0; 6];
    let exists = wt_stat(path,info) != 0;
    if wt_stat(stamp,info) == 0 {
        if exists { fail(str("no --resume receipt for ",path,". Choose a separate sequence directory")); }
        return Receipt {};
    }
    var data: u8[>..] = [];
    let n = MAGIC.len;
    if (info[0] & 61440) != 32768 || info[1] != n+24 || !read_file(stamp,data) ||
       data.len != n+24 || data[..n] != MAGIC {
        fail(str("invalid --resume receipt ",stamp));
    }
    Receipt { exists,binary::u64le(data,n),binary::u64le(data,n+8),binary::u64le(data,n+16) }
}

fn verify(path: const u8[:], receipt: Receipt, signature: u64, target: Window, pipe: bool, linked: bool = false) {
    if receipt.signature != signature {
        fail(str("film, settings or pose changed for ",path,". Choose a separate sequence directory"));
    }
    // Bound a damaged receipt before loading the output. Float EXR
    // scanlines are the largest supported payload at twelve bytes/pixel.
    let limit = target.width*target.height*16 + target.height*32 + 65536;
    var info: i64[6] = [0; 6];
    var data: u8[>..] = [];
    if wt_stat(path,info) == 0 || (info[0] & 61440) != 32768 ||
       info[1] < 1 || info[1] > limit || (info[1] as u64) != receipt.length ||
       !read_file(path,data) || data.len != info[1] || hash(data[..]) != receipt.checksum {
        fail(str("changed or unreadable frame ",path,". Move it aside to render it again"));
    }
    if pipe {
        if linked { gpu_preview::message(5,0,data.len); }
        write_stdout(data);
        flush_stdout();
    }
}

fn publish(path: const u8[:], image: const u8[:], stamp: const u8[:], signature: u64) -> const u8[:] {
    // Write the receipt first. If interrupted between atomic writes the
    // image is still absent and will be rendered on the next attempt.
    if stamp.len > 0 {
        var data: u8[>..] = [];
        data.append(MAGIC);
        binary::write_u64le(data,signature);
        binary::write_u64le(data,image.len as u64);
        binary::write_u64le(data,hash(image));
        if !write_file_atomic(stamp,data) { return "unable to write --resume receipt"; }
    }
    if !write_file_atomic(path,image) { return "unable to write image"; }
    ""
}
