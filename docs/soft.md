# Elastic shells

Use [volumetric solids](solid.md) when you need local compression and a separate render mesh.
See [vertex animation textures](vat.md) for a game-ready bake of this simulation.

[Bonbon](../examples/bonbon.goose) drops a fluted candy onto a ceramic plinth.
Watch the stripes spread sideways on impact at frame 19 and draw back
together as the candy leaves the surface at frame 33.

```sh
./goose-shot bonbon --at f19 --size 768x432 --spp 24 --still build/squash.png
./goose-shot bonbon --at f33 --size 768x432 --spp 24 --still build/rebound.png
./goose-shot movie bonbon build/bonbon.mp4 --size 640x360 --spp 8
```

| Frame 19 | Frame 33 |
| --- | --- |
| [![Compression at impact](gallery/bonbon.png)](../examples/bonbon.goose) | [![Rebound off the plinth](gallery/rebound.png)](../examples/bonbon.goose) |

## Bind once and sample by time

Keep one `soft::State` per object. Build the undeformed mesh in local space.
Use `translation` to place it in the same coordinates as the colliders.
The output mesh already includes that displacement.

```goose
import shot from "../src";

var shell = soft::State {};

fn cushion(s: Scene&, f: Frame) {
    if shell.particles.len == 0 {
        var rest = Mesh {};
        uv_sphere(rest,0.65,32,16);
        assert(soft::bind(shell,rest));
    }
    let drop = soft::Config {
        physics: sim::Physics { ground: true, floor_y: 0.0, bounce: 0.2 },
        translation: v(0,2,0), velocity: v(0.3,0,0),
        stretch: 0.22, volume: 0.9, shape: 0.04
    };
    assert(soft::solve(shell,drop,f.time));
    var m = Mesh {};
    assert(soft::surface(m,shell));
    instance(s,add_mesh(s,m),Transform {},Material { albedo: v(0.7,0.12,0.03) });
}

fn draw(s: Scene&, f: Frame) {
    cushion(s,f);
    var floor = Mesh {};
    plane(floor,12,12);
    instance(s,add_mesh(s,floor),Transform {},Material { albedo: v(0.08,0.12,0.17) });
    point_light(s,v(-2,4,3),v(78,66,51));
    s.camera = orbit(v(0.25,1.1,0),5,0.25,0.4,34);
}

fn main() { film(Film { title: "Cushion", frames: 60, fps: 30 }, draw); }
```

For a moving camera target use `soft::center(shell)`, the
mass-weighted center of the sampled surface. `soft::volume(shell)` returns
the absolute enclosed volume in cubic scene units.

## Geometry

`soft::bind(state,rest)` copies one closed triangular shell. Use a single
connected surface, consistent winding and positive-area faces. Either
winding works. Each edge must be shared by two faces traversing that edge
in opposite directions. A failed bind clears the state and returns
`false`. Call it again after changing the rest geometry.

Exactly coincident positions share one simulation particle, including
the poles and UV seam of a sphere. Each face distributes its mass among
its three corners in proportion to its area. The mesh can omit UVs or
supply one pair per vertex. `soft::surface(out,state)` replaces the output
mesh, restoring the original indices and UVs. Smooth normals cross welded
seams. Use `soft::surface(out,state,false)` to recompute normals within
the original vertex charts, for example to retain the sharp edges of a box.

## Tuning the motion

| Control | Default | Effect |
| --- | --- | --- |
| `stretch` | 0.18 | Fraction of each edge length error corrected per pass. Increase for a taut skin. |
| `volume` | 0.9 | Fraction of the signed volume error targeted per pass. Reduce for a more compressible object. |
| `shape` | 0.018 | Fraction pulled toward the rest shape per tick, after fitting its rotation and translation. Increase for a quicker rebound. |
| `iterations` | 4 | Positive number of passes over edges, volume and contacts per tick. |
| `radius` | 0 | Nonnegative clearance around each simulated point. |
| `translation`, `velocity`, `angular_velocity` | Zero | Initial offset, linear speed and world-space spin in radians per second about the mass center. |

All three correction fractions range from zero to one. Solve edge lengths
and volume together for a balloon-like response. A tightly constrained
shape moves closer to a rigid shell. Volume is a global constraint, and
the solver limits its correction on a nearly flattened object. Expect
some error during contact.

`soft::Config {}` enables the ground at Y = 0 with bounce 0.1. Supplying
a fresh `sim::Physics {}` instead disables the ground. That record also
controls gravity, wind, linear drag, friction, bounce and up to eight
stationary spheres. A particle's free-flight segment is tested for impact,
then the solver projects remaining overlaps after each pass. Use smaller
steps or a finer mesh for small obstacles. Contacts are per vertex.
Self-collision, collisions between shells and tests against arbitrary
triangle meshes are outside this solver.

## Replay

The solver advances whole ticks at `physics.hz` (120 by default). A
fractional time interpolates the last two poses and projects the sample
out of colliders without modifying either saved pose. Sampling an earlier
interval or changing the configuration replays from the bound rest mesh.
Negative times select the start. Invalid controls or nonfinite times
return `false`. Keep the rate, mesh resolution and iteration count fixed
when comparing takes because they affect the effective stiffness.
