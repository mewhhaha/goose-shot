// CPU-side mip chains for scalar data and tangent normals. All materials
// sampling the same image span share one chain per interpretation.
namespace gloss;
import .render;
import dictionary;

let MAX_TEXELS = (256*1024*1024)/12;
struct Level { first: i64, width: i64, height: i64, count: i64 = 0 }
struct Link { data: i32 = -1, normal: i32 = -1 }
struct Report {
    images: i64 = 0, levels: i64 = 0, bytes: i64 = 0, skipped: i64 = 0,
    reused: bool = false,
}
struct Screen {
    x: float3 = float3_0, y: float3 = float3_0, forward: float3 = float3_0,
    eye: float3 = float3_0, ortho: bool = false,
}

fn camera(cam: const View&) -> Screen {
    Screen { cam.right/cam.focal,cam.up/cam.focal,cam.forward,cam.eye,cam.orthographic }
}

fn encode(p: float3, normal: bool) -> float3 {
    let c = shader::limit(p);
    if normal {
        let n = unit(c*2-float3_1);
        return if length_sq(n) > 0.5 { n } else { v(0,0,1) };
    }
    // Linear green stores perceptual roughness. Average its square
    // (the GGX width) independently of the adjacent scalar channels.
    v(c.x,c.y*c.y,c.z)
}

// Area-weighted box reduction. Odd dimensions use partial edge texels
// so even a one-pixel tail contributes its share to the final mean.
fn reduce(out: float3[:], src: const float3[:], w: i64, h: i64,
          width: i64, height: i64, raw: bool, normal: bool) {
    for y in height {
        let y0 = y*h;
        let y1 = y0+h;
        for x in width {
            let x0 = x*w;
            let x1 = x0+w;
            var sum = float3_0;
            var total: f32 = 0;
            for j in (y0/height)..((y1+height-1)/height) {
                let v0 = min(y1,(j+1)*height)-max(y0,j*height);
                for i in (x0/width)..((x1+width-1)/width) {
                    let u = min(x1,(i+1)*width)-max(x0,i*width);
                    let weight: f32 = u*v0;
                    let pixel = src[j*w+i];
                    let value = if raw { encode(pixel,normal) } else { pixel };
                    total += weight;
                    sum += (value-sum)*(weight/total);
                }
            }
            out[y*width+x] = sum;
        }
    }
}

fn chain(store: Shading&, pixels: const float3[:], width: i64, height: i64, normal: bool) -> i32 {
    if width == 1 && height == 1 { return -1; }
    var w = width;
    var h = height;
    var size = 0;
    while w > 1 || h > 1 {
        w = max(1,w/2);
        h = max(1,h/2);
        size += w*h;
    }
    let base = store.mip_pixels.len;
    if size > MAX_TEXELS-base {
        store.mip_report.skipped++;
        return -1;
    }
    store.mip_pixels.resize(base+size,float3_0);
    let id = store.mip_levels.len;
    w = width;
    h = height;
    var offset = base;
    var previous = 0;
    while w > 1 || h > 1 {
        let x = max(1,w/2);
        let y = max(1,h/2);
        let next = offset+x*y;
        let raw = offset == base;
        let input = if raw { pixels } else { store.mip_pixels[previous..offset] };
        reduce(store.mip_pixels[offset..next],input,w,h,x,y,raw,normal);
        store.mip_levels.push(Level { offset,x,y });
        previous = offset;
        offset = next;
        w = x;
        h = y;
    }
    store.mip_levels[id].count = store.mip_levels.len-id;
    store.mip_report.images++;
    id as i32
}

fn supported(m: const Material&) -> bool {
    m.projection.space == triplanar::Space.UV && m.shader_id < 0 && m.wear_layer < 0 && !m.unlit_base
}

// Inspect only images that feed the filter. A live film may edit map
// contents in place while the camera and material IDs remain unchanged.
fn prepare(store: Shading&, s: const Scene&) -> Report {
    var wanted: Link[>..] = [];
    wanted.resize(s.textures.len,Link {});
    for &m in s.materials {
        if !supported(m) { continue; }
        if m.normal_texture >= 0 && m.normal_texture < wanted.len { wanted[m.normal_texture].normal = 0; }
        for id in [m.metallic_roughness_texture,m.coat_roughness_texture,m.clearcoat_texture] {
            if id >= 0 && id < wanted.len { wanted[id].data = 0; }
        }
    }
    var stamp = hash(bytes_of(wanted[..]));
    // Combine all uses of each backing image before generating levels.
    // Sampler changes alone can reuse the levels. Changing the alias
    // relationship must invalidate the link table, even for equal bytes.
    var seen = dictionary<ImageSpan,i64> {};
    var aliases: i64[>..] = [];
    aliases.resize(wanted.len,-1);
    for i in wanted.len {
        let item = wanted[i];
        if item.data < 0 && item.normal < 0 { continue; }
        match s.textures[i] {
            Image img => {
                let span = image_span(s,i,img.first,img.width,img.height);
                let prior = seen.get(span);
                if prior {
                    aliases[i] = prior;
                    if item.data >= 0 { wanted[prior].data = 0; }
                    if item.normal >= 0 { wanted[prior].normal = 0; }
                    continue;
                }
                seen.insert(span,i);
                let pixels = image_pixels(s,i);
                if !file_format::texture_size(img.width,img.height) || img.first < 0 ||
                   img.first > pixels.len-img.width*img.height {
                    stamp = hash_combine(stamp,0);
                    continue;
                }
                let values = pixels[img.first..img.first+img.width*img.height];
                stamp = hash_combine(stamp,hash(bytes_of([img.width,img.height])));
                stamp = hash_combine(stamp,hash(bytes_of(values)));
            },
            Procedural _ => { stamp = hash_combine(stamp,0); },
        }
    }
    stamp = hash_combine(stamp,hash(bytes_of(aliases[..])));
    if store.mip_ready && store.mip_stamp == stamp {
        store.mip_report.reused = true;
        return store.mip_report;
    }
    store.mip_ready = true;
    store.mip_stamp = stamp;
    store.mip_report = Report {};
    store.mip_pixels.clear();
    store.mip_levels.clear();
    store.mip_links.clear();
    store.mip_links.resize(s.textures.len,Link {});
    for item,i in wanted {
        if item.data < 0 && item.normal < 0 { continue; }
        if aliases[i] >= 0 {
            store.mip_links[i] = store.mip_links[aliases[i]];
            continue;
        }
        match s.textures[i] {
            Image img => {
                let pixels = image_pixels(s,i);
                if !file_format::texture_size(img.width,img.height) || img.first < 0 ||
                   img.first > pixels.len-img.width*img.height { continue; }
                let values = pixels[img.first..img.first+img.width*img.height];
                var link = Link {};
                if item.data >= 0 { link.data = chain(store,values,img.width,img.height,false); }
                if item.normal >= 0 { link.normal = chain(store,values,img.width,img.height,true); }
                store.mip_links[i] = link;
            },
            Procedural _ => {},
        }
    }
    store.mip_report.levels = store.mip_levels.len;
    store.mip_report.bytes = bytes_of(store.mip_pixels[..]).len+bytes_of(store.mip_levels[..]).len+
                             bytes_of(store.mip_links[..]).len;
    store.mip_report
}
