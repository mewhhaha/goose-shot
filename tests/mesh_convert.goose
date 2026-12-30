import shot from "../src";
import binary;

fn color(mesh: const Mesh&, out: float3[>..]&) {
    var s = Scene {};
    let id,err = texture_rgb(s,2,2,[255,128,64, 10,255,60, 200,50,5, 65,30,255],false);
    assert(err == "");
    instance(s,add_mesh(s,mesh),Transform {},Material { texture:id,albedo:float3_1 });
    s.camera = Camera { eye:v(0.55,0.65,-4),aim:v(0.55,0.65,0),ortho_height:1.55 };
    render(s,Render { width:64,height:64,pass:Pass.Albedo,spp:1 },out);
}

fn triangle() {
    var b = convert::Builder {};
    convert::begin(b,"wing.xyz",convert::Space { up:convert::Axis.Z,left_handed:true,meters_per_unit:0.01,v_up:true });
    convert::point(b,v(10,20,30),1);
    convert::point(b,v(110,20,30),2);
    convert::point(b,v(10,70,130),3);
    convert::normal(b,v(0,-2,1),4);
    convert::uv(b,float2 { 0.15,0.80 },5);
    convert::uv(b,float2 { 0.80,0.65 },6);
    convert::uv(b,float2 { 0.30,0.10 },7);
    convert::polygon(b,[convert::Corner { 0,0,0 },convert::Corner { 1,1,0 },convert::Corner { 2,2,0 }],8);
    var edit = cage::Model {};
    var mesh = Mesh {};
    var map = cage::RenderMap {};
    assert(convert::build(b,edit,mesh,map));
    var native = Mesh {};
    let n = unit(v(0,1,-2));
    mesh_vertex(native,v(0.1,0.3,0.2),n,float2 { 0.15,0.8 });
    mesh_vertex(native,v(0.1,1.3,0.7),n,float2 { 0.3,0.1 });
    mesh_vertex(native,v(1.1,0.3,0.2),n,float2 { 0.8,0.65 });
    mesh_face(native,0,1,2);
    assert(mesh.faces == native.faces && map.vertices == [0,2,1]);
    for i in 3 {
        assert(length(mesh.positions[i]-native.positions[i]) < 0.000001);
        assert(length(mesh.normals[i]-n) < 0.000001 && mesh.uvs[i] == native.uvs[i]);
    }
    var a: float3[>..] = [];
    var c: float3[>..] = [];
    color(mesh,a);
    color(native,c);
    var seen = 0;
    for p,i in a {
        assert(length(p-c[i]) < 0.00001);
        if p != float3_0 { seen++; }
    }
    assert(seen > 750);
    let tint = float4 { 0.3,1,0,0.2 };
    b.corners[1].color = convert::color(b,tint,9);
    assert(convert::build(b,edit,mesh,map) && edit.has_colors);
    assert(mesh.colors == [float4_1,float4_1,tint]);
    b.colors[0].value.x = -1;
    assert(!convert::build(b,edit,mesh,map) && b.error == "wing.xyz record 9 [color] expected linear RGBA in [0,1]");
    b.colors[0].value = tint;
    // Undo handedness with a second reflection. Uneven scaling needs
    // inverse transpose normals, even if the determinant becomes positive.
    b.space.translation = v(0.3,-1,0.1);
    let scales: f32[2] = [-2,2];
    for sx in scales {
        b.space.linear = [v(sx,0,0),v(0,3,0),v(0,0,0.5)];
        assert(convert::build(b,edit,mesh,map));
        let p = mesh.positions;
        let face = unit(cross(p[1]-p[0],p[2]-p[0]));
        let expected = unit(v(0,1.0/3,-4));
        assert(dot(face,expected) > 0.99999 && dot(mesh.normals[0],expected) > 0.99999);
        assert(map.vertices[1] == (if sx < 0 { 1 } else { 2 }));
        assert(length(p[0]-v(0.3+0.1*sx,-0.1,0.2)) < 0.00001);
    }
    b.space.clockwise = true;
    let temp = b.corners[1];
    b.corners[1] = b.corners[2];
    b.corners[2] = temp;
    assert(convert::build(b,edit,mesh,map) && map.vertices == [0,2,1]);
}

fn seams() {
    var b = convert::Builder {};
    convert::begin(b,"fold.tpl",convert::Space {},2);
    for i in 6 {
        convert::point(b,v(i%3,i/3,0),i+1);
        convert::uv(b,float2 { (i%3)*0.5,i/3 },i+7);
    }
    let split = convert::uv(b,float2 { 0,0 },13);
    let same = convert::uv(b,float2 { 0.5,1.0 },14);
    convert::polygon(b,[convert::Corner { 0,0 },convert::Corner { 1,1 },convert::Corner { 4,4 },convert::Corner { 3,3 }],18,0);
    convert::polygon(b,[convert::Corner { 1,split },convert::Corner { 2,2 },convert::Corner { 5,5 },convert::Corner { 4,same }],19,1);
    var edit = cage::Model {};
    var mesh = Mesh {};
    var map = cage::RenderMap {};
    assert(convert::build(b,edit,mesh,map));
    assert(edit.ready && edit.points.len == 6 && edit.faces.len == 2 && edit.faces[0].count == 4);
    assert(edit.edges.len == 7 && mesh.faces.len == 4 && mesh.positions.len == 7);
    assert(map.vertices == [0,1,4,3,1,2,5] && map.materials == [0,0,1,1] && map.faces == [0,0,1,1]);
    for n in mesh.normals { assert(n.z > 0.9999); }
    // One split vertex becomes shared again when the UV seam is removed.
    b.corners[4].uv = 1;
    assert(convert::build(b,edit,mesh,map) && mesh.positions.len == 6);
    b.corners[4].uv1 = 1;
    assert(convert::build(b,edit,mesh,map) && mesh.positions.len == 7 && mesh.uvs1.len == 7);
    assert(save_mesh(mesh,"build/converted-seam.glb") == "");
    for input,i in [convert::Corner { -1 },convert::Corner { 2,30 },convert::Corner { 2,2,0 },convert::Corner { 2,2,-1,-2 }] {
        b.corners[5] = input;
        assert(!convert::build(b,edit,mesh,map));
        assert(starts_with(b.error,"fold.tpl record 19 [") && ends_with(b.error,"index out of range"));
    }
    b.corners[5] = convert::Corner { 2,2 };
    b.points[1].value.y = binary::f32_of_bits(0x7fc00000);
    assert(!convert::build(b,edit,mesh,map) && starts_with(b.error,"fold.tpl record 2 [position]"));
    b.points[1].value.y = 0;
    b.polygons[1].slot = 2;
    assert(!convert::build(b,edit,mesh,map) && starts_with(b.error,"fold.tpl record 19 [material]"));
    b.polygons[1].slot = 1;
    b.space.linear[0] = float3_0;
    assert(!convert::build(b,edit,mesh,map) && starts_with(b.error,"fold.tpl record 0 [basis]"));
    b.space.linear = float3x3_identity;
    // Out-of-order corners pass all stream checks but the cage is invalid.
    b.corners[7].point = 5;
    assert(!convert::build(b,edit,mesh,map) && starts_with(b.error,"fold.tpl record 19 [topology]"));
    assert(mesh.uvs1.len == 7 && mesh.positions.len == 7 && edit.ready && edit.corners[7].vertex == 4);
    assert(map.materials == [0,0,1,1] && map.vertices == [0,1,4,3,1,2,5]);
    b.corners[7].point = 4;
    assert(convert::build(b,edit,mesh,map) && b.error.len == 0);
}

fn fan_location() {
    var b = convert::Builder {};
    convert::begin(b,"panels.obj");
    for p,i in [v(0,0,0),v(1,0,0),v(0,1,0),v(-1,0,0),v(0,-1,0),
                v(4,4,0),v(5,4,0),v(4,5,0)] { convert::point(b,p,10+i); }
    convert::polygon(b,[convert::Corner { 0 },convert::Corner { 1 },convert::Corner { 2 }],50);
    convert::polygon(b,[convert::Corner { 0 },convert::Corner { 3 },convert::Corner { 4 }],51);
    // This final polygon is unrelated to the disconnected fans at point 0.
    convert::polygon(b,[convert::Corner { 5 },convert::Corner { 6 },convert::Corner { 7 }],52);
    var edit = cage::Model {};
    var mesh = Mesh {};
    var map = cage::RenderMap {};
    assert(!convert::build(b,edit,mesh,map));
    assert(b.error == "panels.obj record 10 [topology] nonmanifold vertex fan");
    assert(!edit.ready && mesh.faces.len == 0 && map.vertices.len == 0);
    b.corners[3].point = convert::point(b,float3_0,18);
    assert(convert::build(b,edit,mesh,map) && b.error.len == 0);
}

fn main() {
    triangle();
    seams();
    fan_location();
    print("basis and normal conversion, textured triangle, UV seams and transactional cage validation passed");
}
