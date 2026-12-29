# Rigging and deformation

[Kinetic](../examples/kinetic.goose) is a three-second loop. An articulated
arm follows a moving point over a brass dial. Its enamel links attach to
rigid joints. A flexible cable blends between them, with a shape target
adding slack as the arm retracts.

```sh
./goose-shot kinetic --lint
./goose-shot kinetic --at f27 --still build/kinetic.png --size 640x360 --spp 24
./goose-shot kinetic --at f68 --set travel=0.55 --set glow=1.5 --export build/arm.glb
```

The example rebuilds the same rest pose for each sample of `f.time`. You
can jump to any frame, render frames out of order or sample motion blur.
Export captures the geometry in the selected pose. The animated skeleton
and shape controls live in the Goose source.

## Pose a chain

Importing `shot` includes the `rig` namespace. Add each parent before its
children. A parent of `-1` starts a root. Each call to `joint` takes a local
rest offset and an optional local rest rotation. It returns an integer ID.

```goose
import shot from "../src";

fn fingertip(t: f32) -> Transform {
    var arm = rig::Skeleton {};
    let shoulder = rig::joint(arm, -1, v(0,0.5,0));
    let elbow = rig::joint(arm, shoulder, v(1,0,0));
    let wrist = rig::joint(arm, elbow, v(1,0,0));
    let target = v(1.3, 0.8 + 0.3*trig::sin(t), 0.25);
    let reached = rig::reach(arm, wrist, target, v(0,3,0));
    assert(reached);
    rig::orient(arm, wrist, floatq_identity);
    return rig::place(arm, wrist, at(v(0,-0.1,0)));
}
```

- **Animate** by writing `arm.joints[id].delta`, then calling
  `rig::evaluate(arm)` once after all edits. Each joint's world pose is
  `parent × bind × delta`. A delta translation follows the joint's rest
  axes. Keep parents and bind poses fixed so the cached inverse binds
  stay correct. `rig::reset(arm)` clears the deltas.
- **Reach** with a tip ID, target point and elbow pole point, all in the
  skeleton's coordinate system. The solver evaluates pending edits and
  rotates the tip's grandparent and parent. It preserves link lengths.
  An unreachable goal clamps to the nearest attainable distance and
  returns `false`. A missing or zero-length link also returns `false`.
  Keep the pole off the target axis for a predictable bend. The solver
  has no joint limits or collision constraints.
- **Orient** a joint to an absolute rotation after evaluation or a reach.
  The change propagates immediately to its children.
- **Place** a rigid mesh with `instance(s, mesh_id, rig::place(arm, id), material)`.
  The optional third argument to `place` is a local `Transform`. Scale
  applies to that instance. Joint transforms are rigid.

For a keyed local pose, sample a time-ordered array of `Key<rig::Pose>`.
Each outgoing segment takes the first key's easing curve. Rotation follows
the shorter spherical arc. Translation interpolates linearly after easing.
Outside the track's time interval the end poses hold.

```goose
let turn = rig::Pose { rotation: spin(v(0,1,0), 0.7) };
let keys = [Key<rig::Pose> { time: 0, value: rig::Pose {} },
            Key<rig::Pose> { time: 1, value: turn }];
arm.joints[shoulder].delta = rig::sample(f.time, keys);
rig::evaluate(arm);
```

## Deform a mesh

Build the rest mesh in the same model space as the skeleton. Give every
vertex a `rig::Weights` with up to four `rig::Influence { joint, weight }`
entries. Weights must be finite and nonnegative. They can sum to any
positive value. An empty or all-zero entry leaves that vertex in place
after any shape changes.

```goose
var weights: rig::Weights[>..] = [];
for p in rest.positions {
    let t = ease(ramp(p.x, 0.8, 1.2), Ease.Smooth);
    weights.push(rig::pair(shoulder, elbow, t));
}
var live = Mesh {};
rig::skin(live, rest, arm, weights);
instance(s, add_mesh(s, live), Transform {}, material);
```

`pair(a,b,t)` clamps the weight of `b` to 0 through 1 and assigns the
remainder to `a`. Dual-quaternion skinning blends rotations and translations
without collapsing a twisting cross section. It rotates normals, preserves
UVs and faces, and replaces the destination mesh. Use separate rest and
destination meshes so the next sample starts in the same pose.

## Add a shape target

A `rig::Delta` holds a vertex index, position offset and optional normal
offset. Write a sparse list directly, or capture one from a sculpted mesh
with identical vertex order, normal count and face indices. A topology
mismatch clears the list and returns `false`.

```goose
var changes: rig::Delta[>..] = [];
let matched = rig::capture(rest, sculpt, changes);
assert(matched);
let targets = [rig::Morph { changes[..], 0.65 }];
rig::skin(live, rest, arm, weights, targets);
```

Targets add together in rest space before skinning. Negative weights
are allowed. Normals are normalized after blending. Supply normal deltas
where bending changes the surface direction. Keep the delta arrays alive
while using their slices. For a shape animation without a skeleton, use
`rig::morph(live, rest, targets)`.
