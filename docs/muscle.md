# Animate an arm with muscles and tendons

The [flexion study](../examples/rig/flex.goose) bends the elbow from
0° to 90°, holds the joint, tightens the biceps, turns the palm and lowers
the arm. Compare frames 30 and 48. The joints and camera are identical.
As effort rises, more of the muscle volume gathers near the profile peak.

| Relaxed at 90° | Activated at 90° |
| --- | --- |
| ![Resting biceps](gallery/flex-rest.png) | ![Shorter, thicker belly](gallery/flex-active.png) |

```sh
./goose-shot examples/rig/flex.goose --at f30,f48 --size 480x240 --spp 28 --set close=1 --stills build/flex-pair
./goose-shot examples/rig/flex.goose --at f70 --set paths=1 --still build/paths.png
./goose-shot examples/rig/flex.goose --at f0,f15,f30,f48,f78,f120 --stills build/gesture
```

Set `effort=0` to watch passive changes in length. The triceps lengthens as
the biceps shortens. The example uses stylized proportions in metres and
short flared collars connecting the end landmarks to the bone shafts.

In [Catch](catch.md), a weighted elbow motor supplies the pose and effort.
Use the controls to compare impact direction, muscle strength and load.

## Direct a contraction

Build the [bones and landmarks](bones.md) first. Keep one binding for each
muscle. A binding measures the neutral skeleton even when the joints are
already posed. Animate the skeleton, then evaluate its muscles in model
space. Render their output with an identity transform.

```goose
import shot from "../src";

fn main() {
    var s = rig::Skeleton {};
    var model = bone::Model {};
    let ids,err = arm::build(s,model);
    assert(err.len == 0);
    var biceps = muscle::Binding {};
    var triceps = muscle::Binding {};
    assert(muscle::upper(biceps,s,model,ids).status == muscle::Status.Ok);
    assert(muscle::upper(triceps,s,model,ids,true).status == muscle::Status.Ok);
    assert(arm::pose(s,ids,1.57079633,0.5));

    let keys = [muscle::Command { 0.3,1 },muscle::Command { 1.1,0 }];
    var front = muscle::Sample {};
    var back = muscle::Sample {};
    assert(muscle::animate(front,biceps,s,model,0.7,keys).status == muscle::Status.Ok);
    assert(muscle::sample(back,triceps,s,model,0.05).status == muscle::Status.Ok);
    var belly = Mesh {};
    var ends = Mesh {};
    assert(muscle::surface(belly,ends,front,24));
    assert(front.peak > biceps.profile.radius);
}
```

`sample` takes an instantaneous effort in 0–1. `animate` takes an ordered
list of commands with time in seconds and a target effort. A command starts
a smooth ramp from the effort already reached. Rising ramps use
`Profile.contract` seconds, falling ramps use `release`. A duration of zero
makes a step. Each sample evaluates the commands from the start, so a
direct seek and a sequential pass give identical mesh positions.

## Route a custom muscle

Call `muscle::bind(binding,s,model,origin,insertion,guides,wraps,profile)`.
Supply landmark names for both ends and any intermediate guides. Keep the
model's landmark and bone ordering stable or rebind. A `Wrap` names a bone
index, the preferred side in that bone's local coordinates and extra
clearance in metres. For a shaft along X, use `v(0,1,0)` to route above it
or `v(0,-1,0)` to route below. The hint must have a component perpendicular
to the shaft. Add a guide for paths around several obstacles.

The solver interpolates the guide spans, pins the controls, then alternates
smoothing with projections around the selected bone capsules. It samples
the route into eight segments per tendon and 32 across the belly. A single
transported frame keeps the surfaces coincident at each tendon rim.
`surface` appends to two meshes, with a closed belly for volume checks.
`draw` takes separate materials for the belly and both tendons.

Inspect the returned `Report` before drawing. A bad name, invalid profile,
invalid wrap or malformed effort track has a distinct status. `Collapsed`
means that the target volume or length cannot fit the tendon dimensions.
`Discontinuous` marks a collapsed span or abrupt direction change.
`Penetrating` gives the segment, bone and signed clearance between a
tapered path segment and a selected capsule. Use `muscle::inspect` on a
sample to draw gold controls and a cyan route that turns red on failure.
`inspect_clearance` checks another capsule without changing the route.
These tests use capsule proxies. They do not test arbitrary mesh contacts
or collisions between muscles.

## Shape and volume

`Profile.proximal` and `distal` are tendon lengths along the path.
`tendon` supplies their fixed radius. `radius` sets the resting peak,
`peak` places it along the belly in 0.05–0.95 and `effort` scales how
strongly activation concentrates the profile around that peak. For each
pose, the solver integrates the squared piecewise linear radii and solves
a quadratic for the peak height that preserves resting belly volume.

| Elbow | Relaxed biceps length | Relaxed peak radius | Activated peak radius |
| --- | ---: | ---: | ---: |
| 0° | 245.4 mm | 19.0 mm | 23.7 mm |
| 45° | 223.9 mm | 20.0 mm | 24.9 mm |
| 90° | 192.6 mm | 21.6 mm | 27.0 mm |

These lengths exclude both tendons and use zero forearm turn. The
[regression test](../tests/muscle.goose) independently integrates the
triangles of the 24-sided belly. It requires less than 0.5% volume change
relative to the same mesh at rest, including reverse motion, both sides of
the body and an activated 90° palm turn. The polygonal mesh encloses
slightly less than the circular profile used by the solver. This is an
artist-directed deformation for animation. It makes no prediction of
muscle force or joint motion.

See [regional fat maps](fat.md) to fit a common arm surface over the
muscle paths and vary thickness independently of effort.
