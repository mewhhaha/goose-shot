namespace decal;
import .baker;
import .unwrap;
import .decals;
import dictionary;

// Validate the actual continuous chart, even where an overlap happens
// to fall between texel centers. Reverse clockwise UV faces only in
// this temporary overlap table. Baking still uses their true handedness.
fn atlas_check(s: const Scene&, mesh: MeshRange, uv_set: u8) -> const u8[:] {
    if uv_set > 1 || (uv_set == 1 && !mesh.has_uv1) { return "missing decal bake UV set"; }
    var points: unwrap::Vertex[>..] = [];
    var tris: unwrap::Triangle[>..] = [];
    let first = mesh.first_vertex;
    for i in first..(first+mesh.vertex_count) {
        let q = if uv_set == 1 { s.uvs1[i] } else { s.uvs[i] };
        points.push(unwrap::Vertex { uv:double2 { q.x,q.y } });
    }
    for f,j in s.faces[mesh.first_face..mesh.first_face+mesh.face_count] {
        let a = (f.x-first) as i32;
        var b = (f.y-first) as i32;
        var c = (f.z-first) as i32;
        let origin = points[a].uv;
        let det = unwrap::det(points[b].uv-origin,points[c].uv-origin);
        if det == 0 { return "missing or degenerate decal bake UVs"; }
        if det < 0 { swap(b,c); }
        tris.push(unwrap::Triangle { a,b,c,0,0,0,j });
    }
    if unwrap::overlap(points,tris) >= 0 { return "overlapping decal bake UVs"; }
    ""
}

fn channels(p: const Projector&) -> i32 {
    if p.opacity == 0 { return 0; }
    let a .= p.paint;
    var bits: i32 = 0;
    if a.color_mix > 0 { bits |= 1; }
    if a.roughness_mix > 0 { bits |= 2; }
    if a.metallic_mix > 0 { bits |= 4; }
    if a.emission_mix > 0 { bits |= 8; }
    if a.normal_mix > 0 { bits |= 16; }
    bits
}

fn evaluate(s: const Scene&, pt: baker::Point, var raw: baker::Maps,
            chosen: const Projector[:], strength: float3) -> baker::Maps {
    let m .= s.materials[s.instances[pt.instance_id].material];
    var shade = texture::factors(m);
    shade.albedo *= raw.color;
    shade.roughness *= raw.roughness;
    shade.metallic *= raw.metallic;
    shade.emission *= raw.emission;
    // Keep vertex tint and opacity on the mesh. The GLB will apply
    // them at draw time, after it reads the new base-color image.
    var surface = pt.surface;
    surface.tint = float4_1;
    // Interpolate in receiver space. Inverting the rounded world point
    // can shift a mark by whole texels on a distant instance.
    let t = s.instances[pt.instance_id].transform;
    let normal = axis(rotate(conjugate(normalize(t.rotation)),surface.g)*t.scale);
    apply_stack(s,surface,float3_0,shade,raw.normal,chosen,Local { pt.local,normal });
    raw.color = shade.albedo;
    raw.roughness = shade.roughness;
    raw.metallic = shade.metallic;
    raw.emission = shade.emission/strength;
    raw
}

// Consume the requested IDs on one receiver. Empty means every ID.
// A bake is under all remaining live layers, so keep the selected
// layers first in each channel. Independent channels commute.
fn bake(s: Scene&, receiver: i32, ids: const i32[:] = [], width: i64 = 512,
        height: i64 = 512, padding: i64 = 4, uv_set: u8 = 0) -> const u8[:] {
    if receiver < 0 || receiver >= s.instances.len { return "invalid decal bake receiver"; }
    let checked = asset::check_scene(s);
    if checked != "" { return checked; }
    let item = s.instances[receiver];
    var m = s.materials[item.material];
    let invalid = atlas_check(s,s.meshes[item.mesh],uv_set);
    if invalid != "" { return invalid; }
    var requested = dictionary<i32,bool> {};
    for id in ids {
        if id < 0 || !requested.insert(id,true) { return "invalid or repeated decal selection"; }
    }
    var chosen: Projector[>..] = [];
    var live: Projector[>..] = [];
    var changed: i32 = 0;
    var skipped: i32 = 0;
    var strength = max3(m.emission,float3_1);
    for &p in s.decals {
        if p.receiver != receiver { live.push(p); continue; }
        let bits = channels(p);
        if ids.len > 0 && !requested.contains(p.id) {
            live.push(p);
            skipped |= bits;
            continue;
        }
        if (skipped & bits) != 0 { return "select lower decal layers on the same channel first"; }
        changed |= bits;
        if (bits & 8) != 0 { strength = max3(strength,p.paint.emission); }
        chosen.push(p);
    }
    if chosen.len == 0 || (ids.len > 0 && chosen.len != ids.len) { return "missing decal selection on receiver"; }
    if changed == 0 { return "selected decals have no enabled paint channels"; }
    let c = baker::Channels { color:(changed & 1) != 0,roughness:(changed & 2) != 0,
        metallic:(changed & 4) != 0,emission:(changed & 8) != 0,normal:(changed & 16) != 0 };
    if c.color { m.albedo = float3_1; }
    if c.roughness { m.roughness = 1; }
    if c.metallic { m.metallic = 1; }
    if c.emission { m.emission = strength; }
    let cfg = baker::Settings { width,height,padding,uv_set,c };
    let problem = baker::bake_with(s,receiver,cfg,m) { scene,pt,raw =>
        evaluate(scene,pt,raw,chosen[..],strength)
    };
    if problem != "" { return problem; }
    s.decals.clear();
    s.decals.append(live);
    ""
}
