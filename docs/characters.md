# Edit a skinned glTF character

Use `character::load` when you need to change a joint pose, attach a prop,
sample the same skin repeatedly or animate several instances independently.
For a single baked pose or a full textured scene, use
[`load_scene_at`](interchange.md#skinned-meshes).

## Load once and pose two actors

This example first creates a tiny GLB with the [rig exporter](interchange.md).
For an existing character, begin at the model declaration.

```goose
import shot from "../src";

fn main() {
    var arm = rig::Skeleton {};
    let shoulder = rig::joint(arm,-1,float3_0);
    let joint = rig::joint(arm,shoulder,v(0.25,0,0));
    var plate = Mesh {};
    panel(plate);
    let weights = [rig::pair(shoulder,joint,1);4];
    let path = "build/arm.glb";
    assert(save_rig(path,plate,Material {},arm,weights,["Shoulder","Wrist"]).len == 0);

    var model = character::Model {};
    assert(character::load(model,path).message.len == 0);
    let wrist = character::find(model,"/Armature/Shoulder/Wrist");
    assert(wrist >= 0);
    var first = rig::Skeleton {};
    var second = rig::Skeleton {};
    character::instantiate(first,model);
    character::instantiate(second,model);
    first.joints[wrist].delta.rotation = spin(v(0,0,1),1.2);
    rig::evaluate(first);
    let tool = rig::place(first,wrist,at(v(0.2,0,0)));
    var live = Mesh {};
    assert(character::deform(live,model,first).message.len == 0);
    assert(second.joints[wrist].delta == rig::Pose {});
    rig::reset(first);
    assert(character::deform(live,model,first).message.len == 0);
    assert(live.positions == plate.positions);
}
```

The two actors own separate mutable joints. They share the original model,
its motion tracks and the bind geometry. Give each actor its own output
mesh, expression weights and any IK state. Pass `tool` to `instance` to
place a prop on the posed wrist. Call `rig::evaluate` after manual edits
and before reading world transforms.

## Select a skin and inspect the bind

`character::load(model,path,skin,node)` reads GLB or glTF. The default
skin index is 0. The optional fourth argument selects a particular glTF
mesh node in the default scene. Leave it at −1 to include all nodes using
that skin. A diagnostic with an empty message means success. On failure
the previous model is preserved. The optional `mesh`, `joint`, `vertex`
and `clip` fields identify zero-based source indices when available.
The diagnostic joint is a glTF node index.

- `model.nodes` and `model.joints` are ordered parent first. The hierarchy
  includes intervening transforms and all ancestors, including helpers
  outside the skin palette. Each node records its source index, local rest
  transform, scale folded into the rigid skeleton and palette slot, or
  −1 for a helper. The folded scale is always 1 in affine mode.
- `character::names(model)` returns joint labels in this order. A missing
  name becomes `node_N` using the source node index. `character::find`
  accepts a unique leaf or [escaped absolute path](retarget.md). It returns
  −1 for a missing joint and −2 for ambiguity. The returned name slices
  borrow the model's text until the next successful load.
- `model.palette` maps each original joint slot to an editable joint ID.
  `model.inverse_binds` holds the corresponding file matrices, defaulting
  to identity when omitted. Each entry in `model.bindings` indexes a
  contiguous span of `model.influences` with remapped joint IDs. All
  positive influences from up to four glTF sets survive import.
- `model.parts` has one record per selected mesh primitive with its source
  IDs, material factors and ranges. `character::bind_mesh(mesh,model,part)`
  copies its original vertices before morphs or skinning, including both
  UV sets when present. The part index defaults to 0. Texture images are
  outside this geometry and motion API.
- `character::bind_tangents(model,part)` borrows that part's signed
  tangent stream until the next successful load. It returns an empty
  slice for an invalid index or a part without authored tangents.

## Play and edit an animation

`model.clips` follows glTF animation order. Read a clip's name with
`character::label(model,model.clips[i].name)`. Its track range addresses
`model.tracks`. Each track stores the source node, property, interpolation,
start index and key count. The key data in `model.samples` includes the
original cubic tangents. Only channels relevant to the selected rig and
its expressions are retained.

Call `character::sample(actor,model,i,time)` with seconds, then make any
procedural edits and deform the mesh. Each seek resets local deltas to
the authored rest pose before evaluating STEP, LINEAR or CUBICSPLINE
tracks. If the clip animates morphs, make an actor-local array with
`var values: f32[>..] = [];` and `values.append(model.defaults);`.
Pass `values[..]` as the fifth argument to both `sample` and
`character::deform(live,model,actor,part,values[..])`. The latter uses
the model defaults when the array is omitted.

For [dialogue](dialogue.md), get the part's control names from
`character::target_names(model,part)`. Names come from
`mesh.extras.targetNames` with `target_N` fallbacks. The corresponding
weight slice starts at `model.parts[part].defaults` and contains
`model.parts[part].shapes.count` elements.

## Edit a rig with stretch

When a sleeve stretches along the forearm, or a muzzle flash shrinks
to zero, load the character with `character::load_affine`. It accepts
the same skin and mesh node arguments as `load`. It keeps each joint's
translation, rotation and scale separate. A turn under a stretched
parent can skew the child's axes. Multiply the full joint matrices to
keep that shape and the position of anything in the hand.

Here a child joint stretches a panel sideways. With your own animated file,
use its path and begin at the declaration of `live`.

```goose
import shot from "../src";

fn main() {
    var arm = rig::Skeleton {};
    let shoulder = rig::joint(arm,-1,float3_0);
    let joint = rig::joint(arm,shoulder,float3_0);
    var plate = Mesh {};
    panel(plate);
    let binding = [rig::pair(shoulder,joint,1);4];
    let path = "build/stretch.glb";
    var keys = [rig::Pose {};4];
    keys[3].translation = v(0,0.2,0);
    let times: f32[2] = [0,1];
    let saved = save_rig(path,plate,Material {},arm,binding,["Shoulder","Wrist"],times,keys);
    assert(saved.len == 0);

    var live = Mesh {};
    var model = character::Model {};
    assert(character::load_affine(model,path).message.len == 0);
    var actor = rig::Skeleton {};
    character::instantiate(actor,model);
    var scales = character::rest_scales(model);
    var weights: f32[>..] = [];
    weights.append(model.defaults);
    var tangents: float4[>..] = [];
    tangents.resize(character::bind_tangents(model,0).len,float4_0);
    assert(character::sample(actor,model,0,0,weights[..],scales[..]).message.len == 0);
    let wrist = character::find(model,"Wrist");
    scales[wrist] = v(2,1,1);
    let result = character::deform(live,model,actor,0,weights[..],scales[..],tangents[..]);
    assert(result.message.len == 0);
    assert(live.positions[0].x == plate.positions[0].x*2);
}
```

Keep one scale vector per joint on each actor. A seek restores unkeyed
scales from the model. After sampling, edit `scales[id]` or the joint's
local `delta` in file units. The array is required even if every scale is
currently 1. For a character without clips, use the rest scales directly.

For scaled attachments, declare `var world: float4x4[>..] = [];` and call
`character::world_matrices(world,model,actor,scales[..])`. Check the
diagnostic before using `xyz(world[id][3])` as the joint position.
This includes the scale of every parent. The skeleton's rigid `world`
poses, `rig::place` and rigid IK omit that stretch.

## Skinning choices and limits

`character::deform` applies position, normal, tangent and UV morph changes before
glTF matrix blending. It uses the original inverse binds and all influences,
including the fifth through sixteenth. Missing normals are generated from
the final faces. The [fixture](../tests/character.goose) compares the result
against single-pose imports at keys and between keys.

When a normal map depends on the authored tangent frame, pass a writable
`float4` slice as the last argument to `deform`. Use `[]` for scales on
a rigid actor. A nonempty destination must match the part's bind tangent
count. Omitting it skips tangent evaluation. On failure both outputs stay
unchanged. Morphs change XYZ before the joint blend. A reflected blend
also reverses W. Deriving tangents from UVs can change both the direction
and the sign, even for [identical UVs](../tests/fixtures/editable_frames.goose).

For a native dual-quaternion binding, use
`character::native(weights,model,part)` with a `rig::Weights[>..]` output.
A fifth positive influence or a bind requiring matrix deformation returns
a diagnostic naming the incompatible source mesh, joint and vertex. The
previous weights stay intact. Dual-quaternion and glTF matrix blends can
give different results at a twisting joint.

The default `load` path supports rigid joints and static positive uniform
scale. It folds scales into local distances for posing. Place props in
the resulting scene units. The affine path supports signed, nonuniform,
zero and animated scale with matrix skinning. It cannot convert to
`character::native`. Both paths require each authored local matrix to
decompose into translation, rotation and scale. A local matrix with shear
or a singular matrix needs the [scene importer](interchange.md#skinned-meshes).
