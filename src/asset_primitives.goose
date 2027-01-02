namespace asset;
import .asset_images;
import .asset_json;
import .asset_morph;
import .asset_variants;

fn default_gltf_material() -> Material {
    Material { albedo: float3_1, roughness: 1.0, metallic: 1.0, coat_roughness: 0.0 }
}

fn read_materials(s: Scene&, root: json::Node&, path: const u8[:], views: const View[:],
                  with_maps: bool, required_coat: bool) -> const u8[:] {
    var refs = MapSources {};
    if with_maps {
        let issue = read_sources(refs,root,s);
        if issue.len != 0 { return issue; }
    }
    var item = array_first(json::member(root, "materials"));
    while item {
        let pbr = json::member(item, "pbrMetallicRoughness");
        let extensions = json::member(item, "extensions");
        let coat = json::member(extensions, "KHR_materials_clearcoat");
        let brush = json::member(extensions,"KHR_materials_anisotropy");
        let sheen = json::member(extensions,"KHR_materials_sheen");
        var fuzz: f32[3] = [0;3];
        let angle,valid_angle = signed_factor(json::member(brush,"anisotropyRotation"),0.0);
        if (brush && !object(brush)) || (sheen && !object(sheen)) || !valid_angle ||
           !numbers(json::member(sheen,"sheenColorFactor"),fuzz) {
            return "invalid glTF anisotropy or sheen";
        }
        let transmission = json::member(extensions, "KHR_materials_transmission");
        let ior = json::member(extensions, "KHR_materials_ior");
        let emission = json::member(extensions, "KHR_materials_emissive_strength");
        let unlit = json::member(extensions, "KHR_materials_unlit");
        let volume = json::member(extensions,"KHR_materials_volume");
        let thickness = scalar(json::member(volume,"thicknessFactor"),if volume { 0 } else { -1 });
        let distance_field = json::member(volume,"attenuationDistance");
        let attenuation = scalar(distance_field,0);
        var absorption: f32[3] = [1;3];
        if volume && (!object(volume) || unlit || json::member(extensions,"KHR_materials_pbrSpecularGlossiness") ||
                      thickness < 0 || (distance_field && attenuation <= 0) ||
                      !numbers(json::member(volume,"attenuationColor"),absorption)) {
            return "invalid glTF volume extension";
        }
        let reflection = json::member(extensions,"KHR_materials_specular");
        var tint: f32[3] = [1;3];
        if reflection && (!object(reflection) || unlit || json::member(extensions,"KHR_materials_pbrSpecularGlossiness") ||
                          !numbers(json::member(reflection,"specularColorFactor"),tint)) {
            return "invalid glTF specular extension";
        }
        if (coat && !object(coat)) || (transmission && !object(transmission)) ||
           (ior && !object(ior)) || (emission && !object(emission)) || (unlit && !object(unlit)) {
            return "invalid glTF material extension";
        }
        if with_maps && required_coat && json::member(coat, "clearcoatNormalTexture") {
            return "unsupported clearcoatNormalTexture in required KHR_materials_clearcoat";
        }
        var rgba: f32[4] = [1.0; 4];
        var rgb: f32[3] = [0.0; 3];
        let energy = scalar(json::member(emission, "emissiveStrength"), 1.0);
        if !object(item) || (pbr && !object(pbr)) || energy < 0.0 ||
           !numbers(json::member(pbr, "baseColorFactor"), rgba) ||
           !numbers(json::member(item, "emissiveFactor"), rgb) {
            return "invalid glTF material colors";
        }
        let mode = json::member(item,"alphaMode");
        let alpha, found = json::as_string(mode);
        if mode && (!found || (alpha != "MASK" && alpha != "OPAQUE" && alpha != "BLEND")) {
            return "invalid glTF alphaMode";
        }
        let sides = json::member(item,"doubleSided");
        let both, valid_sides = json::as_bool(sides);
        if sides && !valid_sides { return "invalid glTF doubleSided"; }
        var m = Material {
            albedo: v(rgba[0], rgba[1], rgba[2]),
            roughness: scalar(json::member(pbr, "roughnessFactor"), 1.0),
            metallic: scalar(json::member(pbr, "metallicFactor"), 1.0),
            emission: v(rgb[0], rgb[1], rgb[2]) * energy,
            ior: scalar(json::member(ior, "ior"), 1.5),
            clearcoat: scalar(json::member(coat, "clearcoatFactor"), 0.0),
            coat_roughness: scalar(json::member(coat, "clearcoatRoughnessFactor"), 0.0),
            transmission: scalar(json::member(transmission, "transmissionFactor"), 0.0),
            alpha: rgba[3], alpha_mask: alpha == "MASK",
            alpha_cutoff: scalar(json::member(item,"alphaCutoff"),0.5),
            anisotropy: scalar(json::member(brush,"anisotropyStrength"),0.0), anisotropy_rotation:angle,
            sheen_color:v(fuzz[0],fuzz[1],fuzz[2]),
            sheen_roughness:scalar(json::member(sheen,"sheenRoughnessFactor"),0.0),
            alpha_blend: alpha == "BLEND", double_sided: both,
            specular: scalar(json::member(reflection,"specularFactor"),1),
            specular_color: v(tint[0],tint[1],tint[2]),
            thickness: thickness, attenuation_color: v(absorption[0],absorption[1],absorption[2]),
            attenuation_distance: attenuation,
        };
        let extras,_ = json::as_string(json::member(item,"extras"));
        var tree: json::Node[>..] = [];
        var bytes: u8[>..] = [];
        let metadata .= gltf_json(extras,tree,bytes);
        let frost = json::member(metadata,"gooseShotRoughTransmission");
        if frost {
            if integer(frost,-1) != 1 { return "invalid Goose Shot rough transmission version"; }
            m.rough_transmission = true;
        }
        let scatter = json::member(metadata,"gooseShotSubsurface");
        if scatter {
            var radius: f32[3] = [0;3];
            let radii = json::member(scatter,"radius");
            if integer(json::member(scatter,"version")) != 1 || !radii || !numbers(radii,radius) {
                return "invalid Goose Shot subsurface settings";
            }
            m.subsurface = scalar(json::member(scatter,"weight"),-1);
            m.subsurface_radius = v(radius[0],radius[1],radius[2]);
        }
        if !valid_material(m) { return "invalid glTF material factors"; }
        // Validate the base color as a unit factor before using it as
        // emission. Zero albedo and IOR 1 remove diffuse and Fresnel terms.
        if unlit {
            let base = m.albedo;
            m = Material { albedo: float3_0, roughness: 1.0, emission: base, ior: 1.0, coat_roughness: 0.0,
                           alpha: m.alpha, alpha_mask: m.alpha_mask, alpha_cutoff: m.alpha_cutoff,
                           unlit_base: true, subsurface: m.subsurface, subsurface_radius: m.subsurface_radius,
                           rough_transmission:m.rough_transmission,
                           alpha_blend:m.alpha_blend, double_sided:m.double_sided };
        }
        let err = read_maps(m, s, item, pbr, path, views, refs, with_maps, object(unlit));
        if err.len != 0 { return err; }
        s.materials.push(m);
        let name = json::member(item,"name");
        if name {
            let label,ok = json::as_string(name);
            if !ok || name_material(s,s.materials.len-1,label).len > 0 { return "invalid material name"; }
        }
        item .= item.next;
    }
    return "";
}

struct PrimitiveKey { p: i64, n: i64, uv: i64, uv1: i64, indices: i64, mode: i64, color: i64 = -1, tangent: i64 = -1 }
fn hash(k: PrimitiveKey) -> u64 {
    let a = hash_combine(::hash(k.p), ::hash(k.n));
    let b = hash_combine(hash_combine(::hash(k.uv),::hash(k.uv1)), ::hash(k.indices));
    let c = hash_combine(::hash(k.mode),::hash(k.color));
    hash_combine(hash_combine(a,b),hash_combine(c,::hash(k.tangent)))
}

fn read_tangents(s: Scene&, range: MeshRange, mesh: i32, id: i64, views: const View[:],
                 accessors: json::Node?[:], morph: bool) -> const u8[:] {
    if attribute_count(accessors,id) != range.vertex_count { return "invalid glTF TANGENT count"; }
    if range.vertex_count > 536870912/16-s.tangents.len { return "glTF tangent storage exceeds 512 MiB"; }
    var scratch: u8[>..] = [];
    let tangent = stream(views,accessors,id,4,scratch);
    if tangent.count == 0 || tangent.count != range.vertex_count { return "invalid glTF TANGENT accessor"; }
    s.tangent_streams.push(TangentStream { mesh,s.tangents.len });
    for i in tangent.count {
        let t = read3(tangent,i);
        let hand = component_float(tangent,i*tangent.stride+12);
        let len = length_sq(t);
        if !finite(len) || len <= 0.0 || abs(hand) != 1.0 {
            return "invalid glTF tangent direction or handedness";
        }
        // Keep valid authored float bits. Normalize only after applying
        // all deltas when evaluating a morphing primitive.
        let current = s.normals[range.first_vertex+i];
        if morph || (abs(len-1.0) < 1e-6 && abs(dot(t,current)) < 1e-6) {
            s.tangents.push(float4 { t.x,t.y,t.z,hand });
        } else { s.tangents.push(orthogonal_tangent(t,current,hand)); }
    }
    return "";
}

fn read_geometry(s: Scene&, key: PrimitiveKey, views: const View[:],
                 accessors: json::Node?[:], item: json::Node? = null, coord: i64 = 0,
                 weights: const f32[:] = []) -> const u8[:] {
    var sp: u8[>..] = [];
    var sn: u8[>..] = [];
    var st: u8[>..] = [];
    var st1: u8[>..] = [];
    var sc: u8[>..] = [];
    var si: u8[>..] = [];
    let p = stream(views, accessors, key.p, 3, sp);
    let n = stream(views, accessors, key.n, 3, sn);
    let uv = stream(views, accessors, key.uv, 2, st);
    let uv1 = stream(views, accessors, key.uv1, 2, st1);
    var channels = 4;
    if key.color >= 0 && key.color < accessors.len {
        let kind,_ = json::as_string(json::member(accessors[key.color],"type"));
        if kind == "VEC3" { channels = 3; }
    }
    let colors = stream(views,accessors,key.color,channels,sc,StreamRole.Color);
    if key.color != -1 && (colors.count == 0 || colors.count != p.count) { return "invalid COLOR_0 accessor"; }
    let indices = stream(views, accessors, key.indices, 1, si);
    if p.count == 0 || (key.n != -1 && n.count != p.count) ||
       (key.uv1 != -1 && uv1.count != p.count) || (key.uv != -1 && uv.count != p.count) || (key.indices != -1 && indices.count == 0) {
        return "invalid or unsupported glTF vertex or index accessor";
    }
    let count = if indices.count == 0 { p.count } else { indices.count };
    if count < 3 || (key.mode == 4 && count % 3 != 0) { return "invalid glTF triangle count"; }
    let v0 = s.positions.len;
    let f0 = s.faces.len;
    if p.count + v0 > 2147483647 { return "mesh exceeds the index limit"; }
    if key.color >= 0 && s.colors.len == 0 { for i in v0 { s.colors.push(float4_1); } }
    if key.uv1 >= 0 && s.uvs1.len == 0 { for i in v0 { s.uvs1.push(float2_0); } }
    for i in p.count {
        let point = read3(p, i);
        let normal = if n.count == 0 { float3_0 } else { read3(n, i) };
        let tex = if uv.count == 0 { float2_0 } else { read_uv(uv, i) };
        if !finite(point) || !finite(normal) || !finite(tex.x) || !finite(tex.y) {
            return "non-finite glTF vertex attribute";
        }
        s.positions.push(point);
        s.normals.push(if n.count == 0 || item { normal } else { file_normal(normal) });
        s.uvs.push(tex);
        if key.color >= 0 {
            let at = i*colors.stride;
            let step = component_width(colors.component);
            let tint = float4 { component_float(colors,at),component_float(colors,at+step),
                component_float(colors,at+2*step),if channels == 3 { 1.0 } else { component_float(colors,at+3*step) } };
            if !valid_color(tint) { return "COLOR_0 values must be in [0,1]"; }
            s.colors.push(tint);
        } else if s.colors.len > 0 { s.colors.push(float4_1); }
        if key.uv1 >= 0 {
            let second = read_uv(uv1,i);
            if !finite(second.x) || !finite(second.y) { return "non-finite TEXCOORD_1"; }
            s.uvs1.push(second);
        } else if s.uvs1.len > 0 { s.uvs1.push(float2_0); }
    }
    var a: i32 = 0;
    var b: i32 = 0;
    for i in count {
        let idx = read_index(indices, i);
        if idx >= p.count { return "glTF triangle index out of bounds"; }
        let c = (v0 + idx) as i32;
        if key.mode == 4 {
            if i % 3 == 2 { s.faces.push(int3 { a, b, c }); }
        } else if i >= 2 {
            // Alternating strip triangles have reversed index order.
            let flip = key.mode == 5 && i % 2 == 1;
            s.faces.push(if flip { int3 { b, a, c } } else { int3 { a, b, c } });
        }
        if i == 0 || key.mode != 6 { a = if i == 0 { c } else { b }; }
        b = c;
    }
    let range = MeshRange { v0, p.count, f0, s.faces.len - f0, key.uv1 >= 0, key.color >= 0 };
    if item {
        let start = if key.tangent == -1 { -1 } else { s.tangents.len };
        if start >= 0 {
            let failed = read_tangents(s,range,s.meshes.len as i32,key.tangent,views,accessors,true);
            if failed.len > 0 { return failed; }
        }
        // A pose has one weight per target, even at zero. With no
        // weights an editable skin needs the original attribute values.
        if weights.len > 0 {
            let err = apply_targets(s,range,item,coord,weights,views,accessors,start);
            if err.len != 0 { return err; }
        }
    }
    // Keep an absent NORMAL stream zero until all vertex-indexed
    // operations, including morphs and joint weighting, have finished.
    s.meshes.push(range);
    return "";
}

struct Primitive { mesh: i32, material: i32, morph: i64 = -1, attributes: json::Node? = null, mapping: i32 = -1, tangent: i32 = -1 }
struct MorphSource { item: json::Node?, key: PrimitiveKey, coord: i64 }
struct Variant { mesh: i32, tangent: i32 }
struct MorphKey { source: i64, weights: MorphWeights }

fn hash(k: MorphKey) -> u64 {
    var h = ::hash(k.source);
    for w in k.weights { h = hash_combine(h, ::hash(w)); }
    return h;
}

// Only morphing primitives are deferred. Materialize one local mesh per
// distinct weight vector, with no unused copy of the undeformed geometry.
struct ShearedPlacement { instance: i64, world: float4x4 }
root struct MeshPlan {
    shears: ShearedPlacement[>..] = [],
    parts: Primitive[>..] = [],
    meshes: Span[>..] = [],
    sources: MorphSource[>..] = [],
    weights: MorphWeights[>..] = [],
    variants: dictionary<MorphKey, Variant> = dictionary<MorphKey, Variant> {},
    remaining_bytes: i64 = 536870912,
    remaining_deltas: i64 = 134217728,
}

fn read_primitives(s: Scene&, root: json::Node&, views: const View[:],
                   accessors: json::Node?[:], plan: MeshPlan&) -> const u8[:] {
    var seen = dictionary<PrimitiveKey, i32> {};
    var frames = dictionary<PrimitiveKey, i32> {};
    let default_id = s.materials.len;
    var mesh = array_first(json::member(root, "meshes"));
    while mesh {
        let first = plan.parts.len;
        var count = 0;
        var item = array_first(json::member(mesh, "primitives"));
        while item {
            let attrs = json::member(item, "attributes");
            let mode = integer(json::member(item, "mode"), 4);
            if mode != 4 && mode != 5 && mode != 6 { return "glTF primitive must contain triangles"; }
            var material = integer(json::member(item, "material"));
            if material == -1 {
                if s.materials.len == default_id { s.materials.push(default_gltf_material()); }
                material = default_id;
            } else if material < 0 || material >= default_id {
                return "glTF material index out of bounds";
            }
            let uv0 = uv_accessor(attrs,0);
            let uv1 = uv_accessor(attrs,1);
            // Retain a lone TEXCOORD_1 as the legacy primary input as well.
            let coord = if uv0 < 0 && uv1 >= 0 { 1 } else { 0 };
            let uv = if coord == 0 { uv0 } else { uv1 };
            for slot in MAP_SLOTS {
                let m .= s.materials[material];
                if map_texture(m,slot) < 0 { continue; }
                let selected = map_uv(m,slot);
                if (selected == 0 && uv0 < 0) || (selected == 1 && uv1 < 0) {
                    return missing_uv(material,plan.parts.len,selected);
                }
            }
            let head,problem = read_mappings(s,item,default_id,plan.parts.len,uv0,uv1);
            if problem.len > 0 { return problem; }
            let key = PrimitiveKey {
                integer(json::member(attrs, "POSITION")),
                integer(json::member(attrs, "NORMAL")),
                uv,uv1,
                integer(json::member(item, "indices")),
                mode,integer(json::member(attrs,"COLOR_0")),
                // glTF specifies flat normals and no authored tangent if NORMAL is missing.
                if json::member(attrs,"NORMAL") { integer(json::member(attrs,"TANGENT")) } else { -1 },
            };
            let targets = json::member(item, "targets");
            if targets {
                let n = array_len(targets);
                if n < 1 || (count > 0 && n != count) { return "inconsistent glTF morph target count"; }
                if n > MAX_MORPH_TARGETS { return "glTF mesh exceeds 256 morph targets"; }
                count = n;
                plan.parts.push(Primitive { -1, material as i32, plan.sources.len, attrs,head });
                plan.sources.push(MorphSource { item, key, coord });
            } else {
                // Accessors may share the same positions and UVs while
                // providing different tangent frames per primitive.
                var base = key;
                base.tangent = -1;
                let mesh_id = seen.get_or_insert(base,s.meshes.len as i32);
                if mesh_id == s.meshes.len {
                    let err = read_geometry(s,base,views,accessors);
                    if err.len != 0 { return err; }
                }
                var frame: i32 = -1;
                if key.tangent != -1 {
                    frame = frames.get_or_insert(key,s.tangent_streams.len as i32);
                    if frame == s.tangent_streams.len {
                        let range = s.meshes[mesh_id];
                        let err = read_tangents(s,range,mesh_id,key.tangent,views,accessors,false);
                        if err.len > 0 { return err; }
                    }
                }
                plan.parts.push(Primitive { mesh_id,material as i32,-1,attrs,head,frame });
            }
            item .= item.next;
        }
        if plan.parts.len == first { return "glTF mesh has no primitives"; }
        var defaults = -1;
        let field = json::member(mesh,"weights");
        if field {
            var w: MorphWeights = [];
            if !read_weights(field,count,w) { return "invalid glTF mesh morph weights"; }
            defaults = plan.weights.len;
            plan.weights.push(w);
        }
        plan.meshes.push(Span { first, plan.parts.len, count, defaults });
        mesh .= mesh.next;
    }
    if plan.meshes.len == 0 { return "glTF contains no meshes"; }
    return "";
}

// A small input can reference one large primitive from many differently
// weighted nodes. Bound both expanded storage and vertex-target work before
// opening any sparse accessors for the new variant.
fn reserve_morph(plan: MeshPlan&, key: PrimitiveKey, count: i64, accessors: json::Node?[:]) -> bool {
    let vertices = attribute_count(accessors,key.p);
    let indices = if key.indices == -1 { vertices } else { attribute_count(accessors,key.indices) };
    if vertices < 1 || indices < 3 || plan.variants.count > 65536 ||
       (key.color != -1 && attribute_count(accessors,key.color) != vertices) ||
       (key.tangent != -1 && attribute_count(accessors,key.tangent) != vertices) ||
       (key.n != -1 && attribute_count(accessors,key.n) != vertices) ||
       (key.uv1 != -1 && attribute_count(accessors,key.uv1) != vertices) ||
       (key.uv != -1 && attribute_count(accessors,key.uv) != vertices) { return false; }
    let faces = if key.mode == 4 { indices/3 } else { indices-2 };
    let aux = (if key.color >= 0 { 16 } else { 0 })+(if key.tangent >= 0 { 16 } else { 0 });
    plan.remaining_bytes -= ((if key.uv1 >= 0 { 40 } else { 32 })+aux)*vertices + 12*faces;
    plan.remaining_deltas -= vertices*count;
    return plan.remaining_bytes >= 0 && plan.remaining_deltas >= 0;
}

fn mesh_parts(s: Scene&, plan: MeshPlan&, current: Primitive[>..]&,
              id: i64, field: json::Node?, sampled: i64,
              views: const View[:], accessors: json::Node?[:]) -> const Primitive[:], const u8[:] {
    let span = plan.meshes[id];
    let parts = plan.parts[span.start..span.end];
    if span.targets == 0 && !field { return parts, ""; }
    var weights: MorphWeights = [];
    if field {
        if !read_weights(field,span.targets,weights) { return parts[..0], "invalid glTF node morph weights"; }
    } else if span.defaults >= 0 { weights = plan.weights[span.defaults]; }
    else { for i in span.targets { weights.push(0.0); } }
    if sampled >= 0 { weights = plan.weights[sampled]; }

    for part in parts {
        if part.morph < 0 { current.push(part); continue; }
        let variant = MorphKey { part.morph, weights };
        let source = plan.sources[part.morph];
        let frame: i32 = if source.key.tangent >= 0 { s.tangent_streams.len as i32 } else { -1 };
        let resource = plan.variants.get_or_insert(variant,Variant { s.meshes.len as i32,frame });
        if resource.mesh == s.meshes.len {
            if !reserve_morph(plan, source.key, weights.len, accessors) {
                return parts[..0], "invalid or oversized glTF morph geometry";
            }
            let err = read_geometry(s, source.key, views, accessors, source.item, source.coord, weights);
            if err.len != 0 { return parts[..0], err; }
        }
        current.push(Primitive { resource.mesh,part.material,-1,part.attributes,part.mapping,resource.tangent });
    }
    return current[..], "";
}
