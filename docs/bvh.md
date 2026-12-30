# Import a Biovision Hierarchy take

Load motion capture into a [skeleton](rigging.md) and an [action clip](actions.md)
without a mesh. [Mocap](../examples/rig/mocap.goose) plays the original
[three-frame take](../examples/rig/reach.bvh) beside a second skeleton with
shorter bones. Both characters keep the same root translation. The target
uses matching joint indices and rest axes so it can apply the same local
deltas directly.

```sh
./goose-shot examples/rig/mocap.goose --at f8 --still build/bones.png --size 720x480 --spp 24
./goose-shot examples/rig/mocap.goose --export-animation build/bones.glb
```

## Load and sample

```goose
import shot from "../src";

fn main() {
    var take = bvh::Take {};
    var actor = rig::Skeleton {};
    var motion = action::Clip {};
    let text = "HIERARCHY ROOT Hip { OFFSET 0 0 0 CHANNELS 1 Xposition }\nMOTION\nFrames: 2\nFrame Time: 0.5\n0\n100";
    let problem = bvh::parse(take,actor,motion,text,bvh::Space { scale:0.01 });
    assert(problem.message.len == 0);
    var pose = action::Pose {};
    assert(action::sample(pose,actor,motion,0.25).len == 0);
    assert(action::apply(actor,pose).len == 0);
    assert(actor.joints[0].world.translation == v(0.5,0,0));
}
```

Use `bvh::load(take,actor,motion,path,space)` for a file. Both functions
replace all three outputs together on success. A failure leaves the
previous take, skeleton and action intact. Inspect the returned `message`,
`line` and `column`. Source positions start at one and columns count bytes.
File and coordinate configuration errors have no source position.

`take.joints` lists the nodes in file order with parent indices, names,
converted rest offsets and declared channel order. An End Site becomes a
fixed tip joint with `end_site` set and no motion channels. Each normal
joint creates at most one action track. A joint without position channels
keeps its own rest offset. A joint without rotation channels keeps its own
rest orientation.

## Units and rotation order

- `Space.scale` multiplies rest offsets and all position channels,
  including the root. The default 1 preserves file units. The example uses
  0.01 to convert centimetres to metres. BVH has no universal length unit.
- The default basis preserves source axes. To change basis, optionally
  set `mirror_x` to reflect X, then provide a unit quaternion in `rotation`.
  For example, `spin(v(1,0,0),-1.57079633)` rotates positive Z to positive
  Y. The basis change applies to translations and conjugates the rotation
  at every level. The root's rest offset and its first sample stay distinct.
- Rotation channels are degrees about local axes. The importer composes
  transforms from left to right in their declared order. For
  `Zrotation Xrotation Yrotation` it multiplies `Rz × Rx × Ry`.
  A translation following a rotation uses the rotated axes.
- `take.frame_time` is in seconds. Frame zero starts at zero and the last
  sample is at `take.last_time = (frames - 1) × frame_time`. Action keys
  store single-precision seconds and hold outside that range. Between
  samples, translations interpolate linearly and rotations follow the
  shorter quaternion arc. Supply enough samples to resolve full turns.

The reader accepts one root, brace-delimited joints, offsets, up to six
unique position and rotation channels per joint, and one motion row per
frame. Names are single tokens up to 192 bytes. Limits are 65,536 joints,
a 256 MiB key budget, absolute converted coordinate components up to
10^28 and rotations up to 10^9 degrees. Excess and missing motion values,
invalid frame times and unknown channels return diagnostics.
