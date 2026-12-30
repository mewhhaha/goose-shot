// Bake just the map, leaving the material's linear base color as a separate
// multiplier for both rendering and glTF. Texel (0, 0) is at the top left.
import .textures;
import .asset_common;

struct BakeCorner { x: f64, y: f64, p: float3 }
struct BakeSource {
    pattern: Pattern, uv: bool,
    scale: float2, offset: float2, cosine: f32, sine: f32,
}

fn atlas::corners(s: const Scene&, mesh: MeshRange, transform: Transform,
                  width: i64, height: i64, dst: BakeCorner[>..]&, set: u8 = 0) -> const u8[:] {
    if set > 1 || (set == 1 && (!mesh.has_uv1 ||
        !asset::check_range(mesh.first_vertex,mesh.vertex_count,s.uvs1.len))) {
        return "texture bake needs the selected UV set";
    }
    if !asset::check_range(mesh.first_vertex, mesh.vertex_count, s.positions.len) ||
       !asset::check_range(mesh.first_vertex, mesh.vertex_count, s.uvs.len) ||
       !asset::check_range(mesh.first_face, mesh.face_count, s.faces.len) {
        return "texture bake needs a nonempty mesh with UVs";
    }
    if !asset::valid_transform(transform) { return "invalid texture bake transform"; }
    let rotation = normalize(transform.rotation);
    for i in mesh.first_vertex..mesh.first_vertex + mesh.vertex_count {
        let uv = if set == 1 { s.uvs1[i] } else { s.uvs[i] };
        if !(uv.x >= 0.0 && uv.x <= 1.0 && uv.y >= 0.0 && uv.y <= 1.0) {
            return "texture bake needs finite UVs in [0, 1]";
        }
        let world = rotate(rotation, s.positions[i] * transform.scale) + transform.translation;
        if !finite3(world) { return "invalid texture bake position"; }
        dst.push(BakeCorner { (uv.x as f64)*width - 0.5, (uv.y as f64)*height - 0.5, world });
    }
    return "";
}

// Sort every edge by Y so adjacent triangles compute the same intersection.
// The left and top boundaries own ties. Visit only covered horizontal spans.
fn atlas::triangle(source: const BakeSource&, width: i64, height: i64,
                   var a: BakeCorner, var b: BakeCorner, var c: BakeCorner,
                   pixels: float3[:], mask: u8[:]) -> i64 {
    if a.y > b.y { swap(a, b); }
    if b.y > c.y { swap(b, c); }
    if a.y > b.y { swap(a, b); }
    let bx = b.x - a.x;
    let by = b.y - a.y;
    let cx = c.x - a.x;
    let cy = c.y - a.y;
    let area = bx*cy - by*cx;
    if area == 0.0 { return 0; }
    let long_edge = cx/cy;
    let upper = if by == 0.0 { 0.0 } else { bx/by };
    let lower = if b.y == c.y { 0.0 } else { (c.x-b.x)/(c.y-b.y) };
    let inv = 1.0 / area;
    let ab = b.p - a.p;
    let ac = c.p - a.p;
    let top = ceil(a.y) as i64;
    let end = ceil(c.y) as i64;
    var count = 0;
    for y in top..end {
        let dy = y - a.y;
        let x1 = a.x + dy*long_edge;
        let x2 = if y < b.y { a.x + dy*upper } else { b.x + (y-b.y)*lower };
        let left = ceil(min(x1,x2)) as i64;
        let right = ceil(max(x1,x2)) as i64;
        let v: f32 = (y + 0.5) / height;
        for x in left..right {
            let i = y*width + x;
            if mask[i] != 0 {
                // A UV pattern is independent of the surface underneath.
                if source.uv { continue; }
                return -1;
            }
            var uv = float2_0;
            var point = float3_0;
            if source.uv {
                let u: f32 = (x + 0.5) / width;
                let tx = u * source.scale.x;
                let ty = v * source.scale.y;
                uv = float2 { source.cosine*tx - source.sine*ty + source.offset.x,
                              source.sine*tx + source.cosine*ty + source.offset.y };
            } else {
                let dx = x - a.x;
                let w1 = ((dx*cy - dy*cx)*inv) as f32;
                let w2 = ((dy*bx - dx*by)*inv) as f32;
                point = float3 { a.p.x + w1*ab.x + w2*ac.x,
                                 a.p.y + w1*ab.y + w2*ac.y,
                                 a.p.z + w1*ab.z + w2*ac.z };
            }
            pixels[i] = texture::pattern(source.pattern, uv, point);
            mask[i] = 1;
            count++;
        }
    }
    return count;
}

// Bilinear sampling repeats at the atlas boundaries. A chart touching an
// outer edge can therefore need padding on the opposite side.
fn atlas::neighbors(i: i64, width: i64, count: i64) -> i64[8] {
    let x = i % width;
    let row = i - x;
    let left = if x == 0 { width-1 } else { x-1 };
    let right = if x+1 == width { 0 } else { x+1 };
    let above = if row == 0 { count-width } else { row-width };
    let below = if row+width == count { 0 } else { row+width };
    return [row+left, row+right, above+x, below+x,
            above+left, above+right, below+left, below+right];
}

// Seed the first ring in one pass. Later rings visit only the frontier.
// Copy a single color so neighbors from different islands never mix.
fn atlas::dilate(pixels: float3[:], mask: u8[:], width: i64, padding: i64) {
    var queue: i32[>..] = [];
    for i in mask.len {
        if mask[i] != 0 { continue; }
        for src in neighbors(i, width, mask.len) {
            if mask[src] != 1 { continue; }
            pixels[i] = pixels[src];
            mask[i] = 2;
            if padding > 1 { queue.push(i as i32); }
            break;
        }
    }
    var start = 0;
    for ring in 1..padding {
        let end = queue.len;
        if start == end { break; }
        for j in start..end {
            let src = queue[j];
            for i in neighbors(src, width, mask.len) {
                if mask[i] != 0 { continue; }
                pixels[i] = pixels[src];
                mask[i] = 2;
                if ring+1 < padding { queue.push(i as i32); }
            }
        }
        start = end;
    }
}

fn atlas::fill(source: const BakeSource&, mesh: MeshRange, corners: const BakeCorner[:],
               faces: const int3[:], width: i64, height: i64, padding: i64,
               pixels: float3[:]) -> const u8[:] {
    var mask: u8[>..] = [];
    mask.resize(pixels.len, 0);
    var covered = 0;
    for f in faces {
        let a = f.x - mesh.first_vertex;
        let b = f.y - mesh.first_vertex;
        let c = f.z - mesh.first_vertex;
        if a < 0 || b < 0 || c < 0 || a >= corners.len || b >= corners.len || c >= corners.len {
            return "texture bake face index outside its mesh";
        }
        let n = triangle(source, width, height, corners[a], corners[b], corners[c], pixels, mask);
        if n < 0 { return "world-space texture bake needs non-overlapping UVs"; }
        covered += n;
    }
    if covered == 0 { return "no texel centers covered by mesh UVs"; }
    if padding > 0 && covered < pixels.len { dilate(pixels, mask, width, padding); }
    return "";
}

// Material names refer to immutable slices of look_text.
fn atlas::copy_material(s: Scene&, source: i32, material: Material) -> i32 {
    let id = add_material(s,material);
    if source >= 0 && source < s.material_names.len && s.material_names[source].size > 0 {
        let label = s.material_names[source];
        if id >= s.material_names.len { s.material_names.resize(id+1,LookName {}); }
        s.material_names[id] = label;
    }
    return id;
}

fn bake_texture(s: Scene&, instance_id: i64, width: i64, height: i64,
                padding: i64 = 4) -> i32, const u8[:] {
    if !file_format::texture_size(width, height) || padding < 0 {
        return -1, "invalid texture bake size or padding";
    }
    if instance_id < 0 || instance_id >= s.instances.len { return -1, "invalid texture bake instance"; }
    let obj = s.instances[instance_id];
    if obj.original >= 0 { return -1, "reset material variant before baking"; }
    if obj.mesh < 0 || obj.mesh >= s.meshes.len || obj.material < 0 || obj.material >= s.materials.len {
        return -1, "invalid texture bake mesh or material";
    }
    var m = s.materials[obj.material];
    if m.shader_id >= 0 { return -1, "use shader::bake for a live graph"; }
    if m.wear_layer >= 0 { return -1, "use wear::bake for a mixed surface"; }
    if m.texture < 0 || m.texture >= s.textures.len { return -1, "missing procedural color map"; }
    let pattern = match s.textures[m.texture] {
        Procedural p => p.pattern,
        Image _ => { return -1, "expected a procedural color map"; },
    };
    if !texture::valid_rgb(pattern.a) || !texture::valid_rgb(pattern.b) ||
       !finite3(pattern.scale) || !finite3(pattern.offset) || !is_finite(pattern.warp) ||
       !texture::finite2(m.uv_scale) || !texture::finite2(m.uv_offset) ||
       !is_finite(m.uv_rotation) || abs(m.uv_rotation) > 1e12 {
        return -1, "invalid procedural color map or UV transform";
    }
    // The image will be addressed by the original mesh UVs. Resetting the
    // material transform would also move its other texture slots.
    let shared_uv = m.normal_texture >= 0 || m.metallic_roughness_texture >= 0 ||
                    m.emission_texture >= 0 || m.occlusion_texture >= 0 || has_layer_maps(m);
    if shared_uv && (m.uv_scale != float2_1 || m.uv_offset != float2_0 || m.uv_rotation != 0.0) {
        return -1, "baking with other material maps requires an identity UV transform";
    }
    let mesh = s.meshes[obj.mesh];
    var corners: BakeCorner[>..] = [];
    let err = atlas::corners(s, mesh, obj.transform, width, height, corners, m.uv_sets.base_color);
    if err.len != 0 { return -1, err; }
    let uv = pattern.use_uv || pattern.kind == PatternKind.Checker;
    let source = BakeSource { pattern, uv, m.uv_scale, m.uv_offset,
                              trig::cos(m.uv_rotation), trig::sin(m.uv_rotation) };

    // Rasterize directly into a new tail of the scene's image storage. On
    // failure discard the tail before publishing any texture or material.
    let first = s.texels.len;
    s.texels.resize(first + width*height, float3_0);
    let faces = s.faces[mesh.first_face..mesh.first_face+mesh.face_count];
    let failure = atlas::fill(source, mesh, corners, faces, width, height, padding, s.texels[first..]);
    if failure.len != 0 {
        s.texels.resize(first);
        return -1, failure;
    }
    let id = s.textures.len as i32;
    s.textures.push(Texture.Image { first, width, height });
    m.texture = id;
    m.uv_scale = float2_1;
    m.uv_offset = float2_0;
    m.uv_rotation = 0.0;
    atlas::bind_material(s,instance_id,m);
    return id, "";
}

// Keep texture edits on this instance even when the previous material
// is referenced only by an inactive variant on another placement.
fn atlas::bind_material(s: Scene&, instance_id: i64, m: Material) {
    let obj = s.instances[instance_id];
    var shared = false;
    for other, i in s.instances {
        if i != instance_id && (other.material == obj.material || other.original == obj.material) {
            shared = true;
            break;
        }
    }
    for entry in s.variant_maps {
        if entry.material == obj.material { shared = true; break; }
    }
    for layer in s.wear_layers {
        if layer.exposed == obj.material || layer.base == obj.material { shared = true; break; }
    }
    if shared {
        let copy = atlas::copy_material(s,obj.material,m);
        s.instances[instance_id].material = copy;
    } else {
        s.materials[obj.material] = m;
    }
}
