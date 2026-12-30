namespace layers;
import .layers_names;
import .image;
import os;

enum Source { Beauty, Alpha, Depth, Normal, Emission, Object, Material }
struct Plane { source: Source, channel: i64, name: u8[..32] = [] }

// OpenEXR stores each scanline in alphabetical channel order, including
// the two-digit Cryptomatte pair suffix and Blender's lowercase components.
fn group(planes: Plane[>..]&, source: Source, prefix: const u8[:], letters: const u8[:],
         indices: const i64[:], pair: i64 = -1) {
    for letter,i in letters {
        var plane = Plane { source,indices[i] };
        plane.name.append(prefix);
        if pair >= 0 {
            format_int(plane.name,pair,10,2,'0');
            plane.channel += 4*pair;
        }
        plane.name.push('.');
        plane.name.push(letter);
        planes.push(plane);
    }
}

fn metadata(out: u8[>..]&, layer: const u8[:], manifest: const u8[:]) {
    var prefix: u8[..32] = [];
    prefix.append("cryptomatte/");
    format_uint(prefix,name_hash(layer) >> 4,16,7,'0');
    prefix.push('/');
    let length = prefix.len;
    for key,i in ["conversion","hash","manifest","name"] {
        let value = if i == 0 { "uint32_to_float32" } else if i == 1 { "MurmurHash3_32" }
                    else if i == 2 { manifest } else { layer };
        prefix.resize(length);
        prefix.append(key);
        image::attribute(out,prefix,"string",value.len as u32);
        out.append(value);
    }
}

fn window(out: u8[>..]&, key: const u8[:], area: Window) {
    image::attribute(out,key,"box2i",16);
    binary::write_u32le(out,area.x as u32);
    binary::write_u32le(out,area.y as u32);
    binary::write_u32le(out,(area.x+area.width-1) as u32);
    binary::write_u32le(out,(area.y+area.height-1) as u32);
}

fn header(out: u8[>..]&, f: const Frame&, planes: Plane[>..]&) {
    let p = f.passes;
    if p.beauty {
        group(planes,Source.Alpha,"ViewLayer.Combined","A",[0]);
        group(planes,Source.Beauty,"ViewLayer.Combined","BGR",[2,1,0]);
    }
    if p.material {
        for i in p.pairs { group(planes,Source.Material,"ViewLayer.CryptoMaterial","abgr",[3,2,1,0],i); }
    }
    if p.object {
        for i in p.pairs { group(planes,Source.Object,"ViewLayer.CryptoObject","abgr",[3,2,1,0],i); }
    }
    if p.depth { group(planes,Source.Depth,"ViewLayer.Depth","Z",[0]); }
    if p.emission { group(planes,Source.Emission,"ViewLayer.Emit","BGR",[2,1,0]); }
    if p.normal { group(planes,Source.Normal,"ViewLayer.Normal","XYZ",[0,1,2]); }

    binary::write_u32le(out,20000630);
    binary::write_u32le(out,2); // single-part, uncompressed scanline file
    var length: u32 = 1;
    for &plane in planes { length += (plane.name.len+17) as u32; }
    image::attribute(out,"channels","chlist",length);
    for &plane in planes {
        out.append(plane.name);
        out.push(0);
        binary::write_u32le(out,2); // FLOAT
        binary::write_u32le(out,0);
        binary::write_u32le(out,1);
        binary::write_u32le(out,1);
    }
    out.push(0);
    image::attribute(out,"compression","compression",1);
    out.push(0);
    if p.object { metadata(out,"ViewLayer.CryptoObject",f.object_manifest); }
    if p.material { metadata(out,"ViewLayer.CryptoMaterial",f.material_manifest); }
    window(out,"dataWindow",f.area);
    window(out,"displayWindow",Window { 0,0,f.width,f.height });
    image::attribute(out,"lineOrder","lineOrder",1);
    out.push(0);
    image::attribute(out,"pixelAspectRatio","float",4);
    binary::write_f32le(out,1.0);
    image::attribute(out,"screenWindowCenter","v2f",8);
    binary::write_u64le(out,0);
    image::attribute(out,"screenWindowWidth","float",4);
    binary::write_f32le(out,1.0);
    out.push(0);
}

fn component(dst: f32[:], src: const float3[:], start: i64, channel: i64) {
    for &value,x in dst {
        let v0 = src[start+x];
        value = if channel == 0 { v0.x } else if channel == 1 { v0.y } else { v0.z };
    }
}

fn matte(dst: f32[:], src: const float2[:], ranks: i64, start: i64, channel: i64) {
    let index = channel/2;
    if index >= ranks { for &value in dst { value = 0; } return; }
    for &value,x in dst {
        let v0 = src[(start+x)*ranks+index];
        value = if channel%2 == 0 { v0.x } else { v0.y };
    }
}

fn encode(out: u8[>..]&, f: const Frame&) {
    let a = f.area;
    var planes: Plane[>..] = [];
    header(out,f,planes);
    let first = out.len+8*a.height;
    let bytes = 4*a.width*planes.len;
    for y in a.height { binary::write_u64le(out,(first+y*(bytes+8)) as u64); }
    var row: f32[>..] = [];
    row.resize(a.width,0);
    for y in a.height {
        binary::write_u32le(out,(y+a.y) as u32);
        binary::write_u32le(out,bytes as u32);
        let start = y*a.width;
        for &plane in planes {
            let channel = plane.channel;
            match plane.source {
                Alpha => { for &value,x in row { value = if f.transparent { f.coverage[start+x] } else { 1.0 }; } },
                Beauty => { component(row,f.beauty,start,channel); },
                Depth => { for &value,x in row { value = f.depth[start+x]; } },
                Normal => { component(row,f.normal,start,channel); },
                Emission => { component(row,f.emission,start,channel); },
                Material => { matte(row,f.materials,f.material_ranks,start,channel); },
                Object => { matte(row,f.objects,f.object_ranks,start,channel); },
            }
            out.append(bytes_of(row));
        }
    }
}

fn save(f: const Frame&, path: const u8[:]) -> const u8[:] {
    if !file_format::has_suffix(path,".exr") { return "expected a multilayer .exr file"; }
    let p = f.passes;
    let invalid = check(f.width,f.height,f.area,p);
    if invalid.len > 0 { return invalid; }
    let n = f.area.width*f.area.height;
    if (p.beauty && (f.beauty.len != n || f.coverage.len != n)) ||
       (p.depth && f.depth.len != n) || (p.normal && f.normal.len != n) || (p.emission && f.emission.len != n) ||
       (p.object && (f.object_ranks < 1 || f.object_ranks > p.pairs*2 ||
         f.objects.len != n*f.object_ranks || f.object_manifest.len == 0)) ||
       (p.material && (f.material_ranks < 1 || f.material_ranks > p.pairs*2 ||
         f.materials.len != n*f.material_ranks || f.material_manifest.len == 0)) {
        return "missing or incomplete EXR layer";
    }
    var bytes: u8[>..] = [];
    encode(bytes,f);
    if !write_file_atomic(path,bytes) { return "unable to write multilayer EXR"; }
    ""
}
