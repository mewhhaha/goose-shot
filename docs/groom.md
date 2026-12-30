# Grooming hair and fur

[Puff](../examples/puff.goose) scatters short down over a round chick,
leaves the face clear with a density mask and builds a windblown crest
from three hand-drawn curves. Each curve is a guide. The physics solver
moves guides, and the mesh builder fills them out with tapered strands.

```sh
./goose-shot puff --at f21 --still build/puff.png --size 640x360 --spp 8
./goose-shot puff --at f21 --set breeze=0 --still build/calm.png --size 640x360 --spp 8
```

## Make a coat

Build the groom once in the same coordinates as the scalp. Keep the
`State` between samples for efficient forward playback. Apply the same
instance transform to the skin and its coat.

```goose
import shot from "../src";

var strands = groom::State {};

fn draw(s: Scene&, f: Frame) {
    var scalp = Mesh {};
    uv_sphere(scalp,0.6,32,20);
    if strands.guides.len == 0 {
        let brush = groom::Brush {
            count: 300, seed: 39, segments: 5, length: 0.14,
            comb: v(0,-1.7,-0.2), splay: 0.17, curl: 0.24, turns: 0.6
        };
        if !groom::scatter(strands,scalp,brush) { fail("invalid brush"); }
    }
    let air = sim::Physics {
        gravity: v(0,-2,0), drag: 8, spheres: [sim::Sphere { float3_0,0.59 }], hz: 60
    };
    let motion = groom::Dynamics { physics: air, gust: v(1.2,0,0), gust_hz: 0.8 };
    if !groom::solve(strands,motion,f.time) { fail("invalid dynamics"); }
    var fur = Mesh {};
    let style = groom::Style { children: 6, radius: 0.007, spread: 0.04 };
    if !groom::fibres(fur,strands,style) { fail("invalid style"); }
    let xf = at(v(0,0.8,0));
    instance(s,add_mesh(s,scalp),xf,Material { albedo: v(0.43,0.16,0.04) });
    instance(s,add_mesh(s,fur),xf,Material { albedo: v(0.88,0.49,0.12) });
    point_light(s,v(-2,3,2),v(36,30,25));
}

fn main() { film(Film { title: "Coat", frames: 60, fps: 30 },draw); }
```

### Distribute the roots

`groom::scatter(state, scalp, brush, density)` replaces the guides. It
weights each triangle by area and its average vertex density, then samples
the interpolated density inside the selected triangle. This avoids
concentrating roots where a model happens to have more triangles. Supply
one nonnegative `f32` per vertex or omit the slice for a uniform coat.
A triangle whose three weights are zero stays bare. Degenerate triangles
are skipped. A mesh with no weighted area returns `false`.

For a parting or shaped cut, pass an optional fifth argument containing
one `groom::Stroke` per vertex. Each root interpolates its neighbours'
`comb` vectors and positive `length_scale` values. They add to the global
stroke and multiply the global length respectively. To part the fur
along X = 0, assign `groom::Stroke { comb: v(3*p.x,0,0) }` at position
`p`. Pass `[]` for density if only the strokes vary.

| Brush field | Effect |
| --- | --- |
| `count`, `seed` | Number of guides and repeatable random seed. Raising the count leaves earlier roots unchanged |
| `segments`, `length` | Equal spans per guide and mean rest length in scene units |
| `variation` | Uniform length jitter by this fraction in either direction, from 0 to less than 1 |
| `comb` | Direction and strength of the stroke. Projected onto the surface and strongest near the tips |
| `splay` | Independent random tilt in the two tangent directions |
| `curl`, `turns` | Tangent tilt of a helix and signed turns along a guide |

The interpolated vertex normal determines the outward direction. A mesh
without vertex normals uses each face's winding. For a curl, give the brush
at least four segments per turn.

### Draw individual locks

`groom::guide` appends a polyline. Give it at least two distinct consecutive
points, an integer seed and optionally a surface normal to orient the disk
of child roots. Adding a guide returns the whole groom to its rest pose.
`groom::clear` removes all guides.

```goose
let lock = [v(0,0.6,0),v(0,0.74,0),v(0.04,0.86,0),v(0.13,0.92,0)];
if !groom::guide(strands,lock,712,v(0,1,0)) { fail("invalid curve"); }
```

## Simulate only the guides

Skip `solve` to use the rest pose. Otherwise, pass absolute time in seconds.
The solver advances whole ticks at `physics.hz`, stores the previous and
current poses, and interpolates for subframe samples. It preserves link
lengths by rebuilding the chain from the root after interpolation. A direct
seek, rewind or change of dynamics replays from rest when needed.
`groom::point(state, guideIndex, knotIndex)` reads a sampled position.
`groom::reset(state)` restores the rest pose without resampling roots.

- `physics.gravity` is acceleration. `physics.wind` and `gust` are air
  velocities. Use positive `physics.drag` in inverse seconds for wind to
  couple to the hair. A gust varies sinusoidally at `gust_hz`. The dot
  product of `wave` and the rest root adds spatial phase in radians.
- `sway` is a sinusoidal translation of the roots at `sway_hz`. To move
  the scalp along with the roots, offset it by
  `sway * trig::sin(6.283185307 * sway_hz * f.time)`.
- `root_hz` controls how strongly the first segment holds its direction.
  `bend_hz` controls the remaining segments' return to their local rest
  curvature. Higher values produce stiffer fibres. Zero frees that joint.
  A backward spring update and parallel transport preserve the combed
  shape as the chain turns. Start around 60 to 120 ticks per second.
- Sphere and ground contacts constrain the full line segment at each
  tick. Set `radius` for guide clearance. Keep roots outside solids and
  avoid overlapping obstacles with incompatible constraints. Contacts
  damp motion using `physics.friction` and ignore `bounce`.

For rotating roots, deforming triangles, moving shoulders and
child clearance, use the [character driver](locks.md).

This model has fixed or translating roots and one-way propagation down
each guide. It does not simulate torsion, strand-to-strand collisions or
swept collisions between ticks. Child fibres can cross obstacles. Reserve
extra clearance for their spread or reduce the spread near a solid.

## Turn curves into geometry

`groom::fibres(mesh, state, style)` appends indexed tubes. The first child
of each guide follows its centerline exactly. Other children start on a
disk of radius `spread`, converge toward the guide by `clump`, pick up
lateral waviness proportional to `frizz * spread`, and shorten by a random
fraction up to `trim`. Use `trim` from 0 to less than 1. `clump` and
`tip` range from 0 to 1. `radius` is the strand's base radius. `tip` is
the fraction of that radius remaining at the end. Zero creates a pointed
tip. The base is open so it can sit inside the scalp.

V increases from 0 at the root to 1 at the tip in the stored texture UVs.
U wraps around the circumference. With `dye: true`, U stays constant
along each strand and varies between strands. Puff uses this chart to
sample a tiny color palette from shadowed roots to pale tips.

Triangle cost is approximately `2 × guides × children × segments × sides`.
Use `children: 1` for motion tests, then increase the count for the final
image. Three sides per fibre work well for fine strands. Close-ups benefit
from more sides. Mesh output works with the same lighting, shadows,
motion blur and pose export as other geometry.
