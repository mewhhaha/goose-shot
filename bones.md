# Bones, axes and moving landmarks

[Forearm axes](../examples/rig/bones.goose) is an original game-art arm
study in metres. The shoulder reference, humerus, ulna and radius use
separate visible profiles and capsule colliders. A small palm plate makes
the twist visible. The example bends the elbow, turns the palm, holds and
returns to extension.

```sh
./goose-shot examples/rig/bones.goose --at f44 --still build/bones.png --size 720x480 --spp 24
./goose-shot examples/rig/bones.goose --at f63 --set left=1 --set upper=0.36 --set lower=0.3 --still build/mirror.png
./goose-shot examples/rig/bones.goose --set axes=0 --export-animation build/bones.glb
```

With axes enabled, red shows the proximal-to-distal direction, green
shows the roll reference projected perpendicular to it, and blue shows
their cross product. The triads are offset from the bone surfaces to
keep them visible. Gold points mark named attachments.

## Pose an arm

```goose
import shot from "../src";

fn main() {
    var skeleton = rig::Skeleton {};
    var model = bone::Model {};
    let shape = arm::Shape { upper:0.31,forearm:0.26,left:true };
    let ids,err = arm::build(skeleton,model,shape);
    assert(err.len == 0);
    let insert = bone::find(model,"biceps.insertion");
    assert(arm::pose(skeleton,ids,1.57079633,0.65));
    let point,ok = bone::point(model,skeleton,insert);
    assert(ok);
    let hand = rig::place(skeleton,ids.palm);
    print("attachment distance to palm ",distance(hand.translation,point));

    var scene = Scene {};
    for &b in model.bones {
        assert(bone::draw(scene,skeleton,b,Material {}));
    }
    assert(bone::inspect(scene,skeleton,model));
}
```

`arm::build` replaces the joint and bone tables on success. A rejected
shape leaves the previous joints and landmarks intact. `origin` locates the
shoulder. `upper` and `forearm` are lengths and `width` scales the
cross sections and lateral spacing. The default arm extends along +X.
`left:true` mirrors X and reverses the angular signs needed to mirror
the gesture. Each local basis stays right handed.

`arm::pose` accepts elbow flexion and forearm turn in radians. A positive
bend raises either arm toward +Y. Turning the palm rotates the radius
about the line from its proximal head to the distal end of the ulna.
The radial head remains anchored, the ulna holds its pose and the wrist
centre follows the midpoint of the two distal landmarks. The shoulder
and upper-arm joint deltas remain available for other animation.

The preset names `shoulder`, `elbow`, `radial.head`, `wrist.radius` and
`wrist.ulna` for alignment checks. Both `biceps` and `triceps` have
`.origin`, `.guide` and `.insertion` landmarks. Keep a landmark index
while its model stays unchanged. After each pose evaluation, query
`bone::point` to get its current model-space position.

## Author another region

Add a `bone::Bone` with `bone::add(model,skeleton,description)`. Its
joint ID selects a [rig frame](rigging.md). Supply local proximal and distal
points, a nonparallel roll direction and a positive shaft radius.
`head` and `tail` are end-width multipliers. `aspect` scales the other
profile dimension. `bone::surface` appends a capped profile mesh in joint
coordinates. To use your own geometry, set the bone's `mesh` to an
existing mesh ID in the destination scene, also in joint coordinates.

`bone::attach` takes a `bone::Landmark` with a unique name, a bone index
and a joint-local position. Both builders return −1 on invalid input.
Names can occupy up to 96 bytes. `bone::frame` returns the posed landmarks
and axes. The simpler `bone::capsule` uses the line between the two
landmarks and the shaft radius. `bone::clearance` measures signed distance
to this capsule, which intentionally omits the decorative joint flares.

See [muscles and tendons](muscle.md) to connect those landmarks into a pair
of deforming paths with independently animated effort.
