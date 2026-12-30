# Ripple surfaces

[Tide](../examples/tide.goose) places three illuminated paper lanterns on a
reflecting pool. The pulses travel through the mesh, intersect and reflect
at its edges. Compare the same camera pose with the impulses turned off.

```sh
./scripts/build examples/tide.goose
build/tide --allow-files . -- --at f0 --still build/tide.png --spp 16
build/tide --allow-files . -- --at f0 --still build/calm.png --spp 16 --set ripples=0
```

## Build a pool

The solver tracks a single surface height at each point of a rectangular XZ
grid. Use it for small waves, reflections and the motion of floating props.
It assumes constant resting depth and small displacements. It cannot model
breaking waves, horizontal flow or submerged objects displacing water.
Use the [whitewater effect](splash.md) to add impact spray and foam.
Use [3D liquid parcels](liquid.md) for a measured pour or a moving cup.

```goose
import shot from "../src";

var cache = water::State {};

fn draw(s: Scene&, f: Frame) {
    let pool = water::Pool {
        width: 4.8, depth: 4.8, columns: 153, rows: 153,
        mean_depth: 0.18, gravity: 9.81, damping: 0.8, hz: 90,
        drops: [
            water::Drop { 0.0, float2 { -0.5, 0.1 }, 0.31, -0.85 },
            water::Drop { 0.46, float2 { 0.6, -0.2 }, 0.28, 0.71 }
        ]
    };
    var sheet = Mesh {};
    if !water::surface(sheet, cache, pool, f.time) { fail("invalid pool"); }
    instance(s, add_mesh(s, sheet), Transform {}, Material {
        albedo: v(0.01, 0.12, 0.17), ior: 1.333, roughness: 0.2, clearcoat: 0.55
    });
    let xz = float2 { 0.23, 0.38 };
    let y, wet = water::height(cache, xz);
    if wet {
        var buoy = Mesh {};
        sphere(buoy, 0.085, 1);
        instance(s, add_mesh(s, buoy), at(v(xz.x, y + 0.035, xz.y)), Material {
            albedo: v(0.8, 0.21, 0.014), roughness: 0.37
        });
    }
    s.camera = Camera { eye: v(0.13, 1.76, 2.45), aim: float3_0, fov: 29 };
    point_light(s, v(-0.7, 1.8, -2.0), v(23, 29, 34));
    point_light(s, v(1.3, 1.35, 1.6), v(5, 4, 3.8));
}

fn main() { film(Film { title: "Pool", frames: 60, fps: 30 }, draw); }
```

## Size and timing

- `center` is the world-space center of the still surface. `width` and
  `depth` cover the X and Z spans. `mean_depth` is the depth of water
  below that surface. Use the same length units for all three dimensions.
- `columns` and `rows` count vertices. Both must be at least two. The front
  faces point upward. U increases toward +X and V toward +Z, starting at
  the lowest X and Z. The mesh contains a single sheet. Add a floor and
  walls separately if the material transmits light.
- Each `Drop` takes a start time in seconds, a world-space XZ center, a
  radius and a signed vertical speed in scene units per second. Positive
  pushes the center up, negative pushes it down. An opposing ring balances
  the initial velocity across the wet samples, including near the rim.
  Allow at least four grid intervals per radius for smooth propagation.
  A pulse confined to a single grid point has no compensating ring and
  produces no wave. Up to 64 drops can be supplied in any time order.
- `damping` controls velocity loss in inverse seconds. Zero preserves
  waves in the closed pool. Start near 0.7 for long ripples and increase
  the value to calm the surface sooner.

The wave speed is `c = sqrt(gravity * mean_depth)`. A centered finite
difference step advances the damped linear wave equation. With spacings
`dx = width / (columns - 1)` and `dz = depth / (rows - 1)`, the solver
raises the requested `hz` until `c * sqrt(1/dx² + 1/dz²) / hz <= 0.9`.
It also requires at least one step per damping time. `water::frequency(pool)`
returns the selected integer rate. Finer grids require more steps as well
as more vertices.

## Seeking and sampling

`water::surface(mesh, pool, time)` builds a still without a cache. For a
sequence, reuse `water::State` as in the example. Each call appends to the
provided mesh and returns a success flag. Invalid controls such as zero
width, negative start time or nonpositive radius return `false` before
appending. The solver snaps each disturbance to the first step boundary at
or after its time. Intermediate samples interpolate between adjacent solved
heights. Negative times sample the initial flat sheet.

`water::solve(cache, pool, time)` updates the cache without creating a mesh.
Seeking backward across steps or changing the pool settings rebuilds the
trajectory. A direct seek produces the same samples as a forward sequence.
`water::height(cache, xz)` bilinearly interpolates the last sampled heights
and returns world Y and a validity flag. A false flag means the point is
outside the pool, covers a cutout or has no solved state. The buoy in the
example follows the height without exerting a force on the water.

## Reflecting barriers

The outer rim reflects waves. To add a rectangular obstacle, put this field
inside the pool initializer.

```goose
barriers: [water::Barrier { center: float2 { 0, 0 }, size: float2 { 0.16, 1.8 } }],
```

The dimensions give full width and depth. Up to 16 axis-aligned barriers
can be combined. Each covered grid point blocks flow and the mesh omits
quads touching that point. A barrier thinner than the grid spacing can
fall between samples. Place visible geometry over the cutout, allowing up
to one extra cell at each edge. Drops centered inside a barrier are ignored.
A pulse whose radius spans both sides of a wall excites both wet regions.
