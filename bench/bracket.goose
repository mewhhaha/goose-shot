// An extruded L with independent charts and normals on eight broad panels.
// Four triangles on each concave end cap test hidden diagonals at the notch.
namespace bracket;
import shot from "../src";

fn vertex(m: Mesh&, q: float3, n: float3, uv: float2, channel: i64) {
    m.positions.push(q);
    m.normals.push(n);
    m.uvs.push(uv);
    m.uvs1.push((uv+float2 { channel%4,channel/4 })*0.25);
    m.colors.push(float4 { 0.81+0.12*uv.y,0.89+0.1*uv.x,1,1 });
}

fn build(m: Mesh&, slots: i64[>..]&) {
    let rim = [v(-0.86,-0.82,0),v(0.86,-0.82,0),v(0.86,-0.48,0),
               v(-0.50,-0.48,0),v(-0.50,0.86,0),v(-0.86,0.86,0)];
    let half = v(0,0,0.34);
    for side in 2 {
        let n = if side == 0 { v(0,0,1) } else { v(0,0,-1) };
        let start = m.positions.len as i32;
        for q in rim {
            vertex(m,q+n*0.34,n,float2 { (1+q.x*n.z)*0.5,(1-q.y)*0.5 },side);
        }
        let triangles = [int3 { 0,1,3 },int3 { 1,2,3 },int3 { 0,3,5 },int3 { 3,4,5 }];
        for f in triangles {
            if side == 0 { mesh_face(m,start+f.x,start+f.y,start+f.z); }
            else { mesh_face(m,start+f.x,start+f.z,start+f.y); }
            slots.push(1);
        }
    }
    for a,i in rim {
        let b = rim[(i+1)%rim.len];
        let n = normalize(cross(b-a,half));
        let base = m.positions.len;
        vertex(m,a+half,n,float2_0,i+2);
        vertex(m,a-half,n,float2 { 0,1 },i+2);
        vertex(m,b+half,n,float2 { 1,0 },i+2);
        vertex(m,b-half,n,float2_1,i+2);
        mesh_strip(m,base,base+2,1);
        slots.push(0);
        slots.push(0);
    }
}
