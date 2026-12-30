# Mix joint actions

[Windup courier](../examples/rig/wave.goose) fades from idle into a walk.
The toy waves and nods while the hips and feet continue along the original
stride. The example uses rigid pieces so you can bake it directly to GLB.

```sh
./goose-shot examples/rig/wave.goose --at f30 --still build/wave.png --size 480x480 --spp 24
./goose-shot examples/rig/wave.goose --export-animation build/wave.glb
```

[Postmark](postmark.md) combines the arm mask with [torque limits](body.md),
six skinned surfaces, a moving prop, dialogue cues and planted feet on
two different body proportions. It includes a side-by-side film and a
Godot replay check.

## Author once, sample any frame

Load [BVH motion capture](bvh.md) directly or write tracks as shown below.

An `action::Clip` owns its keys. Each `action::add` call copies one track
for a joint ID in the [skeleton](rigging.md). Supply increasing nonnegative
times in seconds and bind-relative `rig::Pose` deltas. Keys outside the
sample interval hold their end poses. A key's ease controls its outgoing
segment. Rotations use the shorter spherical arc. The clip's `duration`
is the last key time across all tracks.

By default a track drives both translation and rotation. Use
`action::Channel.Translation` or `action::Channel.Rotation` for one
component. You can give the same joint separate tracks with different
key times. Duplicate channels are rejected.

```goose
import shot from "../src";

fn main() {
    var arm = rig::Skeleton {};
    let root = rig::joint(arm,-1,float3_0);
    let hand = rig::joint(arm,root,v(0,1,0));
    var walk = action::Clip {};
    var wave = action::Clip {};
    let start = Key<rig::Pose> { 0,rig::Pose {},Ease.Linear };
    let step = Key<rig::Pose> { 1,rig::Pose { translation:v(0,0,1) } };
    let turn = Key<rig::Pose> { 0.5,rig::Pose { rotation:spin(v(0,0,1),0.8) } };
    assert(action::add(walk,root,[start,step]).len == 0);
    assert(action::add(wave,hand,[start,turn],action::Channel.Rotation).len == 0);
    let upper: f32[2] = [0,1];
    var pose = action::Pose {};
    assert(action::sample(pose,arm,walk,0.75).len == 0);
    assert(action::overlay(pose,wave,0.25,1.0,upper).len == 0);
    assert(action::apply(arm,pose).len == 0);
    assert(rig::place(arm,hand).translation == v(0,1,0.75));
}
```

## Compose the pose

1. Start each evaluation with `action::sample(pose,skeleton,base,time)`.
   It reads the skeleton's joint count and replaces all local deltas.
   Missing channels start at rest. An empty clip gives a rest pose.
2. Use `action::crossfade(pose,walk,walk_time,weight)` to change the base
   action. Zero leaves the current pose untouched. At one you have the full
   walk. A missing destination channel fades back to rest.
3. For an upper-body action, call `action::overlay(pose,wave,wave_time,weight,mask)`.
   Missing channels preserve the underlying action. The optional mask
   supplies one value per joint. Layer and mask weights range from zero
   to one and multiply together.
4. To add recoil, use `action::additive(pose,kick,kick_time,reference_time,weight,mask)`.
   The reference is another time in the same clip. Translations add the
   difference in bind coordinates. Rotations apply the offset
   `inverse(reference) × sampled` after the current local rotation.
5. Call `action::apply(skeleton,pose)` to evaluate the hierarchy once.
   Attach rigid pieces with `rig::place` or call `rig::skin` on a rest mesh.
   For [mixed skinned and rigid scene exports](rigging.md#animate-weighted-surfaces-and-rigid-props),
   apply the action and joint constraints before calling `rig::attach`.
   To bake local samples, append each frame's `pose.deltas` in joint order.

Give each action its own local time, including any loop or start offsets.
Reusing a pose buffer avoids reallocating its arrays. Always start with
`sample` to make scrubbing independent of any previous pose. Check the
returned error strings before applying a mix.
