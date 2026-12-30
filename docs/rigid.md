# Rigid-body animation

[Cascade](../examples/cascade.goose) starts eleven porcelain dominoes with
one off-center impulse. Each tile and its brass inlay share one body pose.
The camera follows the collision through the row. Compare a softer push
at the same frame without recompiling.

```sh
./scripts/build examples/cascade.goose
build/cascade --allow-files . -- --at f40 --still build/cascade.png
build/cascade --allow-files . -- --at f40 --still build/soft.png --set push=0.36
```

## Knock over a stack

The example uses a single box mesh for three dynamic bodies. A strike near
the top of the upper block adds both linear and angular momentum. The floor
is a separate visible mesh at the height of the default collision plane.

```goose
import shot from "../src";

var cache = rigid::State {};

fn draw(s: Scene&, f: Frame) {
    let half = v(0.31, 0.21, 0.29);
    var bodies: rigid::Body[>..] = [];
    for i in 3 {
        bodies.push(rigid::Body {
            shape: rigid::Shape.Box { half }, position: v(-0.4, (2*i+1)*half.y, 0),
            mass: 0.6, friction: 0.57, restitution: 0.12
        });
    }
    let cfg = rigid::Config {
        impacts: [rigid::Impact { 0.25, 2, v(1.02, 0.28, 0), v(0, 0.17, 0.08) }]
    };
    if !rigid::solve(cache, bodies, cfg, f.time) { fail("invalid rigid-body setup"); }
    var block_mesh = Mesh {};
    rounded_box(block_mesh, half * 2.0, 0.028, 3);
    let model = add_mesh(s, block_mesh);
    for i in bodies.len {
        let color = if i == 2 { v(0.8, 0.27, 0.05) } else { v(0.12, 0.27, 0.42) };
        instance(s, model, rigid::transform(cache, i), Material { albedo: color });
    }
    var floor = Mesh {};
    cyclorama(floor, 20, 7, -4.0, 1.8, 8);
    instance(s, add_mesh(s, floor), Transform {}, Material { albedo: v(0.13, 0.15, 0.18) });
    point_light(s, v(-1.6, 3.8, 2.2), v(59, 49, 37));
    point_light(s, v(2.4, 1.65, 2.85), v(16, 19, 24));
    s.camera = Camera { eye: v(1.8, 1.65, 3.8), aim: v(0, 0.57, 0), fov: 29 };
}

fn main() { film(Film { title: "Stack", frames: 54, fps: 30 }, draw); }
```

A fractured prop can start with [breakable bonds](bonds.md) between
pieces. An impulse or an ordinary collision can release a shared face
and emit a debris event.

## Bodies and contacts

`rigid::Body` takes a `shape` plus the initial pose and surface properties.
A collider is centered on the mesh's local origin. Build the visible mesh at
its final size. `rigid::transform` returns a translation and unit quaternion
with scale one. A beveled block can use a box collider with the same outer
dimensions. Bevels, inlays and other visible details do not change contacts.

| Field | Meaning |
| --- | --- |
| `shape` | `rigid::Shape.Sphere { radius: 0.25 }` or `rigid::Shape.Box { half: v(0.4, 0.3, 0.2) }`. The box has full dimensions 0.8 × 0.6 × 0.4. |
| `position`, `rotation` | Initial center of mass and orientation. Use `spin(axis, angle)` with an angle in radians. |
| `velocity`, `angular_velocity` | Initial world-space vectors in units per second and radians per second. |
| `mass` | Positive mass for a moving body, zero for a fixed obstacle. Static bodies ignore initial velocities and impulses. |
| `friction` | Nonnegative coefficient. Each contact takes the geometric mean of the two materials. |
| `restitution` | Rebound fraction from 0 to 1. The larger value wins. Rebounds below the speed threshold are suppressed. |

A `rigid::Plane` bounds the solid side of an infinite surface. The allowed
side satisfies `dot(unit(normal), position) >= offset`. The default floor has
normal `(0, 1, 0)` and offset zero. Use `planes: []` for open space. A plane
accepts the same friction and restitution fields as a body. Supply up to
eight planes or use zero-mass boxes for finite ramps and barriers.

## Timing, controls and limits

- Call `rigid::solve(state, bodies, config, seconds)` with the same initial
  bodies at each sample. Reusing the state lets forward samples continue
  from the previous tick. An earlier tick or a change to the input list or
  configuration rebuilds the trajectory. Negative time selects the initial
  pose. Invalid dimensions, mass, contact controls or impulse indices return
  `false`. Check the result before querying the state.
- `rigid::pose(state, i)` returns position, rotation, velocity and angular
  velocity. Indices refer to the original body order. Subframe samples
  interpolate adjacent solved poses, using normalized quaternion interpolation
  for rotation. Interpolation does not alter the next physics step.
- `impacts` holds up to 64 `rigid::Impact { time, body, impulse, offset }`
  values. A strike acts at the first tick boundary at or after its time.
  The impulse changes world momentum, while the optional offset is a point
  in the body's local frame relative to the center of mass. Zero offset
  gives a straight push. A nonzero lever arm can spin the body.
- `gravity` defaults to `(0, -9.81, 0)`. `damping` and `angular_damping`
  attenuate linear and angular velocity in inverse seconds. Both default to
  zero. In free rotation, asymmetric boxes use a midpoint update of angular
  velocity from the world angular momentum.
- `hz` defaults to 120 ticks per second. The solver estimates translational
  and rotational travel and subdivides a tick up to `max_substeps` times
  (default 8). Collisions are detected at discrete poses. Thin shapes and
  fast impacts can still tunnel if the budget is exhausted. Raise `hz` or
  `max_substeps` in that case.
- `iterations` defaults to 20 velocity sweeps. `position_iterations`
  defaults to 5 separate penetration corrections. Increase both for tall
  stacks or large mass ratios. `tolerance` allows 0.0001 units of penetration
  by default. A contact band six times that wide keeps resting corners
  active. Scale this distance down for miniature models. The default
  `bounce_threshold` is 0.35 scene units per second.

Collision detection sorts world bounds along X, then tests candidate pairs.
Boxes use the six face normals and nine edge cross products as separating
axes. Face contacts clip the opposing face to the support area. The impulse
solver reuses nearby contact forces, alternates its sweep direction and
limits tangential impulse by the Coulomb friction bound. Positional repairs
are kept separate from physical velocity. The supported shapes are solid
uniform spheres, oriented boxes and fixed planes. For attached bodies and
skeleton handoff see [joints and ragdolls](joints.md). Arbitrary mesh
collision and deforming bodies remain outside this module.

## Collision shapes in game engines

The sample [Godot 4 importer](../engine/godot/goose_bodies.gd) reads a
versioned body description from glTF. Try it with Cascade.

```sh
./goose-shot cascade --export-animation build/cascade.glb
```

Copy the GLB and the importer into the Godot project. Load the initial
pose with physics enabled, add a floor to the level and apply an impulse.
For playback of the recorded clip, pass `false` as the second argument.
This alternative creates no colliders. Physics mode removes the animation
players before the scene enters the tree, including any unrelated tracks.

```gdscript
var bodies = preload("res://goose_bodies.gd")
var row = bodies.load_scene("res://cascade.glb", true)
add_child(row)
await get_tree().physics_frame
row.get_node("Domino0").apply_impulse(Vector3(0.61, 0, 0), Vector3(0, 0.39, 0))
```

In Goose, create the visual instances using **body-local** transforms.
Call `rigid::bind_body(scene, name, body, pose, visual_ids, offset)` and
check its error string. The body pose is a world-space translation and
unit quaternion. List the instance indices once, in child order. The
optional collider offset defaults to zero. Call `evaluate_nodes(scene)`
to update render poses outside a film. The glTF writer creates a meshless,
unit-scale scene root with a mesh child for each part. Unbound meshes
such as the backdrop stay visual only. Parent transforms, animated scale,
duplicate bindings and missing instance IDs are rejected for bodies.

Each body's `node.extras.goose_body` object uses version 1. Distances
are metres in glTF's right-handed, Y-up axes. The metadata is a Goose Shot
convention. Generic readers can ignore it and play the ordinary animation.

| Key | Meaning |
| --- | --- |
| `version` | Integer 1 |
| `shape` | `box` with positive local XYZ half extents in `half`, or `sphere` with positive `radius` |
| `offset` | Local XYZ distance from the body origin to the collider center |
| `mass` | Kilograms, zero means a static obstacle |
| `friction`, `restitution` | Nonnegative friction and bounce fraction from 0 to 1 |
| `velocity`, `angular_velocity` | Initial world XYZ in m/s and radians/s from the body definition |

Starting velocities describe the supplied body, even if a later frame
is exported. Gravity, ground planes, impulses and solver settings belong
to the game. Contact mixing and trajectories can differ between solvers.
The [engine test](interchange.md#test-cascade-in-a-game-engine) checks
both ownership modes, collider sizes, an offset static sphere and a real
off-center impulse with gravity disabled.
