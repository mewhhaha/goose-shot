import rigid from "../src";

fn vacuum() -> rigid::Config { rigid::Config { gravity: float3_0, planes: [] } }

fn close(a: float3, b: float3, error: f32) -> bool { distance(a, b) <= error }

// Check momentum and kinetic energy independently of the solver's tensors.
fn spin_momentum(b: rigid::Body, p: rigid::Pose) -> float3 {
    var inertia = float3_0;
    match b.shape {
        Sphere sp => { inertia = rgb(0.4 * b.mass * sp.radius * sp.radius); },
        Box cub => {
            let q = cub.half * cub.half;
            inertia = v(q.y + q.z, q.z + q.x, q.x + q.y) * (b.mass / 3.0);
        },
    }
    let local = rotate(conjugate(p.rotation), p.angular_velocity);
    rotate(p.rotation, inertia * local)
}

fn energy(b: rigid::Body, p: rigid::Pose) -> f32 {
    0.5 * (b.mass * length_sq(p.velocity) + dot(spin_momentum(b,p), p.angular_velocity))
}

fn check_flight() {
    var s = rigid::State {};
    let b = rigid::Body {
        shape: rigid::Shape.Box { half: v(0.8, 0.4, 0.27) },
        position: v(0, 3, 0), velocity: v(2, 1, 0), angular_velocity: v(1.1, 2.4, -0.6)
    };
    let cfg = rigid::Config { gravity: v(0, -10.0, 0), planes: [] };
    assert(rigid::solve(s, [b], cfg, -1.0));
    let first = rigid::pose(s, 0);
    assert(first.position == b.position);
    assert(rigid::solve(s, [b], cfg, 0.5));
    let mid = rigid::pose(s, 0);
    assert(close(mid.position, v(1, 2.25, 0), 0.00001));
    assert(close(mid.velocity, v(2, -4.0, 0), 0.00001));
    assert(rigid::solve(s, [b], vacuum(), 3.0));
    let last = rigid::pose(s, 0);
    assert(distance(last.angular_velocity, b.angular_velocity) > 0.1);
    assert(abs(length_sq(last.rotation) - 1.0) < 1e-6);
    assert(close(spin_momentum(b, first), spin_momentum(b, last), 0.001));
    assert(abs(energy(b, last) / energy(b, first) - 1.0) < 0.001);
}

fn check_stack() {
    var s = rigid::State {};
    var tower: rigid::Body[>..] = [];
    for i in 6 {
        tower.push(rigid::Body {
            shape: rigid::Shape.Box { half: float3_1 * 0.5 },
            position: v(0, i + 0.5, 0), rotation: spin(v(0, 1, 0), i * 0.07)
        });
    }
    // Yaw makes each overlap an octagon instead of four coincident corners.
    assert(rigid::solve(s, tower, rigid::Config {}, 4.0));
    for b, i in tower {
        let p = rigid::pose(s, i);
        assert(close(p.position, b.position, 0.01));
        assert(length(p.velocity) < 0.01 && length(p.angular_velocity) < 0.01);
        assert(abs(dot(p.rotation, b.rotation)) > 0.999);
    }
}

fn check_slide_and_roll() {
    var s = rigid::State {};
    let box = rigid::Body {
        shape: rigid::Shape.Box { half: v(0.7, 0.3, 0.45) }, position: v(0, 0.3, 0),
        velocity: v(4, 0, 0), friction: 0.5
    };
    let ground = rigid::Config { planes: [rigid::Plane { friction: 0.5 }] };
    assert(rigid::solve(s, [box], ground, 1.6));
    let stop = rigid::pose(s, 0);
    // Coulomb stopping distance v^2 / (2 mu g), within a single tick.
    assert(abs(stop.position.x - 16.0 / 9.81) < 0.034);
    assert(abs(stop.position.y - 0.3) < 0.001 && length(stop.velocity) < 0.001);
    let tilt = spin(v(0, 0, 1), 0.28);
    let normal = rotate(tilt, v(0, 1, 0));
    let sphere = rigid::Body { shape: rigid::Shape.Sphere { radius: 0.24 }, position: normal * 0.28 };
    let ramp = rigid::Body { shape: rigid::Shape.Box { half: v(2, 0.04, 1) }, rotation: tilt, mass: 0 };
    assert(rigid::solve(s, [sphere, ramp], rigid::Config { planes: [] }, 0.6));
    let roll = rigid::pose(s, 0);
    assert(abs(dot(roll.position, normal)-0.28) < 0.001);
    assert(abs(length(roll.velocity) - 0.24 * roll.angular_velocity.z) < 0.002);
    assert(abs(length(roll.velocity) - 5.0 / 7.0 * 9.81 * trig::sin(0.28) * 0.6) < 0.01);
    assert(rigid::pose(s, 1).position == float3_0);
}

fn check_balls() {
    var s = rigid::State {};
    let ball = rigid::Shape.Sphere { radius: 0.25 };
    let a = rigid::Body { shape: ball, position: v(-1.0, 0, 0), velocity: v(2, 0, 0), restitution: 0.75 };
    let b = rigid::Body { shape: ball, position: v(1, 0, 0), velocity: v(-1.0, 0, 0), mass: 3 };
    assert(rigid::solve(s, [a, b], vacuum(), 0.75));
    assert(close(rigid::pose(s, 0).velocity, v(-1.9375, 0, 0), 1e-5));
    assert(close(rigid::pose(s, 1).velocity, v(0.3125, 0, 0), 1e-5));
    // A deeply embedded body receives position repair without kinetic energy.
    let fixed = rigid::Body { shape: rigid::Shape.Box { half: float3_1 * 0.25 }, mass: 0 };
    let inside = rigid::Body { shape: ball, position: v(0, 0.19, 0) };
    assert(rigid::solve(s, [fixed, inside], vacuum(), 0.2));
    let p = rigid::pose(s, 1);
    assert(close(p.position, v(0, 0.5, 0), 0.001));
    assert(p.velocity == float3_0 && p.angular_velocity == float3_0);
}

fn check_boxes() {
    var s = rigid::State {};
    let a = rigid::Body {
        shape: rigid::Shape.Box { half: v(0.51, 0.43, 0.34) }, position: v(-1.3, 0.1, 0.11),
        rotation: spin(v(1, 2, 3), 0.43), velocity: v(3, 0, 0), mass: 1.6, restitution: 0.26
    };
    let b = rigid::Body {
        shape: rigid::Shape.Box { half: v(0.46, 0.37, 0.49) }, position: v(1.4, -0.1, 0.04),
        rotation: spin(v(0, 1, 2), -0.64), velocity: v(-1.3, 0.15, 0), mass: 2.4, restitution: 0.26
    };
    assert(rigid::solve(s, [a,b], vacuum(), 0.85));
    let p = rigid::pose(s, 0);
    let q = rigid::pose(s, 1);
    assert(q.velocity.x > 0.0 && length(p.angular_velocity) > 0.5 && length(q.angular_velocity) > 0.5);
    assert(close(p.velocity*a.mass + q.velocity*b.mass, a.velocity*a.mass + b.velocity*b.mass, 0.001));
    let initial = 0.5 * (a.mass * length_sq(a.velocity) + b.mass * length_sq(b.velocity));
    assert(energy(a,p) + energy(b,q) <= initial);

    // Skew rods overlap along all six face axes. Their edge cross product
    // separates them at first, then becomes the collision normal.
    let rod = rigid::Shape.Box { half: v(1, 0.04, 0.04) };
    let rotation = spin(v(0.3, 1, 0.6), 1.1);
    let n = unit(cross(v(1, 0, 0), rotate(rotation, v(1, 0, 0))));
    let r0 = rigid::Body { shape: rod };
    let r1 = rigid::Body { shape: rod, position: n*0.16, rotation: rotation, velocity: -n*1.5 };
    assert(rigid::solve(s, [r0,r1], vacuum(), 0.016));
    assert(s.contacts.len == 0 && rigid::pose(s, 0).velocity == float3_0);
    assert(rigid::solve(s, [r0,r1], vacuum(), 0.1));
    assert(dot(rigid::pose(s,0).velocity, n) < -0.4);
}

fn check_impacts() {
    var s = rigid::State {};
    let cube = rigid::Body {
        shape: rigid::Shape.Box { half: float3_1 * 0.5 },
        rotation: spin(v(0, 0, 1), 1.570796327), mass: 2
    };
    var cfg = vacuum();
    cfg.impacts.push(rigid::Impact { 0.25, 0, v(2, 0, 0), v(0.5, 0, 0) });
    assert(rigid::solve(s, [cube], cfg, 0.25));
    assert(rigid::pose(s, 0).velocity == float3_0);
    assert(rigid::solve(s, [cube], cfg, 0.75));
    let p = rigid::pose(s, 0);
    // Rotating the application point into world space puts it 0.5 above
    // the center. A rightward impulse turns this cube clockwise.
    assert(close(p.position, v(0.5, 0, 0), 1e-5));
    assert(close(p.angular_velocity, v(0, 0, -3.0), 1e-5));
    assert(abs(dot(p.rotation, spin(v(0, 0, 1), 1.570796327 - 1.5))) > 0.99999);
    cfg.impacts[0].offset = float3_0;
    assert(rigid::solve(s, [cube], cfg, 0.75));
    assert(rigid::pose(s, 0).angular_velocity == float3_0);
    cfg.impacts[0].body = 1;
    assert(!rigid::solve(s, [cube], cfg, 0.1));
}

fn check_fast_and_seek() {
    let a = rigid::Body {
        shape: rigid::Shape.Sphere { radius: 0.125 }, position: v(-2.0, 0, 0),
        velocity: v(35, 0, 0), restitution: 0.85
    };
    let wall = rigid::Body { shape: rigid::Shape.Box { half: v(0.012, 0.7, 0.7) }, mass: 0 };
    var s = rigid::State {};
    let cfg = rigid::Config { gravity: float3_0, hz: 30, max_substeps: 32, planes: [] };
    assert(rigid::solve(s, [a,wall], cfg, 0.20));
    assert(s.substeps > 1 && abs(rigid::pose(s,0).velocity.x + 29.75) < 0.0001);

    let box = rigid::Body { shape: rigid::Shape.Box { half: v(0.4, 0.26, 0.23) },
                            position: v(0, 1, 0), angular_velocity: v(0.2, 0.8, 2.0) };
    let floor = rigid::Config {};
    assert(rigid::solve(s, [box], floor, 0.434));
    let early = rigid::pose(s, 0);
    assert(rigid::solve(s, [box], floor, 1.398));
    let frame = rigid::pose(s, 0);
    assert(rigid::solve(s, [box], floor, 0.434));
    assert(early == rigid::pose(s, 0));
    var fresh = rigid::State {};
    assert(rigid::solve(fresh, [box], floor, 1.398));
    assert(frame == rigid::pose(fresh, 0));
    let xf = rigid::transform(fresh, 0);
    assert(xf.translation == frame.position && xf.rotation == frame.rotation && xf.scale == float3_1);
    let bad = rigid::Body { shape: rigid::Shape.Sphere { radius: 0 } };
    assert(!rigid::solve(s, [bad], floor, 0.0));
    assert(!rigid::solve(s, [box], rigid::Config { hz: 0 }, 0.0));
}

fn main() {
    check_flight();
    check_stack();
    check_slide_and_roll();
    check_balls();
    check_boxes();
    check_impacts();
    check_fast_and_seek();
    print("rigid-body tests passed");
}
