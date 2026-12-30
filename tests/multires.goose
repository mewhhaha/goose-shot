import shot from "../src";
import elbow_form from "../bench";
import os;

fn equal(a: const cage::Model&, b: const cage::Model&) {
    assert(a.ready && b.ready && a.points == b.points && a.faces == b.faces && a.corners == b.corners);
    assert(a.edges == b.edges && a.triangles == b.triangles && a.has_colors == b.has_colors && a.has_uv1 == b.has_uv1);
}

fn crack_check(m: const cage::Model&) {
    var mesh = Mesh {};
    var map = cage::RenderMap {};
    assert(cage::triangulate(mesh,map,m) == "");
    assert(mesh.uvs1.len == mesh.positions.len && mesh.colors.len == mesh.positions.len);
    var seam: i64[>..] = [];
    for point,i in map.vertices {
        if point == elbow::center { seam.push(i); }
        assert(mesh.positions[i] == m.points[point]);
        assert(abs(mesh.uvs[i].x+mesh.uvs1[i].x-1) < 1e-6);
    }
    // Two UV endpoints and two shading fans, all at the same logical point.
    assert(seam.len == 4);
    var split = false;
    var creased = false;
    for id in seam {
        if mesh.uvs[id] != mesh.uvs[seam[0]] { split = true; }
        if dot(mesh.normals[id],mesh.normals[seam[0]]) < 0.999 { creased = true; }
    }
    assert(split && creased);
    var ids: i32[>..] = [];
    var points: shell::Point[>..] = [];
    points.resize(mesh.positions.len,shell::Point {});
    assert(shell::topology(mesh,ids,points) == "");
    var boundary = 0;
    for &p in points { if p.next >= 0 { boundary++; } }
    assert(boundary == 2*elbow::sides*8);
}

fn ridge(stack: multires::Stack&, base: const cage::Model&) -> double3 {
    var smooth = cage::Model {};
    var detail = cage::Model {};
    assert(multires::gain(stack,3,0));
    assert(multires::evaluate(smooth,base,stack,3) == "");
    assert(multires::gain(stack,3,1));
    assert(multires::evaluate(detail,base,stack,3) == "");
    let center = elbow::center;
    let n = multires::normal(smooth,center);
    let offset = subdivision::wide(detail.points[center])-subdivision::wide(smooth.points[center]);
    assert(abs(dot(n,offset)-elbow::height) < 1e-6 && length(cross(n,offset)) < 1e-6);
    let layer = stack.layers[stack.layers.len-1];
    assert(layer.level == 3 && layer.count > 250);
    var found = false;
    for d in stack.details[layer.first..layer.first+layer.count] {
        let frame,ok = multires::frame(smooth,d.point,d.axis);
        assert(ok);
        let move = subdivision::wide(detail.points[d.point])-subdivision::wide(smooth.points[d.point]);
        let actual = double3 { dot(move,frame.tangent),dot(move,frame.bitangent),dot(move,frame.normal) };
        assert(length(actual-subdivision::wide(d.vector)) < 1e-6);
        if d.point == center { found = true; }
    }
    assert(found);
    crack_check(detail);
    return n;
}

fn topology(base: const cage::Model&, stack: multires::Stack&) {
    var samples: multires::Detail[>..] = [];
    samples.append(stack.details);
    var levels: multires::Layer[>..] = [];
    levels.append(stack.layers);
    var bad = cage::Model {};
    cage::copy(bad,base);
    var cut = cage::Selection {};
    assert(cage::cut(bad,cut,cage::Pair { 0,elbow::sides },0.5) == "");
    assert(!multires::matches(stack,bad));
    var old = cage::Model {};
    cage::copy(old,base);
    assert(multires::evaluate(old,bad,stack,3) != "");
    equal(old,base);
    assert(multires::capture(stack,bad,old,1) != "");
    assert(multires::save(stack,bad,"build/tests/invalid.mres") != "");
    // A changed corner sequence also matters when all counts match.
    cage::copy(bad,base);
    for j in 3 { swap(bad.corners[j],bad.corners[j+1]); }
    assert(cage::seal(bad) == "" && !multires::matches(stack,bad));
    assert(multires::evaluate(old,bad,stack,1) != "");
    var edit = cage::Model {};
    assert(multires::evaluate(edit,base,stack,1) == "");
    for j in 3 { swap(edit.corners[j],edit.corners[j+1]); }
    assert(cage::seal(edit) == "");
    assert(multires::capture(stack,base,edit,1) != "");
    assert(multires::stroke(stack,base,3,multires::Brush { 0.1,0.07 },[v(4,4,4)]) == "");
    assert(multires::stroke(stack,base,3,multires::Brush { 0.1,0.07 },[float3_0],[1.0 as f32]) != "");
    assert(multires::begin(stack,base,subdivision::Settings { level: 8,max_points: 10 }) != "");
    assert(stack.layers == levels && stack.details == samples);
}

fn project(stack: const multires::Stack&, base: const cage::Model&, high: const cage::Model&) {
    let path = "build/tests/elbow.mres";
    assert(multires::save(stack,base,path) == "");
    var reload = multires::Stack {};
    var model = cage::Model {};
    assert(multires::load(reload,model,path) == "");
    equal(model,base);
    assert(reload.layers == stack.layers && reload.details == stack.details && reload.creases == stack.creases);
    var shape = cage::Model {};
    assert(multires::evaluate(shape,model,reload,3) == "");
    equal(shape,high);
    assert(multires::save(reload,model,"build/tests/rebuilt.mres") == "");
    var bytes: u8[>..] = [];
    var copy: u8[>..] = [];
    assert(read_file(path,bytes) && read_file("build/tests/rebuilt.mres",copy) && bytes == copy);
    // A valid low preview can conceal an inverted fine layer. Saving
    // must not replace the artist's previous, reloadable project.
    assert(multires::gain(reload,3,36));
    assert(multires::evaluate(shape,model,reload,1) == "");
    assert(multires::evaluate(shape,model,reload,3) != "");
    assert(multires::save(reload,model,path) != "");
    var retained: u8[>..] = [];
    assert(read_file(path,retained) && retained == bytes);
    assert(multires::load(reload,model,path) == "" && reload.layers == stack.layers);
    copy[52] = copy[52]^1;
    assert(write_file_atomic("build/tests/damaged.mres",copy));
    assert(multires::load(reload,model,"build/tests/damaged.mres") != "");
    assert(multires::load(reload,model,path,subdivision::Settings { max_points: 150 }) != "");
    equal(model,base);
    assert(reload.details == stack.details);
    var low = Mesh {};
    var out = normal_bake::Result {};
    elbow::game(low,out,model,reload);
    assert(out.stats.hits == 256*512 && out.stats.missed == 0 && out.stats.peak_distance > 0.02);
    assert(low.faces.len*16 == high.triangles.len && low.colors.len == low.uvs1.len);
    var scene = Scene {};
    let id,err = texture_linear(scene,256,512,out.pixels);
    assert(err == "");
    let finish = Material { normal_texture: id,uv_sets: UVSets { normal: 1 } };
    instance(scene,add_mesh(scene,low),Transform {},finish);
    let game = "build/tests/elbow-game.glb";
    var s = Scene {};
    assert(save_scene(scene,game) == "" && load_scene(s,game) == "");
    assert(s.faces.len == low.faces.len && s.materials[0].uv_sets.normal == 1 && s.textures.len == 1);
    assert(s.meshes[0].has_color && s.meshes[0].has_uv1);
}

fn tangential() {
    var m = cage::Model {};
    var s = multires::Stack {};
    elbow::build(m,s);
    var smooth = cage::Model {};
    assert(multires::evaluate(smooth,m,s,1) == "");
    var edit = cage::Model {};
    cage::copy(edit,smooth);
    let id = elbow::center;
    edit.points[id] += v(0.013,0.018,0.021);
    assert(cage::seal(edit) == "" && multires::capture(s,m,edit,1) == "");
    assert(s.details.len == 1 && s.details[0].point == id);
    let rotation = spin(normalize(v(1,1,1)),0.85);
    for &p in m.points { p = rotate(rotation,p); }
    assert(cage::seal(m) == "");
    var turned = cage::Model {};
    assert(multires::evaluate(turned,m,s,1) == "");
    assert(length(turned.points[id]-rotate(rotation,edit.points[id])) < 1e-6);
    assert(multires::gain(s,1,0) && !multires::gain(s,2,1));
    assert(multires::evaluate(turned,m,s,1) == "");
    assert(multires::capture(s,m,turned,1) == "" && s.layers.len == 0);
    var mask: f32[>..] = [];
    mask.resize(turned.points.len,0);
    mask[id] = 1;
    assert(multires::stroke(s,m,1,multires::Brush { 0.33,-0.01 },[turned.points[id]],mask) == "");
    assert(multires::evaluate(edit,m,s,1) == "" && edit.points[id] == turned.points[id] && s.details.len > 0);
}

fn main() {
    tangential();
    var base = cage::Model {};
    var stack = multires::Stack {};
    elbow::build(base,stack);
    var expected = cage::Model {};
    var result = subdivision::Result {};
    assert(subdivision::evaluate(expected,result,base,stack.config,stack.creases) == "");
    var high = cage::Model {};
    assert(multires::evaluate(high,base,stack,3) == "");
    equal(high,expected);
    elbow::ridge(stack,base);
    let first = ridge(stack,base);
    var original: multires::Detail[>..] = [];
    original.append(stack.details);
    elbow::support(stack,base);
    assert(stack.layers.len == 2 && stack.details[stack.layers[1].first..] == original[..]);
    elbow::reshape(base);
    let wide = ridge(stack,base);
    elbow::bend(base);
    let bent = ridge(stack,base);
    assert(dot(first,bent) < 0.96 && dot(wide,bent) < 0.96);
    assert(multires::evaluate(high,base,stack,3) == "");
    var preview = cage::Model {};
    for level in [1,3,2,3,0,2,1,0,3] {
        assert(multires::evaluate(preview,base,stack,level) == "");
        if level == 3 { equal(high,preview); }
        if level == 0 { equal(base,preview); }
    }
    assert(stack.details[stack.layers[1].first..] == original[..]);
    topology(base,stack);
    project(stack,base,high);
    print("Preserved ",original.len," samples at level 3 and ",stack.layers[0].count," at level 2");
}
