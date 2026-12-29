namespace asset;
import .asset_common;
import dictionary;

// OBJ indices refer to three independent lists. Split vertices at normal and
// texture seams, while retaining indexed topology inside each object.
struct Corner { p: i64, uv: i64, n: i64 }
fn hash(c: Corner) -> u64 { hash_combine(hash_combine(::hash(c.p), ::hash(c.uv)), ::hash(c.n)) }

fn token(line: const u8[:], at: i64&) -> const u8[:] {
    while at < line.len && is_space(line[at]) { at++; }
    let start = at;
    while at < line.len && !is_space(line[at]) && line[at] != '#' { at++; }
    return line[start..at];
}

fn obj_index(field: const u8[:], count: i64) -> i64 {
    let n, ok = parse_int(field);
    if !ok || n == 0 || n > count || n < -count { return -1; }
    return if n < 0 { count + n } else { n - 1 };
}

fn obj_corner(field: const u8[:], np: i64, nt: i64, nn: i64) -> Corner, bool {
    let pos, rest, slash = split_once(field, '/');
    var c = Corner { obj_index(pos, np), -1, -1 };
    if c.p < 0 { return c, false; }
    if !slash { return c, true; }
    let tex, norm, has_n = split_once(rest, '/');
    if tex.len != 0 {
        c.uv = obj_index(tex, nt);
        if c.uv < 0 { return c, false; }
    } else if !has_n { return c, false; }
    if has_n {
        c.n = obj_index(norm, nn);
        if c.n < 0 { return c, false; }
    }
    return c, true;
}

fn obj_end(s: Scene&, v0: i64, f0: i64, missing: bool) {
    if f0 == s.faces.len { return; }
    let range = MeshRange { v0, s.positions.len - v0, f0, s.faces.len - f0 };
    if missing { generate_normals(s, range); }
    let id = s.meshes.len as i32;
    s.meshes.push(range);
    s.instances.push(Instance { mesh: id, material: 0 });
}

// Project polygon turns onto the area normal. A fan handles convex faces in
// linear time. Concave faces need ear clipping to keep triangles inside the
// boundary. Evaluate orientation in double precision for thin polygons.
fn position64(s: const Scene&, i: i32) -> double3 {
    let p = s.positions[i];
    double3 { p.x, p.y, p.z }
}

fn turn(normal: double3, a: double3, b: double3, c: double3) -> f64 {
    dot(normal, cross(b - a, c - a))
}

fn polygon(s: Scene&, corners: const i32[:]) -> bool {
    if corners.len == 3 {
        s.faces.push(int3 { corners[0], corners[1], corners[2] });
        return true;
    }
    let origin = position64(s, corners[0]);
    var normal = double3_0;
    for i in 2..corners.len {
        normal += cross(position64(s, corners[i-1]) - origin, position64(s, corners[i]) - origin);
    }
    if normal == double3_0 { return false; }
    var fan = true;
    for i in 2..corners.len {
        let b = position64(s, corners[i-1]);
        let c = position64(s, corners[i]);
        if turn(normal, origin, b, c) <= 0.0 { fan = false; break; }
    }
    if fan {
        for i in 2..corners.len { s.faces.push(int3 { corners[0], corners[i-1], corners[i] }); }
        return true;
    }

    var active: i32[>..] = [];
    active.append(corners);
    while active.len > 2 {
        var found = false;
        for i in active.len {
            let prev = if i == 0 { active.len - 1 } else { i - 1 };
            let next = if i + 1 == active.len { 0 } else { i + 1 };
            let a = position64(s, active[prev]);
            let b = position64(s, active[i]);
            let c = position64(s, active[next]);
            if turn(normal, a, b, c) <= 0.0 { continue; }
            var inside = false;
            for k in active.len {
                if k == i || k == prev || k == next { continue; }
                let p = position64(s, active[k]);
                if turn(normal,a,b,p) >= 0.0 && turn(normal,b,c,p) >= 0.0 &&
                   turn(normal,c,a,p) >= 0.0 { inside = true; break; }
            }
            if inside { continue; }
            s.faces.push(int3 { active[prev], active[i], active[next] });
            for k in i+1..active.len { active[k-1] = active[k]; }
            active.pop();
            found = true;
            break;
        }
        if !found { return false; }
    }
    return true;
}

fn read_obj(s: Scene&, data: const u8[:]) -> const u8[:] {
    var positions: float3[>..] = [];
    var normals: float3[>..] = [];
    var uvs: float2[>..] = [];
    var indices = dictionary<Corner, i32> {};
    var corners: i32[>..] = [];
    var v0 = 0;
    var f0 = 0;
    var missing = false;
    var cursor = 0;
    s.materials.push(Material {});
    while cursor < data.len {
        let begin = cursor;
        while cursor < data.len && data[cursor] != '\n' && data[cursor] != '\r' { cursor++; }
        let line = data[begin..cursor];
        cursor++;
        var at = 0;
        let tag = token(line, at);
        if tag == "v" || tag == "vn" || tag == "vt" {
            let x, ox = parse_flt(token(line, at));
            let y, oy = parse_flt(token(line, at));
            if !ox || !oy || !fits_float(x) || !fits_float(y) { return "OBJ has invalid coordinates"; }
            if tag == "vt" {
                uvs.push(float2 { x as f32, (1.0 - y) as f32 });
                continue;
            }
            let z, oz = parse_flt(token(line, at));
            if !oz || !fits_float(z) { return "OBJ needs a finite third coordinate"; }
            let p = v(x as f32, y as f32, z as f32);
            if tag == "v" { positions.push(p); }
            else { normals.push(unit_normal(p)); }
        } else if tag == "f" {
            corners.clear();
            loop {
                let field = token(line, at);
                if field.len == 0 { break; }
                let c, ok = obj_corner(field, positions.len, uvs.len, normals.len);
                if !ok { return "OBJ face index is invalid or out of range"; }
                let idx = indices.get_or_insert(c, s.positions.len as i32);
                if idx == s.positions.len {
                    s.positions.push(positions[c.p]);
                    s.normals.push(if c.n >= 0 { normals[c.n] } else { float3_0 });
                    s.uvs.push(if c.uv >= 0 { uvs[c.uv] } else { float2_0 });
                    if c.n < 0 { missing = true; }
                }
                corners.push(idx);
            }
            if corners.len < 3 { return "OBJ face needs at least three corners"; }
            if !polygon(s, corners) { return "unable to triangulate OBJ polygon"; }
        } else if (tag == "o" || tag == "g") && f0 != s.faces.len {
            obj_end(s, v0, f0, missing);
            indices.clear();
            v0 = s.positions.len;
            f0 = s.faces.len;
            missing = false;
        }
    }
    obj_end(s, v0, f0, missing);
    if s.faces.len == 0 { return "OBJ contains no faces"; }
    return "";
}

fn write_obj(out: u8[>..]&, s: const Scene&) -> const u8[:] {
    out.append("# Goose Shot\n");
    var base = 1;
    for item, id in s.instances {
        var world = Mesh {};
        let err = bake(world, s, s.meshes[item.mesh], matrix(item.transform));
        if err.len != 0 { return err; }
        format(out, "o object_", id, "\n");
        for p in world.positions { format(out, "v ", p.x, " ", p.y, " ", p.z, "\n"); }
        for t in world.uvs { format(out, "vt ", t.x, " ", 1.0 - t.y, "\n"); }
        for n in world.normals { format(out, "vn ", n.x, " ", n.y, " ", n.z, "\n"); }
        for f in world.faces {
            let a = base + f.x;
            let b = base + f.y;
            let c = base + f.z;
            format(out, "f ", a, "/", a, "/", a, " ", b, "/", b, "/", b, " ", c, "/", c, "/", c, "\n");
        }
        base += world.positions.len;
    }
    return "";
}
