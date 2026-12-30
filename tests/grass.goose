import shot from "../src";

fn check_faces(m: const Mesh&) {
    for f in m.faces {
        let a = m.positions[f.x];
        let n = cross(m.positions[f.y]-a,m.positions[f.z]-a);
        assert(mesh_positive(length_sq(n)));
        for i in [f.x,f.y,f.z] {
            assert(abs(length(m.normals[i])-1) < 0.00001 && dot(n,m.normals[i]) > 0);
            let uv = m.uvs[i];
            assert(uv.x >= 0 && uv.x <= 1 && uv.y >= 0 && uv.y <= 1);
        }
    }
}

fn edge(a: float2, b: float2, p: float2) -> f32 {
    (p.x-a.x)*(b.y-a.y)-(p.y-a.y)*(b.x-a.x)
}

// Occupied pixels of two-sided ribbons from a fixed orthographic camera.
fn coverage(mask: bool[>..]&, m: const Mesh&, right: float3, up: float3) {
    mask.resize(128*128,false);
    var screen: float2[>..] = [];
    for pt in m.positions {
        screen.push(float2 { 64+96*dot(pt,right),40+96*dot(pt,up) });
    }
    for f in m.faces {
        let a = screen[f.x];
        let b = screen[f.y];
        let c = screen[f.z];
        let lo_x = floor(min(a.x,min(b.x,c.x))) as i64;
        let lo_y = floor(min(a.y,min(b.y,c.y))) as i64;
        let hi_x = ceil(max(a.x,max(b.x,c.x))) as i64;
        let hi_y = ceil(max(a.y,max(b.y,c.y))) as i64;
        assert(lo_x >= 0 && lo_y >= 0 && hi_x <= 128 && hi_y <= 128);
        for y in lo_y..hi_y {
            for x in lo_x..hi_x {
                let p = float2 { x+0.5,y+0.5 };
                let ab = edge(a,b,p);
                let bc = edge(b,c,p);
                let ca = edge(c,a,p);
                if (ab >= 0 && bc >= 0 && ca >= 0) || (ab <= 0 && bc <= 0 && ca <= 0) {
                    mask[128*y+x] = true;
                }
            }
        }
    }
}

fn compare(a: const Mesh&, b: const Mesh&, right: float3) {
    let up = normalize(v(0,1,0)+cross(right,v(0,1,0))*0.25);
    var x: bool[>..] = [];
    var y: bool[>..] = [];
    coverage(x,a,right,up);
    coverage(y,b,right,up);
    var near = 0;
    var far = 0;
    var common = 0;
    for value,i in x {
        if value { near += 1; }
        if y[i] { far += 1; }
        if value && y[i] { common += 1; }
    }
    print([near,far,common]);
    assert(near > 250 && abs(near-far)*10 < near);
    assert(common*100 > 75*(near+far-common));
}

fn main() {
    var m = Mesh {};
    var c = grass::Clump {};
    let p = grass::Patch { normal: v(0.23,1,-0.13), seed: 351 };
    assert(grass::grow(m,c,p,7,832) == "");
    assert(m.faces.len == 832 && c.blades.len == 64 && c.vertices.len == m.positions.len);
    check_faces(m);
    let up = normalize(p.normal);
    var lo = m.positions[0];
    var hi = lo;
    for pt,i in m.positions {
        lo = min3(lo,pt);
        hi = max3(hi,pt);
        let a = c.vertices[i];
        assert(a.stiffness == p.stiffness && abs(a.height+m.uvs[i].y-1) < 0.00001);
        assert(a.tint == lerp(p.root_tint,p.tip_tint,a.height));
    }
    assert(lo == c.lo && hi == c.hi);
    for b,i in c.blades {
        let k = b.first_vertex;
        assert(b.vertex_count == 15 && c.vertices[k].blade == i);
        assert(abs(dot(b.root,up)) < 0.00001);
        assert(abs(dot(m.positions[k],up)) < 0.00001 && abs(dot(m.positions[k+1],up)) < 0.00001);
        assert(length((m.positions[k]+m.positions[k+1])*0.5-b.root) < 0.00001);
        assert(abs(dot(b.tip-b.root,up)-b.height) < 0.00001);
        assert(m.positions[k+14] == b.tip && m.uvs[k+14].y == 0);
        for other in c.blades[..i] { assert(other.tip != b.tip && other.root != b.root); }
    }
    var far = Mesh {};
    var other = grass::Clump {};
    assert(grass::grow(far,other,p) == "");
    for pt,i in m.positions { assert(pt == far.positions[i] && other.vertices[i] == c.vertices[i]); }
    assert(grass::grow(far,other,p,3,320) == "");
    check_faces(far);
    assert(far.faces.len == 320 && far.faces.len*2 < m.faces.len);
    for b,i in c.blades {
        assert(b.root == other.blades[i].root && b.tip == other.blades[i].tip);
    }
    for axis in [v(1,0,0),v(1,0,1),v(0,0,1),v(-1,0,1)] { compare(m,far,normalize(axis)); }
    assert(grass::grow(far,other,p,3,319) != "");
    assert(grass::grow(far,other,grass::Patch { normal: float3_0 }) != "");
    assert(grass::grow(far,other,grass::Patch { variation: 1.1 }) != "");
    assert(grass::grow(far,other,p,0) != "");
    assert(far.faces.len == 320 && other.blades[0].root == c.blades[0].root);
    let reed = grass::Patch { count: 8, normal: v(0,0,1), taper: 0.2, height: 1.7 };
    assert(grass::grow(far,other,reed,5) == "" && far.faces.len == 80);
    check_faces(far);
    let gust = grass::Patch { lean: 1, bend: -2 };
    assert(grass::grow(far,other,gust,1) == "");
    check_faces(far);
    var heads = Mesh {};
    assert(grass::bloom(heads,c.blades[0],0.1));
    assert(heads.faces.len == 12 && heads.positions[0] == c.blades[0].tip);
    check_faces(heads);
    // At large coordinates a tiny petal can round to a line. Reject a
    // partial whorl and preserve the flowers already in the mesh.
    var distant = c.blades[0];
    distant.tip = v(2000,100,2000);
    distant.tangent = v(0,1,0);
    assert(!grass::bloom(heads,distant,0.001,32));
    assert(heads.faces.len == 12 && heads.positions.len == 24);
    assert(heads.uvs.len == 24 && heads.normals.len == 24);
    check_faces(heads);
    var s = Scene {};
    let mat,err = grass::material(s,p);
    assert(err == "");
    let start = material_color(s,mat,float2 { 0,1 },float3_0);
    let tip = material_color(s,mat,float2 { 0,0 },float3_0);
    assert(length(start-p.root_tint) < 0.00001 && length(tip-p.tip_tint) < 0.00001);
    let id = add_mesh(s,m);
    let surface = add_material(s,mat);
    for i in 12 { instance(s,id,at(v(i,-0.23*i,0)),surface); }
    assert(save_scene(s,"build/tests/grass.glb") == "");
    var read = Scene {};
    assert(load_scene(read,"build/tests/grass.glb") == "");
    assert(read.meshes.len == 1 && read.instances.len == 12 && read.textures.len == 1);
}
