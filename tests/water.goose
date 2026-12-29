import water from "../src";

fn check_mesh() {
    var s = water::State {};
    var m = Mesh {};
    panel(m);
    let p = water::Pool { columns: 5, rows: 4, width: 4, depth: 6, center: v(3, 0.7, 1) };
    assert(water::surface(m, s, p, 4.0));
    assert(m.positions.len == 24 && m.normals.len == 24 && m.uvs.len == 24 && m.faces.len == 26);
    assert(m.normals[0] == v(0, 0, 1));
    assert(m.positions[4] == v(1, 0.7, -2.0) && m.positions[23] == v(5, 0.7, 4));
    assert(m.uvs[4] == float2_0 && m.uvs[23] == float2_1);
    for normal in m.normals[4..] { assert(normal == v(0, 1, 0)); }
    for f in m.faces[2..] {
        assert(f.x >= 4 && f.y >= 4 && f.z >= 4);
        let a = m.positions[f.x];
        assert(cross(m.positions[f.y]-a, m.positions[f.z]-a).y > 0.0);
    }
    let level, wet = water::height(s, float2 { 5, 4 });
    let outside, valid = water::height(s, float2 { 5, 4.1 });
    assert(wet && level == 0.7 && !valid);
    var broken = p;
    broken.width = 0.0;
    assert(!water::surface(m, s, broken, 3.0));
    broken = p;
    broken.drops.push(water::Drop { 0.0, float2_0, -0.02, 2.0 });
    assert(!water::surface(m, s, broken, 3.0));
    assert(m.positions.len == 24 && s.pool == p);
}

fn check_impulses() {
    let p = water::Pool {
        width: 2, depth: 2, columns: 33, rows: 33, hz: 64,
        drops: [water::Drop { 0.25, float2_0, 0.375, -1.5 }]
    };
    var s = water::State {};
    assert(water::solve(s, p, -1.0));
    assert(s.hz == 64 && s.tick == 0);
    assert(water::solve(s, p, 0.25));
    for h in s.even { assert(h == 0.0); }
    assert(water::solve(s, p, 0.25 + 0.5 / 64.0));
    let halfway, wet = water::height(s, float2_0);
    assert(wet && halfway < 0.0);
    assert(water::solve(s, p, 0.25 + 1.0 / 64.0));
    let whole, ok = water::height(s, float2_0);
    assert(ok && whole == halfway * 2.0);
    let between, valid = water::height(s, float2 { 0.03125, 0.03125 });
    let i = 16 * 33 + 16;
    assert(valid && abs(between - (s.odd[i] + s.odd[i+1] + s.odd[i+33] + s.odd[i+34]) * 0.25) < 1e-7);
    // A circular pulse on a square grid retains reflection symmetry.
    var m = Mesh {};
    assert(water::surface(m, s, p, 0.62));
    var tilted = false;
    for j in 33 {
        for k in 33 {
            let y = m.positions[j*33+k].y;
            assert(abs(y - m.positions[j*33+32-k].y) < 1e-6);
            assert(abs(y - m.positions[(32-j)*33+k].y) < 1e-6);
        }
    }
    for n in m.normals {
        assert(mesh_finite(n) && abs(length_sq(n)-1.0) < 1e-5 && n.y > 0.0);
        if abs(n.x) > 0.01 { tilted = true; }
    }
    assert(tilted);
}

fn check_seek() {
    var p = water::Pool {
        columns: 48, rows: 25, drops: [
            water::Drop { 0.305, float2 { 0.36, 0.45 }, 0.51, 0.8 },
            water::Drop { 0.03, float2 { -0.69, -0.65 }, 0.54, -0.71 }
        ]
    };
    var s = water::State {};
    var early = Mesh {};
    var later = Mesh {};
    var direct = Mesh {};
    var rewind = Mesh {};
    assert(water::surface(early, s, p, 0.267));
    assert(water::surface(later, s, p, 0.981));
    assert(water::surface(direct, p, 0.981));
    assert(water::surface(rewind, s, p, 0.267));
    assert(later.positions == direct.positions && later.normals == direct.normals);
    assert(early.positions == rewind.positions && early.normals == rewind.normals);
    p.drops[1].speed *= -1.0;
    var changed = Mesh {};
    assert(water::surface(changed, s, p, 0.267));
    assert(changed.positions != early.positions);
    for q, i in changed.positions { assert(q.y == -early.positions[i].y); }
}

// The leapfrog invariant uses adjacent time levels for the gradient term.
// This checks actual wave energy after many reflections, including walls.
fn energy(s: const water::State&) -> f64 {
    var e: f64 = 0.0;
    let n = s.pool.columns;
    for b, i in s.odd {
        if !s.wet[i] { continue; }
        let a = s.even[i];
        e += (a - b) * (a - b);
        if i % n != 0 && s.wet[i-1] { e += s.cx * (a - s.even[i-1]) * (b - s.odd[i-1]); }
        if i >= n && s.wet[i-n] { e += s.cz * (a - s.even[i-n]) * (b - s.odd[i-n]); }
    }
    return e;
}

fn check_stability() {
    var p = water::Pool {
        columns: 45, rows: 31, width: 2.75, depth: 3.75,
        mean_depth: 0.32, gravity: 12.5, hz: 1, damping: 0.0,
        drops: [water::Drop { 0.0, float2 { -1.32, 1.68 }, 0.47, 2.0 }],
        barriers: [water::Barrier { float2_0, float2 { 0.42, 0.62 } }]
    };
    var s = water::State {};
    // c=2, dx=1/16, dz=1/8 gives ceil(2*sqrt(320)/0.9) = 40.
    assert(water::frequency(p) == 40);
    assert(water::solve(s, p, 0.025));
    let initial = energy(s);
    assert(initial > 0.0 && s.cx + s.cz <= 0.81001);
    assert(water::solve(s, p, 40.0));
    assert(abs(energy(s) / initial - 1.0) < 0.0003);
    var total: f64 = 0.0;
    for h in s.even { assert(is_finite(h) && abs(h) < 0.15); total += h; }
    // Even a clipped pulse near a corner has zero net volume to roundoff.
    assert(abs(total / s.even.len) < 0.000001);
    p.damping = 2.0;
    assert(water::solve(s, p, 5.0));
    assert(energy(s) < initial * 0.001);
}

fn check_wall() {
    var p = water::Pool {
        columns: 33, rows: 25, width: 2, depth: 1.5,
        drops: [water::Drop { 0.0, float2 { -0.48, 0.0 }, 0.26, 1.5 }],
        barriers: [water::Barrier { float2_0, float2 { 0.02, 2.0 } }]
    };
    var s = water::State {};
    var m = Mesh {};
    assert(water::surface(m, s, p, 1.13));
    assert(m.faces.len == 2 * 30 * 24);
    for f in m.faces { assert(s.wet[f.x] && s.wet[f.y] && s.wet[f.z]); }
    var left = false;
    for point in m.positions {
        if point.x >= 0.0 { assert(point.y == 0.0); }
        else if abs(point.y) > 1e-6 { left = true; }
    }
    let h, wet = water::height(s, float2_0);
    assert(!wet && left);
    p.barriers.clear();
    assert(water::solve(s, p, 1.13));
    var right = false;
    for a, i in s.even { if i % p.columns > 16 && abs(a) > 1e-6 { right = true; } }
    assert(right);
}

fn main() {
    check_mesh();
    check_impulses();
    check_seek();
    check_stability();
    check_wall();
    print("water tests passed");
}
