# Sampling motion at a frame

The `sim` module takes time in seconds. A call at `f.time` works for a single
still, a reversed sequence or an independently rendered frame. The first
example draws a burst of beads on a floor. It builds one sphere mesh and
shares it across all live particles.

```goose
import shot from "../src";

fn draw(s: Scene&, f: Frame) {
    let emitter = sim::Emitter {
        count: 72, seed: 54, start: 0.1, duration: 0.2, lifetime: 1.8,
        origin: v(0, 0.2, 0), velocity: v(0, 4.8, 0),
        spread: v(1.6, 0.75, 1.6), radius: 0.04
    };
    let physics = sim::Physics {
        ground: true, drag: 0.2, bounce: 0.55, friction: 0.1
    };
    let beads = sim::particles(emitter, physics, f.time);
    var bead = Mesh {};
    sphere(bead, emitter.radius, 0);
    let id = add_mesh(s, bead);
    for p in beads {
        let age = p.age / p.lifetime;
        instance(s, id, at(p.position), Material {
            albedo: lerp(v(0.98, 0.51, 0.08), v(0.6, 0.06, 0.02), age),
            roughness: 0.25, metallic: 0.5
        });
    }
    var floor = Mesh {};
    plane(floor, 20.0, 20.0);
    instance(s, add_mesh(s, floor), Transform {}, Material { albedo: v(0.18, 0.22, 0.23) });
    point_light(s, v(-2.0, 4, 3), v(48, 42, 36));
}

fn main() { film(Film { title: "Beads" }, draw); }
```

For a continuous medium, [drive smoke, dust and flame](volume.md) with
the same particles and bake linear radiance and transmittance for playback.

## Particle timing

`count` is the total number emitted. Particle `i` is born at
`start + duration * i / count` and leaves at age `lifetime`. Use a zero
duration for a simultaneous burst. A seek returns only live particles in
increasing `id` order. Each record also has `position`, `velocity`, `radius`,
`age` and `lifetime`. The ID and emitter seed determine the random offsets,
so earlier particles expiring cannot change the path of a later one.

The optional `jitter` and `spread` vectors give per-axis half-ranges around
the starting position and velocity respectively. Set `spread: float3_0` for
a precise launch velocity. Without colliders, the engine evaluates gravity
and linear drag analytically at each particle's age. A floor or sphere
enables fixed steps with swept collision tests along the motion in each step.

## Draping a cloth

For open triangle meshes, joined panels and sleeves, see [sewn garments](garment.md).

[Silk](../examples/silk.goose) combines both simulation systems. A swept
cord follows the four moving edges of the blue cloth. The film reuses its
cloth cache as the camera moves and samples the particle field separately.
Try `--set wind=-0.3 --set bend=0.08` to change the direction of the drift
and stiffen the folds.

Use the following inside `draw` to drop a sheet over a ball. The sphere in
`Physics` supplies the collision shape. Create visible geometry separately.
Sample near 0.6 seconds to catch the corners falling past the ball.

```goose
let center = v(0, 0.65, 0);
let w = sim::Physics {
    ground: true, bounce: 0.0, drag: 0.6, wind: v(0, 0, 0.2),
    spheres: [sim::Sphere { center, 0.65 }]
};
let cloth = sim::Cloth {
    origin: v(-1.3, 1.8, -1.3), across: v(2.6, 0, 0), down: v(0, 0, 2.6),
    columns: 31, rows: 31, pin_top: false, radius: 0.018
};
var sheet = Mesh {};
sim::cloth(sheet, cloth, w, f.time);
instance(s, add_mesh(s, sheet), Transform {}, Material {
    albedo: v(0.2, 0.35, 0.7), roughness: 0.8
});
var ball = Mesh {};
sphere(ball, 0.65, 2);
instance(s, add_mesh(s, ball), at(center), Material { albedo: v(0.7, 0.45, 0.08) });
```

- `origin` is the top left vertex. The full span vectors `across` and `down`
  determine the width, height and orientation. The front normal points along
  `cross(down, across)`. Texture coordinates start at the top left.
- `columns` and `rows` count vertices. Both must be at least two. The default
  `pin_top: true` holds the entire first row. For two attachment points on
  a 31-column sheet use `pin_top: false, pins: [int2 { 0, 0 }, int2 { 30, 0 }]`.
  Up to 32 individual pins can use zero-based column and row indices.
- The solver projects distance constraints repeatedly. `structural` controls
  adjacent horizontal and vertical links, `shear` controls both diagonals and
  `bend` controls links two vertices apart. Values from 0 to 1 give the
  fraction of error corrected per iteration. More `iterations` reduces
  stretching at a cost proportional to the number of links.
- For a series of samples, create `var state = sim::ClothState {};` once and
  call `sim::cloth(mesh, state, cloth, w, time);` with a fresh mesh at each
  time. The cache keeps the last two solved poses. Seeking behind them or
  changing controls resets the solve. Substep samples interpolate between
  poses, so querying an intermediate frame does not change later frames.

## Physics controls and limits

| Field in `sim::Physics` | Effect |
| --- | --- |
| `gravity` | Acceleration, default `(0, -9.81, 0)` in scene units per second squared |
| `drag`, `wind` | Linear drag in inverse seconds toward the specified air velocity. Wind has no effect at zero drag |
| `ground`, `floor_y` | Enable a horizontal collision plane at the specified Y |
| `spheres` | Up to eight static spheres, each with a center and radius |
| `bounce`, `friction` | Fraction of incoming normal speed returned and tangential speed removed per impact, from 0 to 1 |
| `hz` | Fixed solver frequency, default 120 steps per second |

The collision radius is the clearance for each particle or cloth vertex.
Leave room for the gaps between cloth vertices by raising the clearance or
increasing grid density. Pins stay at their rest positions even inside a
collider. Cloth has no self-collision, particle-to-particle contact or
coupling to the visible triangle meshes. Use separated colliders where
possible. The particle solver handles up to four impacts per step. Increase
`hz` for strong accelerations or multiple nearby obstacles.

For grains that settle in a pile and hold a footprint, use a
[granular bed](granular.md). It tracks the mass and packing of each
column under a moving collider.
