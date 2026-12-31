import trace from "../src";
import binary;

fn oval() {
    // The squared distance to the middle plane on a rounded ellipse is
    // proportional to 1 - (x/a)^2 - (y/b)^2. This tests the field itself.
    var mask: u8[>..] = [];
    for y in 120 {
        for x in 180 {
            let a = (x-89.5)/72;
            let b = (y-59.5)/48;
            mask.push(if a*a+b*b <= 1 { 1 } else { 0 });
        }
    }
    var m = Mesh {};
    assert(trace::inflate(m,mask[..],180,120,2) == "");
    assert(m.positions.len > 10000 && 2*m.positions.len == m.faces.len+4);
    let radius2 = 1.5/(1/(1.2*1.2)+1/(0.8*0.8));
    var total: f64 = 0;
    for p,i in m.positions {
        let uv = m.uvs[i];
        assert(mesh_finite(p) && abs(length_sq(m.normals[i])-1) < 1e-5);
        assert(abs(p.x-(uv.x-0.5)*3) < 1e-6 && abs(p.y-(0.5-uv.y)*2) < 1e-6);
        let err = abs(p.x*p.x/1.44+p.y*p.y/0.64+p.z*p.z/radius2-1);
        assert(err < 0.1);
        total += err;
    }
    assert(total/m.positions.len < 0.015);
    for f in m.faces {
        let a = m.positions[f.x];
        let normal = cross(m.positions[f.y]-a,m.positions[f.z]-a);
        for id in [f.x,f.y,f.z] { assert(dot(normal,m.normals[id]) > 0); }
    }

    // Appending retains all earlier attributes, including optional ones.
    m.colors.resize(m.positions.len,float4_1);
    m.uvs1.resize(m.positions.len,float2_0);
    let first = m.positions.len;
    let face = m.faces.len;
    let n = m.normals[0];
    let one: u8[1] = [1];
    assert(trace::inflate(m,one[..],1,1,1) == "");
    assert(m.normals[0] == n && m.positions.len == first+6 && m.faces.len == face+8);
    assert(m.colors.len == m.positions.len && m.uvs1.len == m.positions.len);
    for f in m.faces[face..] { assert(f.x >= first && f.y >= first && f.z >= first); }
}

fn rejected() {
    var m = Mesh {};
    panel(m);
    let blank: u8[4] = [0;4];
    let invalid: u8[4] = [0,1,0,2];
    let good: u8[4] = [0,1,1,0];
    assert(trace::inflate(m,blank[..],2,2,1) != "");
    assert(trace::inflate(m,invalid[..],2,2,1) != "");
    assert(trace::inflate(m,good[..],4,2,1) != "");
    assert(trace::inflate(m,good[..],0,2,1) != "");
    assert(trace::inflate(m,good[..],2,2,0) != "");
    assert(trace::inflate(m,good[..],2,2,1,2.1) != "");
    assert(trace::inflate(m,good[..],2,2,1,1,47) != "");
    assert(trace::inflate(m,good[..],2,2,1,1,193) != "");
    let nan = binary::f32_of_bits(0x7fc00000);
    assert(trace::inflate(m,good[..],2,2,nan) != "");
    assert(trace::inflate(m,good[..],2,2,1,nan) != "");
    assert(m.positions.len == 4 && m.faces.len == 2);
}

fn main() {
    oval();
    rejected();
    print("Trace silhouette mesh, UVs and validation passed");
}
