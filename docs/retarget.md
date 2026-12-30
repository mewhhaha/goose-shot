# Retarget motion and plant feet

[Foot contacts](../examples/rig/plant.goose) maps one walk to two robots
with different leg lengths and thigh proportions. The scene uses metres.
Every stance frame checks that the foot stays within one centimetre of
the authored anchor. The example uses rigid pieces so its final poses
can be baked as a transform animation.

```sh
./goose-shot examples/rig/plant.goose --lint
./goose-shot examples/rig/plant.goose --at f8 --still build/plant.png --size 640x480 --spp 24
./goose-shot examples/rig/plant.goose --export-animation build/plant.glb
```

## Map joints by name or path

Give each skeleton one name per joint, in ID order. A bare name must be
unique. A leading slash selects a path from the root, for example
`/Body/Left/Wrist`. Within one path component, escape a literal slash as
`~1` and a tilde as `~0`. Use `joint_path::write` to produce a path.
`joint_path::find` returns the ID, −1 for a missing joint or invalid name
table, and −2 for ambiguity. Same-name siblings need distinct labels.

```goose
import shot from "../src";

fn main() {
    var source = rig::Skeleton {};
    let shoulder = rig::joint(source,-1,float3_0);
    let elbow = rig::joint(source,shoulder,v(1,0,0));
    var target = rig::Skeleton {};
    let root = rig::joint(target,-1,float3_0);
    let helper = rig::joint(target,root,v(0.25,0,0));
    let hinge = rig::joint(target,helper,v(0.5,0,0),spin(v(1,0,0),1.57079633));
    var mapping = retarget::Mapping {};
    let rules = [retarget::Rule { "elbow","/root/helper/hinge" }];
    let result = retarget::build(mapping,source,["root","elbow"],
                                target,["root","helper","hinge"],rules);
    assert(result.message.len == 0);
    source.joints[elbow].delta.rotation = spin(v(0,0,1),1.04719755);
    rig::evaluate(source);
    assert(retarget::apply(target,source,mapping).len == 0);
    assert(target.joints[helper].delta == rig::Pose {});
    assert(target.joints[hinge].world.translation == v(0.75,0,0));
}
```

`build` processes explicit rules first. A rule is required by default.
Pass `false` as its third field to skip a missing joint. Ambiguous names
and duplicate assignments return a diagnostic. Check `rule` for the
zero-based rule index or `joint` for an automatic match failure. A failed
build preserves the previous mapping.

Remaining unique names pair automatically. Set `match_names:false` in
the final `retarget::Settings` argument to use only the explicit rules.
Build once per skeleton layout. Each frame, evaluate the source pose,
then call `apply`. The transfer measures each source joint's world rotation
relative to its world bind rotation. It applies that change to the target
joint's bind axes and computes its local rotation under its new parent.
Unmapped helpers stay in local bind. Non-root translations are ignored,
preserving the target's bone lengths.

For a root mapped to a root, `root_scale` multiplies the source's world
displacement from rest. The default 1 copies travel in scene units. Use 0
for an in-place action or a height ratio for a similar stride relative to
body size. Both rigs should use the same world axes.

## Fix a foot during stance

After each fresh transfer, call `retarget::plant(actor,contact,time,placement,0.01)`
for each foot. A contact contains the ankle joint, start and end seconds,
world-space anchor, world-space knee pole and optional release duration.
The optional `rig::Pose` placement locates the skeleton in the world and
defaults to identity. The solver uses the two links above the ankle,
preserves foot orientation and leaves the root alone. Supply a separate
hip joint for each leg. Avoid overlapping contacts on the same chain.

Intervals include the start and exclude the end. A positive release
begins at the end time with full weight, then fades smoothly to the
current unplanted pose. A result reports
`Inactive`, `Planted`, `Releasing`, `Unreachable` or `Invalid`. Check
`residual` for actual distance to the anchor and `solve_error` for the
distance before the intentional release blend. An unattainable anchor
clamps to the reachable span and reports its error.

The [tests](../tests/retarget.goose) measure maximum world-space foot
drift across both planted intervals at 120 Hz, with translated and rotated
placements. They also check a rotated elbow bind, an extra helper,
unreachable targets and ambiguous wrist names.
