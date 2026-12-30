import shot from "../src";
import binary;

fn topology() {
    var s = soft::State {};
    var m = Mesh {};
    assert(!soft::bind(s,m));
    assert(!soft::solve(s,soft::Config {},0.0));
    assert(!soft::surface(m,s));
    assert(soft::volume(s) == 0.0 && soft::center(s) == float3_0);
    plane(m,2,2);
    assert(!soft::bind(s,m));

    var cube = Mesh {};
    box(cube,v(2,3,4));
    for uv in cube.uvs { cube.uvs1.push(uv*0.5); }
    assert(soft::bind(s,cube));
    assert(s.particles.len == 8 && s.edges.len == 18);
    assert(abs(soft::volume(s)-24.0) < 0.00001);
    var flat = Mesh {};
    assert(soft::surface(flat,s,false));
    assert(flat.faces == cube.faces && flat.positions == cube.positions && flat.uvs == cube.uvs);
    assert(flat.uvs1 == cube.uvs1);
    for a,i in flat.normals { assert(dot(a,cube.normals[i]) > 0.99999); }

    let first = cube.faces[0];
    cube.faces[0] = int3 { first.x,first.z,first.y };
    assert(!soft::bind(s,cube)); // one inconsistent edge pair
    cube.faces[0] = int3 { first.x,first.x,first.z };
    assert(!soft::bind(s,cube));
    cube.faces[0] = int3 { first.x,first.y,99 };
    assert(!soft::bind(s,cube));
    cube.faces[0] = first;
    // Consistently inward winding is valid too.
    for &f in cube.faces { swap(f.y,f.z); }
    assert(soft::bind(s,cube) && s.rest_six < 0.0);
    let offset = cube.positions.len;
    box(cube,float3_1);
    assert(cube.uvs1.len == cube.positions.len && cube.uvs1[offset] == float2_0);
    for &p in cube.positions[offset..] { p.x += 5.0; }
    assert(!soft::bind(s,cube)); // two independent shells
    assert(s.particles.len == 0);
}

fn restrictions() {
    var s = soft::State {};
    var m = Mesh {};
    sphere(m,0.5,0);
    assert(soft::bind(s,m));
    let nan = binary::f32_of_bits(0x7fc00000);
    let normal = soft::Config {};
    assert(soft::solve(s,normal,0.2));
    let tick = s.tick;
    assert(!soft::solve(s,normal,nan));
    for c in [
        soft::Config { iterations: 0 }, soft::Config { shape: nan },
        soft::Config { volume: 1.1 }, soft::Config { stretch: -0.1 },
        soft::Config { radius: -1 }, soft::Config { angular_velocity: v(0,nan,0) },
        soft::Config { physics: sim::Physics { hz: 0 } },
        soft::Config { physics: sim::Physics { bounce: -0.2 } },
        soft::Config { physics: sim::Physics { spheres: [sim::Sphere { float3_0,0.0 }] } }
    ] { assert(!soft::solve(s,c,0.5)); }
    assert(s.tick == tick);
    m.positions[0].z = nan;
    assert(!soft::bind(s,m));
}

fn flight() {
    var s = soft::State {};
    var m = Mesh {};
    box(m,v(1,1.3,1.6));
    assert(soft::bind(s,m));
    let c = soft::Config {
        physics: sim::Physics { gravity: v(0,-10,0) },
        translation: v(-1,4,0), velocity: v(2,1,-1), angular_velocity: v(0,2,0), shape: 1.0
    };
    assert(soft::solve(s,c,-1.0));
    assert(distance(soft::center(s),c.translation) < 0.0001);
    assert(soft::solve(s,c,0.5));
    let com = soft::center(s);
    assert(distance(com,v(0,3.25,-0.5)) < 0.001);
    let q = spin(v(0,1,0),1.0);
    for &p,i in s.particles {
        let expected = com+rotate(q,p.rest);
        assert(distance(s.sample[i],expected) < 0.01);
    }
}

fn strain(s: const soft::State&) -> f32 {
    var sum: f32 = 0.0;
    for e in s.edges {
        let stretch = distance(s.sample[e.a],s.sample[e.b])/e.length-1.0;
        sum += stretch*stretch;
    }
    sqrt(sum/s.edges.len)
}

fn impact() {
    var s = soft::State {};
    var m = Mesh {};
    uv_sphere(m,0.7,24,12);
    assert(soft::bind(s,m));
    assert(s.particles.len == 266); // two poles, eleven rings
    let volume = soft::volume(s);
    let c = soft::Config { translation: v(0,2.5,0) };
    for f in 100 {
        assert(soft::solve(s,c,f/30.0));
        assert(abs(soft::volume(s)/volume-1.0) < 0.01);
        for x in s.sample { assert(mesh_finite(x) && x.y >= 0.0); }
        if f == 22 {
            var height: f32 = 0.0;
            for x in s.sample { height = max(height,x.y); }
            assert(height < 1.05); // rest diameter 1.4
            var out = Mesh {};
            assert(soft::surface(out,s));
            assert(out.uvs == m.uvs && out.faces == m.faces);
            // The first complete ring closes across two distinct U values.
            assert(out.positions[25] == out.positions[49]);
            assert(out.normals[25] == out.normals[49]);
            assert(out.uvs[25] != out.uvs[49]);
            for n in out.normals { assert(abs(length_sq(n)-1.0) < 0.0001); }
        }
        if f == 34 {
            for x in s.sample { assert(x.y > 0.08); } // airborne again
        }
    }

    var slack = soft::Config {
        physics: sim::Physics { ground: true, bounce: 0.0 },
        translation: c.translation, stretch: 0.0, volume: 0.0, shape: 0.0
    };
    assert(soft::solve(s,slack,0.72));
    let error = strain(s);
    assert(error > 0.2 && soft::volume(s) < volume*0.7);
    slack.stretch = 0.95;
    assert(soft::solve(s,slack,0.72));
    assert(strain(s) < 0.5*error);
}

fn obstacle() {
    var s = soft::State {};
    var m = Mesh {};
    sphere(m,0.4,0);
    assert(soft::bind(s,m));
    let ball = sim::Sphere { v(0,-0.6,0),0.15 };
    let c = soft::Config {
        physics: sim::Physics { gravity: float3_0, spheres: [ball], hz: 30 },
        translation: v(0,0.4,0), velocity: v(0,-60,0),
        stretch: 0.0, volume: 0.0, shape: 0.0, radius: 0.05
    };
    // A vertex moves two units during a tick, crossing the entire collider.
    assert(soft::solve(s,c,1.0/30.0));
    assert(abs(s.sample[s.indices[0]].y+0.4) < 0.00001);
    for x in s.sample { assert(distance(x,ball.center) >= 0.19999); }
}

fn playback() {
    var a = soft::State {};
    var b = soft::State {};
    var rest = Mesh {};
    sphere(rest,0.6,0);
    assert(soft::bind(a,rest) && soft::bind(b,rest));
    var c = soft::Config { translation: v(0,2,0), angular_velocity: v(0.7,1,0) };
    let t: f32 = 0.6317;
    assert(soft::solve(a,c,t));
    for i in 18 { assert(soft::solve(b,c,i/30.0)); }
    assert(soft::solve(b,c,t));
    assert(a.sample == b.sample && a.current == b.current);
    assert(soft::solve(b,c,1.315));
    assert(soft::solve(b,c,t));
    assert(a.sample == b.sample && a.particles == b.particles);
    // Fractional samples in reverse within one tick cannot bias the next step.
    let tick = b.tick;
    assert(soft::solve(b,c,t-0.001) && b.tick == tick);
    assert(soft::solve(b,c,0.725) && soft::solve(a,c,0.725));
    assert(a.sample == b.sample);
    c.velocity = v(1.0,0,0);
    assert(soft::solve(b,c,0.725));
    assert(a.sample != b.sample);
    assert(soft::bind(a,rest) && soft::solve(a,c,0.725));
    assert(a.sample == b.sample);
}

fn main() {
    topology();
    restrictions();
    flight();
    impact();
    obstacle();
    playback();
    print("soft body tests passed");
}
