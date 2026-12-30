namespace volume;
import .volume;
import .layers_exr;
import binary;
import os;

// EXR carries integrated radiance and opacity, preserving HDR emission
// even in a fully transparent sample. No display transform is applied.
fn save(path: const u8[:], s: const Layer&, max_bytes: i64 = 268435456) -> const u8[:] {
    if !valid_layer(s) { return "invalid volume frame"; }
    if 32*s.pixels.len+16*s.height+4*s.width+4096 > max_bytes { return "volume EXR exceeds byte limit"; }
    let passes = layers::Passes { depth:false,normal:false,emission:false,object:false,material:false };
    var image0 = layers::Frame { width:s.width,height:s.height,area:Window { 0,0,s.width,s.height },
                                 passes:passes,transparent:true };
    for p in s.pixels {
        image0.beauty.push(v(p.x,p.y,p.z));
        image0.coverage.push(1-p.w);
    }
    layers::save(image0,path)
}

// Streaming playback stores each frame as a directly uploadable RGBA32F
// image. The fourth channel is transmittance, including for additive light.
root struct Clip {
    width: i64 = 0,
    height: i64 = 0,
    count: i64 = 0,
    frames: i64 = 0,
    bytes: u8[>..] = [],
}

fn begin(c: Clip&, width: i64, height: i64, count: i64, fps: i64,
         max_bytes: i64 = 268435456) -> Status {
    if width < 1 || height < 1 || width > 8192 || height > 8192 ||
       count < 1 || count > 65536 || fps < 1 || fps > 4096 { return Status.BadFrame; }
    if 24+16*count*width*height > min(max_bytes,536870912) { return Status.MemoryLimit; }
    c.width = width;
    c.height = height;
    c.count = count;
    c.frames = 0;
    c.bytes.clear();
    c.bytes.append("GSVL");
    for n in [1,width,height,count,fps] { binary::write_u32le(c.bytes,n as u32); }
    Status.Ok
}

fn record(c: Clip&, s: const Layer&) -> Status {
    if c.frames >= c.count || s.width != c.width || s.height != c.height || !valid_layer(s) {
        return Status.BadFrame;
    }
    c.bytes.append(bytes_of(s.pixels[..]));
    c.frames++;
    Status.Ok
}

fn save(path: const u8[:], c: const Clip&) -> const u8[:] {
    if c.count == 0 || c.frames != c.count { return "incomplete volume clip"; }
    if !file_format::has_suffix(path,".gsvol") { return "expected a .gsvol file"; }
    if !write_file_atomic(path,c.bytes) { return "unable to write volume clip"; }
    ""
}
