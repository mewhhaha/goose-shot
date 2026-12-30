import shot from "../src";
import bonbon from "../studies";
import binary;
import os;

fn contracts() {
    var mesh = Mesh {};
    plane(mesh,1,1);
    for uv in mesh.uvs { mesh.uvs1.push(uv*0.5); }
    let ids: i32[4] = [91,7,56,30];
    var c = vat::Clip { limits:vat::Limits { side:3 } };
    assert(vat::record(c,mesh,0,ids).status == vat::Status.Ok);
    for &p in mesh.positions { p.x += 1; }
    assert(vat::record(c,mesh,0.5,ids).status == vat::Status.Ok);
    let info = vat::plan(c);
    assert(info.width == 3 && info.height == 3 && info.texture_bytes == 288);
    assert(c.low == v(-0.5,0,-0.5) && c.high == v(1.5,0,0.5));
    var data: u8[>..] = [];
    assert(vat::encode(data,c).len == 0 && data.len == info.file_bytes);
    let path = "build/tests/vat-safe.gsvat";
    assert(vat::save(path,c).len == 0);
    assert(vat::record(c,mesh,0.5,ids).status == vat::Status.BadTime);
    assert(vat::record(c,mesh,0.75,ids).status == vat::Status.TextureLimit);
    c.limits.side = 16;
    var reversed = ids;
    swap(reversed[0],reversed[3]);
    let order = vat::record(c,mesh,1,reversed);
    assert(order.status == vat::Status.Order && order.vertex == 0 && order.sample == 2);
    assert(vat::record(c,mesh,1).status == vat::Status.Order);
    swap(mesh.faces[1].x,mesh.faces[1].y);
    let topology = vat::record(c,mesh,1,ids);
    assert(topology.status == vat::Status.Topology && topology.face == 1 && topology.sample == 2);
    swap(mesh.faces[1].x,mesh.faces[1].y);
    mesh.uvs1[2].x += 0.1;
    assert(vat::record(c,mesh,1,ids).status == vat::Status.Order);
    mesh.uvs1[2] = c.uvs1[2];
    mesh.normals[3] = float3_0;
    assert(vat::record(c,mesh,1,ids).status == vat::Status.BadMesh);
    assert(c.times.len == 2 && c.positions.len == 8);
    c.limits.bytes = 10;
    assert(vat::plan(c).status == vat::Status.MemoryLimit && vat::save(path,c).len > 0);
    var retained: u8[>..] = [];
    assert(read_file(path,retained) && retained == data);
    c.limits = vat::Limits { side:3 };
    mesh.colors.resize(mesh.positions.len,float4 { 0.1,0.2,0.3,1 });
    assert(vat::sample(mesh,c,0.25) && abs(mesh.positions[0].x) < 0.000001 && mesh.uvs1 == c.uvs1);
    assert(mesh.colors.len == 0);
    assert(vat::sample(mesh,c,-1.0) && mesh.positions[0].x == -0.5);
    assert(vat::sample(mesh,c,2.0) && mesh.positions[0].x == 0.5);
    let nan = binary::f32_of_bits(0x7fc00000);
    assert(!vat::sample(mesh,c,nan));
    assert(vat::estimate(100,50,100,false,vat::Limits { side:50 }).status == vat::Status.TextureLimit);
    assert(vat::estimate(3,1,9,false,vat::Limits { side:6 }).height == 6);
    assert(vat::estimate(3,1,1,false,vat::Limits { side:0 }).status == vat::Status.BadLimits);
    assert(vat::estimate(999999999,1,999999999).status == vat::Status.TextureLimit);
    c.positions[0].x = nan;
    retained.clear();
    assert(vat::save(path,c).len > 0 && read_file(path,retained) && retained == data);
}

fn long_seek() {
    var c = vat::Clip {};
    var mesh = Mesh {};
    plane(mesh,32,1);
    for &p in mesh.positions { p.x += 100000000; }
    assert(vat::record(c,mesh,0).status == vat::Status.Ok);
    for &p in mesh.positions { p.x = (p.x-100000000)+3; }
    assert(vat::record(c,mesh,1).status == vat::Status.Ok);
    assert(vat::save("build/tests/vat-travel.gsvat",c) == "");
    var out = Mesh {};
    assert(vat::sample(out,c,1) && out.positions == mesh.positions);
    assert(vat::sample(out,c,2) && out.positions == mesh.positions);
}

fn panel() {
    let source = sim::Cloth { columns:7,rows:5,pin_top:true,origin:v(0,2,0),down:v(0,-0.4,0.12),across:v(0.6,0,0) };
    var state = sim::ClothState {};
    var clip = vat::Clip {};
    let times: f32[4] = [0,0.15,0.52,0.86];
    for t in times {
        var mesh = Mesh {};
        sim::cloth(mesh,state,source,sim::Physics {},t);
        assert(vat::record(clip,mesh,t).status == vat::Status.Ok);
    }
    assert(vat::save("build/tests/vat-cloth.gsvat",clip).len == 0);
    var a = Mesh {};
    var b = Mesh {};
    var c = Mesh {};
    assert(vat::sample(a,clip,0.15) && vat::sample(b,clip,0.52) && vat::sample(c,clip,0.335));
    for p,i in c.positions {
        assert(distance((a.positions[i]+b.positions[i])*0.5,p) < 0.000001);
        assert(abs(length(c.normals[i])-1.0) < 0.000001);
    }
}

fn candy() {
    var source = soft::State {};
    var clip = vat::Clip {};
    var fine = vat::Clip {};
    for index in 261 {
        let t: f32 = index/120.0;
        var mesh = Mesh {};
        bonbon::pose(mesh,source,t);
        assert(vat::record(fine,mesh,t).status == vat::Status.Ok);
        if index%4 == 0 { assert(vat::record(clip,mesh,t).status == vat::Status.Ok); }
    }
    assert(vat::save("build/tests/vat-api.gsvat",clip).len == 0);
    var reference: u8[>..] = [];
    let probes: f32[9] = [0,19,33,19.5,19.625,33.125,33.5,65,19];
    binary::write_u32le(reference,probes.len as u32);
    binary::write_u32le(reference,clip.ids.len as u32);
    for frame in probes {
        let time: f32 = frame/30.0;
        var fresh = soft::State {};
        var actual = Mesh {};
        bonbon::pose(actual,fresh,time);
        var sampled = Mesh {};
        assert(vat::sample(sampled,clip,time));
        var dense = Mesh {};
        assert(vat::sample(dense,fine,time));
        var error: f32 = 0;
        var angle: f32 = 0;
        var delta: f32 = 0;
        var degrees: f32 = 0;
        for p,i in actual.positions {
            error = max(error,distance(p,sampled.positions[i]));
            let a = actual.normals[i];
            let b = sampled.normals[i];
            angle = max(angle,trig::atan2(length(cross(a,b)),dot(a,b)));
            delta = max(delta,distance(p,dense.positions[i]));
            let q = dense.normals[i];
            degrees = max(degrees,trig::atan2(length(cross(a,q)),dot(a,q)));
        }
        print("f",frame," ",error," m ",angle*57.29578," deg / fine ",delta," m ",degrees*57.29578," deg");
        assert(error < 0.026 && angle < 1.53 && delta < 0.000001 && degrees < 0.081);
        if floor(frame) == frame { assert(error < 0.000001 && angle < 0.00001); }
        binary::write_f32le(reference,time);
        reference.append(bytes_of(actual.positions[..]));
        reference.append(bytes_of(actual.normals[..]));
        reference.append(bytes_of(sampled.positions[..]));
        reference.append(bytes_of(sampled.normals[..]));
        reference.append(bytes_of(dense.positions[..]));
        reference.append(bytes_of(dense.normals[..]));
    }
    assert(write_file("build/tests/vat-reference.bin",reference));
}

fn main() {
    contracts();
    long_seek();
    panel();
    candy();
    print("vertex animation tests passed");
}
