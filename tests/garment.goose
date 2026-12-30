import shot from "../src";
import binary;

fn panels() {
    var m = Mesh {};
    rectangle(m,v(-0.1,0,0),v(0.2,0,0),v(0,0,-0.15));
    rectangle(m,v(0.1,0,0),v(0.2,0,0),v(0,0,-0.15));
    var s = garment::State {};
    assert(garment::bind(s,m).status == garment::Status.Ok);
    assert(s.particles.len == 8 && s.indices[1] != s.indices[4] && s.boundaries == 2);
    assert(abs(s.mass-0.0144) < 0.000001);
    assert(abs(s.particles[0].mass-0.0012) < 0.000001);
    assert(abs(s.particles[1].mass-0.0024) < 0.000001);
    let welds = [garment::Weld { 1,4 },garment::Weld { 3,6 }];
    assert(garment::bind(s,m,garment::Settings {},[],welds).status == garment::Status.Ok);
    assert(s.particles.len == 6 && s.indices[1] == s.indices[4] && s.boundaries == 1);
    assert(abs(s.particles[1].mass-0.0036) < 0.000001 && abs(s.mass-0.0144) < 0.000001);
    assert(garment::step(s).status == garment::Status.Ok);
    var mesh = Mesh {};
    assert(garment::surface(mesh,s) && mesh.positions[1] == mesh.positions[4] && mesh.uvs[1] != mesh.uvs[4]);
    assert(mesh.faces == m.faces && mesh.uvs == m.uvs);

    let invalid = [garment::Weld { 0,7 }];
    let cfg = garment::Settings {};
    assert(garment::bind(s,m,cfg,[],invalid).status == garment::Status.BadWeld);
    assert(s.tick == 1 && s.particles.len == 6);
    let a: i32[2] = [1,3];
    let b: i32[2] = [4,6];
    let opposite: i32[2] = [6,4];
    let diagonal: i32[2] = [1,2];
    let repeated: i32[3] = [1,3,1];
    let extra: i32[3] = [4,6,7];
    let seam = garment::Seam { a[..],b[..] };
    assert(garment::bind(s,m,cfg,[seam]).status == garment::Status.Ok && s.boundaries == 1);
    assert(garment::bind(s,m,cfg,[garment::Seam { a[..],opposite[..] }]).status == garment::Status.Orientation);
    assert(garment::bind(s,m,cfg,[garment::Seam { diagonal[..],b[..] }]).status == garment::Status.Boundary);
    assert(garment::bind(s,m,cfg,[garment::Seam { repeated[..],extra[..] }]).status == garment::Status.Duplicate);
    assert(garment::bind(s,m,cfg,[garment::Seam { a[..],extra[..] }]).status == garment::Status.Length);
    assert(garment::bind(s,m,cfg,[seam,seam]).status == garment::Status.Duplicate);
    assert(garment::bind(s,m,cfg,[],[],[9]).status == garment::Status.BadPin);
    m.positions[6].z -= 0.04;
    let err = garment::bind(s,m,cfg,[seam]);
    assert(err.status == garment::Status.Length && err.seam == 0 && err.edge == 0);
    let nan = binary::f32_of_bits(0x7fc00000);
    assert(garment::bind(s,m,garment::Settings { fabric:garment::Fabric { density:nan } }).status == garment::Status.BadFabric);
    swap(m.faces[0].x,m.faces[0].y);
    assert(garment::bind(s,m).status == garment::Status.Orientation);
    swap(m.faces[0].x,m.faces[0].y);
    m.faces[1] = m.faces[0];
    assert(garment::bind(s,m).status == garment::Status.Duplicate);
    m.faces[1].x = -1;
    assert(garment::bind(s,m).status == garment::Status.BadMesh);
    assert(s.particles.len == 8 && s.stitches.len == 2);
}

fn welds_and_ticks() {
    var m = Mesh {};
    plane(m,2,2);
    subdivide(m,1);
    var center: i32 = -1;
    for p,i in m.positions { if p == float3_0 { center = i as i32; } }
    assert(center >= 0);
    let first = m.positions.len as i32;
    rectangle(m,v(0.5,0.5,0),v(1,0,0),v(0,1,0));
    var s = garment::State {};
    let cfg = garment::Settings { hz:100 };
    assert(garment::bind(s,m,cfg).status == garment::Status.Ok);
    let next = binary::f32_of_bits(binary::bits_of_f32(0.03)+1);
    let sample = garment::solve(s,next);
    assert(sample.status == garment::Status.Ok && sample.tick == 4 && s.sample != s.current);
    assert(garment::solve(s,0.03).tick == 3 && s.sample == s.current);
    let exact = garment::solve(s,0.15);
    assert(exact.status == garment::Status.Ok && exact.tick == 15 && s.sample == s.current);
    assert(garment::solve(s,0.15001).tick == 16 && s.sample != s.current);
    // At the panel center one complete fan meets an open fan. The joined
    // particle still has two boundary edges, but the fans are disconnected.
    let joined = garment::bind(s,m,cfg,[],[garment::Weld { first,center }]);
    assert(joined.status == garment::Status.Nonmanifold && joined.vertex == center);
    assert(s.tick == 16 && s.boundaries == 2);

    // A chain must respect the tolerance on each requested pair, even
    // when both endpoints are close to its lowest-numbered particle.
    let last = m.positions.len as i32;
    rectangle(m,v(0.5,0.5,0),v(1,0,0),v(0,1,0));
    m.positions[first].x = -0.0000008;
    m.positions[last].x = 0.0000008;
    let welds = [garment::Weld { center,first },garment::Weld { first,last }];
    assert(garment::bind(s,m,cfg,[],welds).status == garment::Status.BadWeld);
    assert(s.tick == 16 && s.boundaries == 2);
}

fn hanging() {
    var rest = Mesh {};
    var pat = garment::Pattern {};
    let pattern = garment::Sleeve { end:v(0.215,0.19,0.065) };
    assert(garment::sleeve(rest,pat,pattern));
    for uv in rest.uvs { rest.uvs1.push(uv*0.45); }
    var s = garment::State {};
    let cfg = garment::Settings {};
    assert(garment::sew(s,rest,pat,cfg,true,0.65,0.08).status == garment::Status.Ok);
    assert(s.particles.len == 300 && s.boundaries == 2 && s.stitches.len == 30);
    assert(garment::bytes(s) > 0);
    let first = garment::solve(s,0);
    assert(abs(first.max_gap-0.006) < 0.000001);
    var open = 0;
    for &edge in s.edges { if edge.neighbor < 0 && !edge.sewn { open++; } }
    assert(open == 4*pattern.columns);
    var maximum: f32 = 0;
    var stretch: f32 = 0;
    for i in 240 {
        let r = garment::step(s);
        assert(r.status == garment::Status.Ok);
        if r.tick >= 10 { maximum = max(maximum,r.max_gap); }
        stretch = max(stretch,r.max_stretch);
    }
    assert(maximum > 0.0001 && maximum < 0.0008 && stretch < 0.17);
    assert(abs(s.mass-0.068415) < 0.00001);
    var live = Mesh {};
    assert(garment::surface(live,s));
    assert(live.faces == rest.faces && live.uvs == rest.uvs && live.uvs1 == rest.uvs1);
    for id in pat.top { assert(live.positions[id] == rest.positions[id]); }
    assert(distance(live.positions[pat.hem[1]],rest.positions[pat.hem[1]]) > 0.025);
    for id,i in pat.inside {
        let other = pat.inside_pair[i];
        assert(distance(live.positions[id],live.positions[other]) < 0.001);
        assert(live.uvs[id] != live.uvs[other]);
    }
    assert(garment::solve(s,0.624).status == garment::Status.Ok);
    var saved: float3[>..] = [];
    saved.append(s.sample);
    assert(garment::solve(s,1.2).status == garment::Status.Ok);
    assert(garment::solve(s,0.624).status == garment::Status.Ok && s.sample == saved);
    assert(garment::solve(s,-1).status == garment::Status.BadMotion);
}

fn detail_roundtrip() {
    var base = Mesh {};
    var pat = garment::Pattern {};
    assert(garment::sleeve(base,pat,garment::Sleeve { rows:7,columns:5,gap:0,end:v(0.3,0.26,0) }));
    var s = garment::State {};
    assert(garment::sew(s,base,pat).status == garment::Status.Ok);
    var hi = Mesh {};
    assert(garment::surface(hi,s));
    subdivide(hi,1);
    for &p,i in hi.positions {
        p += hi.normals[i]*0.0014;
        hi.uvs1.push(hi.uvs[i]*0.7);
    }
    var binding = garment::Detail {};
    assert(garment::bind_detail(binding,s,hi).status == garment::Status.Ok);
    assert(binding.pins.len == hi.positions.len && hi.positions.len > base.positions.len*3);
    let left = binding.pins[pat.inside[3]].pin.face;
    let right = binding.pins[pat.inside_pair[3]].pin.face;
    assert(left < base.faces.len/2 && right >= base.faces.len/2);
    var rendered = Mesh {};
    assert(garment::drape(rendered,s,binding).status == garment::Status.Ok);
    assert(rendered.positions == hi.positions);
    assert(garment::solve(s,0.383).status == garment::Status.Ok);
    assert(garment::drape(rendered,s,binding).status == garment::Status.Ok);
    assert(rendered.positions != hi.positions && rendered.uvs1 == hi.uvs1 && rendered.faces == hi.faces);
    var original = Mesh {};
    assert(garment::unpose(original,s,binding,rendered).status == garment::Status.Ok);
    for p,i in original.positions { assert(distance(p,hi.positions[i]) < 0.000001); }
    rendered.positions[35] += v(0,0,0.002);
    assert(garment::unpose(original,s,binding,rendered).status == garment::Status.Ok);
    assert(abs(distance(original.positions[35],hi.positions[35])-0.002) < 0.000001);
    var edited = garment::Detail {};
    assert(garment::bind_detail(edited,s,original).status == garment::Status.Ok);
    var again = Mesh {};
    assert(garment::drape(again,s,edited).status == garment::Status.Ok);
    for p,i in again.positions { assert(distance(p,rendered.positions[i]) < 0.000001); }
    assert(garment::restore(original,binding) && original.positions == hi.positions && original.normals == hi.normals);
    original.uvs[0] = float2 { -0.5,-0.5 };
    assert(garment::unpose(again,s,binding,original).status == garment::Status.BadDetail);
    assert(garment::bind_detail(edited,s,original).status == garment::Status.BadDetail);
    assert(garment::bind_detail(edited,s,original,garment::Space.Surface).status == garment::Status.Ok);
    assert(garment::bind(s,hi).status == garment::Status.Ok);
    assert(garment::drape(rendered,s,binding).status == garment::Status.BadDetail);
}

fn main() {
    panels();
    welds_and_ticks();
    hanging();
    detail_roundtrip();
    print("garment tests passed");
}
