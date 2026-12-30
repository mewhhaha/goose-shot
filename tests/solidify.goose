import shot from "../src";
import binary;

// The soft body binder independently checks that every geometric edge
// occurs exactly twice with opposing winding, even across UV splits.
fn closed(m: const Mesh&, count: i64) -> f32 {
    assert(m.faces.len == count);
    assert(asset::check_mesh(m,asset::whole_mesh(m)) == "");
    for n in m.normals { assert(abs(length_sq(n)-1.0) < 0.00001); }
    for f in m.faces {
        let a = m.positions[f.x];
        let normal = cross(m.positions[f.y]-a,m.positions[f.z]-a);
        assert(dot(normal,m.normals[f.x]) > 0.0);
        assert(dot(normal,m.normals[f.y]) > 0.0);
        assert(dot(normal,m.normals[f.z]) > 0.0);
    }
    var state = soft::State {};
    assert(soft::bind(state,m) && state.rest_six > 0.0);
    soft::volume(state)
}

fn sheets() {
    for shift in [-1,0,1] {
        var m = Mesh {};
        plane(m,2,1);
        m.normals[1] = float3_0; // request geometric shading
        assert(solidify(m,0.25,shift) == "");
        assert(m.positions.len == 24);
        for i in 4 {
            assert(m.positions[i].y == 0.125*(shift+1));
            assert(m.positions[i+4].y == 0.125*(shift-1));
            assert(m.normals[i] == -m.normals[i+4] && m.uvs[i] == m.uvs[i+4]);
        }
        // The rim UV follows the full six-unit perimeter of the rectangle.
        assert(m.uvs[8] == float2_0 && m.uvs[23] == float2_1);
        assert(abs(m.uvs[10].x-1.0/3.0) < 0.00001);
        assert(m.uvs[10] == m.uvs[12] && m.normals[10] != m.normals[12]);
        assert(abs(closed(m,12)-0.5) < 0.00001);
    }
}

fn seams() {
    // Two boundary loops, a seam with opposite zero signs and no wall
    // across the UV split. Both rings should stay concentric.
    var m = Mesh {};
    cylinder(m,1,2,16,false);
    m.positions[16].z = -m.positions[0].z;
    for uv in m.uvs { m.uvs1.push(uv*0.5); }
    let n = m.positions.len;
    assert(solidify(m,0.2) == "");
    assert(m.positions.len == 2*n+4*32);
    assert(m.uvs1.len == m.positions.len);
    for uv,i in m.uvs1[..2*n] { assert(uv == m.uvs[i]*0.5); }
    for uv in m.uvs1[2*n..] { assert(uv == float2_0); }
    for row in [0,17,n,n+17] {
        assert(m.positions[row] == m.positions[row+16]);
        assert(m.uvs[row].x == 0.0 && m.uvs[row+16].x == 1.0);
        let radius = if row < n { 1.1 } else { 0.9 };
        for p in m.positions[row..row+17] {
            assert(abs(p.x*p.x+p.z*p.z-radius*radius) < 0.00001);
        }
    }
    let volume = 16.0*trig::sin(TAU/16.0)*(1.1*1.1-0.9*0.9);
    assert(abs(closed(m,128)-volume) < 0.0001);

    // Duplicated pole vertices and a sharp turn with split normals.
    var cup = Mesh {};
    lathe_profile(cup,[float2 { 0,0 },float2 { 1,0 },float2 { 1,1 }],16,30.0,true);
    assert(solidify(cup,0.1,-1.0) == "");
    assert(cup.positions[17] == cup.positions[34]);
    assert(dot(cup.normals[17],cup.normals[34]) < 0.01);
    assert(closed(cup,128) > 0.0);
}

fn drape(m: Mesh&) {
    let cloth = sim::Cloth { columns: 9, rows: 7 };
    let air = sim::Physics { wind: v(0,0,-1.2), drag: 2.0 };
    sim::cloth(m,cloth,air,0.35);
    assert(solidify(m,0.012) == "");
}

fn same(a: const Mesh&, b: const Mesh&) -> bool {
    a.positions == b.positions && a.faces == b.faces && a.normals == b.normals && a.uvs == b.uvs
}

fn rejected(m: Mesh&, thickness: f32 = 0.1, offset: f32 = 0.0) {
    var copy = Mesh {};
    copy.positions.append(m.positions);
    copy.normals.append(m.normals);
    copy.uvs.append(m.uvs);
    copy.faces.append(m.faces);
    assert(solidify(m,thickness,offset).len > 0);
    assert(same(m,copy));
}

fn invalid() {
    var m = Mesh {};
    rejected(m);
    panel(m);
    let inf = binary::f32_of_bits(0x7f800000);
    rejected(m,0.0);
    rejected(m,-1.0);
    rejected(m,inf);
    rejected(m,1.0,1.01);
    rejected(m,1.0,binary::f32_of_bits(0x7fc00000));
    m.positions[3].x = inf;
    rejected(m);
    m.positions[3].x = 0.5;
    m.faces[1] = int3 { 2,1,7 };
    rejected(m);
    m.faces[1] = int3 { 2,2,3 };
    rejected(m);
    m.faces[1] = int3 { 1,2,3 };
    rejected(m); // shared edge points the same way twice
    m.faces[1] = int3 { 2,1,3 };
    m.positions[3] = float3_0;
    rejected(m); // collinear second triangle
    m.positions[3] = v(0.5,0.5,0);
    m.faces.push(int3 { 1,2,3 });
    rejected(m); // three triangles on one edge
    var partial = Mesh {};
    panel(partial);
    partial.uvs.clear();
    rejected(partial);

    var touch = Mesh {};
    panel(touch);
    rectangle(touch,v(1,1,0),v(1,0,0),v(0,1,0));
    rejected(touch); // one corner shared by two open sheets

    var pinched = Mesh {};
    box(pinched,float3_1);
    let n = pinched.positions.len;
    box(pinched,float3_1);
    for &p in pinched.positions[n..] { p += float3_1; }
    rejected(pinched); // two closed fans meeting only at a vertex

    var tube = Mesh {};
    cylinder(tube,1,2,16,false);
    rejected(tube,3.0); // inner layer would invert
    var far = Mesh {};
    rectangle(far,v(0,0,10000000),v(1,0,0),v(0,1,0));
    rejected(far); // requested separation rounds away
}

fn main() {
    sheets();
    seams();
    var a = Mesh {};
    var b = Mesh {};
    drape(a);
    drape(b);
    assert(same(a,b));
    assert(closed(a,2*8*6*2+2*(8+6)*2) > 0.0);
    invalid();
    print("solidify tests passed");
}
