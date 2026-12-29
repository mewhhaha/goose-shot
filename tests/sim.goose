import sim from "../src";

fn check_emission() {
    var e = sim::Emitter {
        count: 8, start: 0.25, duration: 1.0, lifetime: 0.5,
        seed: 912, jitter: v(1, 0, 0), spread: v(1, 0, 1)
    };
    let w = sim::Physics {};
    let before = sim::particles(e, w, 0.24);
    let at_start = sim::particles(e, w, 0.25);
    let mid = sim::particles(e, w, 0.75);
    let tail = sim::particles(e, w, 1.5);
    let after = sim::particles(e, w, 1.625);
    assert(before.len == 0 && at_start.len == 1 && after.len == 0);
    assert(mid.len == 4 && mid[0].id == 1 && mid[3].id == 4);
    assert(mid[3].age == 0.0 && tail.len == 1 && tail[0].id == 7);
    let again = sim::particles(e, w, 0.75);
    assert(mid == again);
    e.seed = 913;
    let changed = sim::particles(e, w, 0.75);
    assert(mid != changed);
    e.duration = 0.0;
    let burst = sim::particles(e, w, 0.25);
    assert(burst.len == 8);
    for p, i in burst {
        assert(p.id == i && p.age == 0.0);
        assert(abs(p.position.x) <= 1.0 && p.velocity.y == 3.0);
    }
}

fn check_free_flight() {
    let e = sim::Emitter {
        count: 1, duration: 0.0, origin: v(0, 2, 0),
        velocity: v(4, 3, 0), spread: float3_0
    };
    let w = sim::Physics { gravity: v(0, -10.0, 0) };
    let p = sim::particles(e, w, 0.5);
    assert(p[0].position == v(2, 2.25, 0) && p[0].velocity == v(4, -2.0, 0));
    // With no gravity, velocity relative to wind decays exponentially.
    let air = sim::Physics { drag: 2.0, gravity: float3_0, wind: v(1, 0, 0) };
    let q = sim::particles(e, air, 0.5);
    assert(abs(q[0].velocity.x - 2.1036383) < 0.00001);
    assert(abs(q[0].position.x - 1.4481808) < 0.00001);
    let thin = sim::Physics { drag: 0.0000001, gravity: w.gravity };
    let almost = sim::particles(e, thin, 0.5);
    assert(distance(almost[0].position, p[0].position) < 0.00001);
}

fn check_hits() {
    let drop = sim::Emitter {
        count: 1, duration: 0.0, origin: v(0, 1.1, 0), radius: 0.1,
        velocity: v(1, -2.0, 0), spread: float3_0
    };
    let floor = sim::Physics {
        gravity: float3_0, ground: true, friction: 0.25, bounce: 0.5, hz: 1
    };
    let p = sim::particles(drop, floor, 0.75);
    assert(distance(p[0].position, v(0.6875, 0.35, 0)) < 0.00001);
    assert(distance(p[0].velocity, v(0.75, 1, 0)) < 0.00001);

    // One step crosses both sides of the sphere. The first contact must win.
    let fast = sim::Emitter {
        count: 1, duration: 0.0, origin: v(-2.0, 0, 0), radius: 0.0,
        velocity: v(4, 0, 0), spread: float3_0
    };
    let obstacle = sim::Physics {
        gravity: float3_0, friction: 0.0, bounce: 1.0, hz: 1,
        spheres: [sim::Sphere { float3_0, 0.5 }]
    };
    let bounced = sim::particles(fast, obstacle, 1.0);
    assert(bounced[0].position == v(-3.0, 0, 0));
    assert(bounced[0].velocity == v(-4.0, 0, 0));
    let falling = sim::Physics { ground: true, bounce: 0.0 };
    let settled = sim::particles(drop, falling, 1.5);
    assert(abs(settled[0].position.y - 0.1) < 0.00001);
    assert(abs(settled[0].velocity.y) < 0.00001);
}

fn check_cloth_grid() {
    let c = sim::Cloth {
        columns: 5, rows: 4, origin: v(-1.0, 2, 0),
        across: v(2, 0, 0), down: v(0, -1.5, 0), pin_top: false
    };
    let w = sim::Physics { gravity: v(0, -10.0, 0), hz: 60 };
    var m = Mesh {};
    panel(m);
    var cache = sim::ClothState {};
    sim::cloth(m, cache, c, w, 0.5);
    assert(m.positions.len == 24 && m.faces.len == 26);
    assert(m.normals[0] == v(0, 0, 1) && m.positions[0] == v(-0.5, -0.5, 0));
    assert(m.uvs[4] == float2_0 && m.uvs[23] == float2_1);
    // 31 structural, 24 diagonal and 22 two-hop links.
    assert(cache.links.len == 31 + 24 + 22);
    for p, i in m.positions[4..] {
        let start = c.origin + v(0.5 * (i % 5), -0.5 * (i / 5), 0);
        assert(distance(p, start - v(0, 1.25, 0)) < 0.0001);
        assert(dot(m.normals[i + 4], v(0, 0, 1)) > 0.999);
    }
    for f in m.faces[2..] {
        assert(f.x >= 4 && f.y >= 4 && f.z >= 4);
        let a = m.positions[f.x];
        assert(cross(m.positions[f.y] - a, m.positions[f.z] - a).z > 0.0);
    }
}

fn check_pins_and_seek() {
    var c = sim::Cloth { columns: 7, rows: 6, pins: [int2 { 3, 5 }] };
    var w = sim::Physics { wind: v(0, 0, 2), drag: 1.0, hz: 60 };
    var state = sim::ClothState {};
    var early = Mesh {};
    var forward = Mesh {};
    var fresh = Mesh {};
    var rewind = Mesh {};
    sim::cloth(early, state, c, w, 0.167);
    sim::cloth(forward, state, c, w, 0.63);
    sim::cloth(fresh, c, w, 0.63);
    sim::cloth(rewind, state, c, w, 0.167);
    assert(forward.positions == fresh.positions && forward.normals == fresh.normals);
    assert(rewind.positions == early.positions && rewind.normals == early.normals);
    for x in c.columns {
        let anchor = c.origin + c.across * ((x as f32) / (c.columns - 1));
        assert(forward.positions[x] == anchor);
    }
    assert(forward.positions[38] == c.origin + c.down + c.across * 0.5);
    assert(forward.positions[24].z > 0.01);
    // Changing controls at the same time invalidates the cached trajectory.
    w.wind = v(0, 0, -2.0);
    var changed = Mesh {};
    sim::cloth(changed, state, c, w, 0.167);
    assert(changed.positions[24].z < 0.0);
    c.pin_top = false;
    var unpinned = Mesh {};
    sim::cloth(unpinned, state, c, w, 0.167);
    assert(unpinned.positions[0].y < c.origin.y);
}

fn check_drape() {
    let c = sim::Cloth {
        origin: v(-1.3, 1.8, -1.3), across: v(2.6, 0, 0), down: v(0, 0, 2.6),
        pin_top: false, columns: 13, rows: 13, radius: 0.018
    };
    let collider = sim::Sphere { v(0, 0.65, 0), 0.65 };
    let w = sim::Physics { drag: 0.6, ground: true, floor_y: 0.4, bounce: 0.0, spheres: [collider] };
    var m = Mesh {};
    sim::cloth(m, c, w, 0.627);
    var lowest: f32 = 1.8;
    var nearest: f32 = 1.8;
    for p, i in m.positions {
        assert(mesh_finite(p));
        assert(abs(length_sq(m.normals[i]) - 1.0) < 0.00001);
        lowest = min(lowest, p.y);
        nearest = min(nearest, distance(p, collider.center));
        if i % c.columns > 0 { assert(distance(p, m.positions[i - 1]) < 0.28); }
        if i >= c.columns { assert(distance(p, m.positions[i - c.columns]) < 0.28); }
    }
    assert(abs(lowest - w.floor_y - c.radius) < 0.001);
    assert(abs(nearest - (collider.radius + c.radius)) < 0.001);
}

fn main() {
    check_emission();
    check_free_flight();
    check_hits();
    check_cloth_grid();
    check_pins_and_seek();
    check_drape();
    print("simulation tests passed");
}
