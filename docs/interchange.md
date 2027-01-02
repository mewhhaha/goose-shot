# Model interchange

Choose a file format by its extension. Each function returns an empty byte
slice on success or an error message on failure. Loads replace the destination
only after successful parsing. Saves use atomic file replacement.

For browser or Node tooling, see the [portable GLB writer](portable-glb.md).
Use [material variants](variants.md) for named finishes on shared meshes.
For project-specific formats, [register a Goose reader](readers.md).
Use [asset budgets](budgets.md) to check geometry, materials and texture
memory against a target profile before an export replaces the last build.

A standalone program under `examples/` can convert a file like this.

```goose
import interchange from "../src";

fn main() {
    var scene = Scene {};
    let read = load_scene(scene, "model.glb");
    if read != "" { print(read); return; }
    print(scene.instances.len, " instances");
    let written = save_scene(scene, "model.obj");
    if written != "" { print(written); }
}
```

| Function | What it does |
| --- | --- |
| `load_scene(scene, path)` | Replace geometry, materials, model textures and object placements. Keep the existing camera, lighting, environment map and exposure. |
| `load_scene_at(scene, path, clip, time)` | Sample glTF or GLB transforms, [material factors](material_keys.md), morph weights and skinned meshes at a given time in seconds. |
| `save_scene(scene, path)` | Write the current modeled objects and their placements. |
| `save_animation(scene, path, times, poses, name = "", materials = MaterialKeys {})` | [Write sampled transforms](#export-a-transform-animation) and optional [material keys](material_keys.md) as one named or unnamed GLB or glTF clip. |
| `load_mesh(mesh, path)` | Flatten the selected scene into one indexed mesh in world coordinates. |
| `extract_mesh(mesh, scene, item)` | [Copy one part](modeling.md#extract-and-combine-parts) in world space, or pass `item.mesh` for local coordinates. |
| `save_mesh(mesh, path)` | Write a mesh at the origin with a default material. |

Geometry uses right-handed coordinates, Y up. Vertex indices are zero-based in
Goose. Each position has one normal and one UV, with V increasing downward.
Missing UVs become zero. A glTF primitive without `NORMAL` uses flat
triangle normals. OBJ fills missing normals according to its smoothing groups.
Baking applies the inverse transpose to normals and reverses the
winding of reflected objects.

## Frame an imported model

Add `--fit` to `--input` when a model appears offscreen or at the wrong
scale. The camera moves to frame all the imported instances, including any
floors or backdrops. Only vertices referenced by faces affect the fit
and the bounds reported by `--scout` and `--qa`. Unused points in a shared
glTF accessor stay in the model. The film keeps its viewing direction,
roll, vertical field of view, aperture and near plane. Focus moves halfway
between the nearest and farthest referenced vertices. The model stays in
its original coordinates, so lighting and model exports stay unchanged.

```sh
./goose-shot orbit --input model.glb --fit --size 641x361 --still build/model.png
./goose-shot orbit --input model.glb --fit --size 641x361 --pick 320,180
./goose-shot orbit --input model.glb --fit --size 641x361 --at f0 --qa --qa-strict
```

The fit reserves about 6% along each edge. With a positive
[`--ortho` span](films.md#fixed-scale-isometric-tiles), fitting replaces that
span with the one needed for the current model and output aspect ratio. A shallow subject near the
camera's clipping limit or a wide lens aperture can leave more space.
Use `--aperture 0` for a pinhole preview. If a correctly framed model is
dark, inspect it with `--pass normal` or add an environment map and use
`--bounces 2`. The film's lights may be far from the imported geometry.

Reordering instances keeps the fitted camera fixed when the visible
surfaces, their vertex order and default material slots are unchanged.
A static export can move an unbound skin to a separate root. Its new
position in the scene traversal should not move the camera. This does
not fix surfaces competing at exactly the same depth or preserve object
numbers across a reorder.

Run `python3 bench/check_fit.py` to fit the same Kinetic lamp at frame 18
before and after reversing its 70 roots. Both views omit the studio cove
and use the film's lights, 24 samples per pixel and two bounces.

| Original order | Reversed roots |
| --- | --- |
| ![Lamp at frame 18](gallery/fit-original.png) | ![Same lamp with reversed roots](gallery/fit-reversed.png) |

With `--clip`, the camera fits the current pose after animation, morphing
and skinning. The fit runs again for each frame and shutter sample. It
can follow a moving subject or change the apparent scale as the pose
changes. Omit `--fit` to retain the authored camera motion and check the
original framing. `--scout`, `--pick` and `--qa` use the fitted view.
Run `--qa` separately from picking, rendering and shutter sampling.
`--qa-object` selects which object to inspect while the camera still
frames the entire model.

In Goose, import `shot` and call `fit_camera(scene, width, height)` after
building the pose. Use the render dimensions. The function validates the
scene and returns an empty string on success. A failure leaves the camera
unchanged.

## glTF 2.0

`.glb` stores a binary chunk. `.gltf` writes one self-contained JSON document
with an embedded base64 buffer. The reader also supports local relative buffer
and image URIs, including percent-encoded filenames. Keep referenced files
inside the model directory. Absolute paths, parent traversal and network URLs
are rejected.

- Import indexed or non-indexed triangles, strips and fans. Accessors may be
  interleaved or sparse. An accessor without a buffer view starts at zero.
  With no sparse overrides it reuses a single zero row, subject to the same
  512 MiB expanded size limit. Omit `byteOffset` as well. See the [paired
  fixture](../tests/asset_zero.goose) and its [normal pass](implicit-zero.png).
  Positions and normals use float32, UVs can also use
  normalized unsigned bytes or shorts. Index widths of 8, 16 and 32 bits work.
- Scene imports keep float32 `TANGENT` vectors and bitangent signs when
  `NORMAL` is present. Different primitives may share geometry while using
  separate tangent frames. A tangent without a normal is ignored as required
  by [glTF](https://registry.khronos.org/glTF/specs/2.0/glTF-2.0.html#meshes).
  Stored frames add 16 bytes per vertex per stream with a 512 MiB import limit.
  Keep the `Scene` to retain these bindings. A plain `Mesh` carries only
  geometry, colours and UVs.
- For flat shading, the importer computes normals from the final triangles
  after morphing and skinning. Corners that need different normals get
  separate vertices with matching positions and UVs. These splits can
  change vertex counts and indices between poses. They add at most 512 MiB
  of vertex data per import. Supply `NORMAL` to preserve smooth shading.
- Static float32 normals keep their components on glTF import and export
  when each lies in [-1, 1] and their squared lengths differ from one by
  less than a millionth. Leaf rotations use a tighter squared-length bound
  of less than four float32 epsilons. Rotations with just one contributing
  component are normalized exactly. Repeated normalization can otherwise
  shift a reflection by a pixel. Hierarchy composition uses unit rotations.
  Parent rotations are written at double precision to avoid accumulating
  scale in readers that directly compose the serialized components.
  The largest component is solved from the other three so rounding back
  to float32 gives a stable rotation on subsequent exports.
  Morph normal deltas follow the same rescaling as their base normal.
- The default scene supplies the hierarchy. Mesh primitives become individual
  instances. Repeated geometry shares storage across material variants.
  Composed transforms with shear are baked. Instances need invertible transforms.
- Export writes interleaved attributes and chooses 16- or 32-bit indices.
  Base color, metallic, roughness, emission, IOR, transmission and clearcoat
  factors round-trip. Keep base colors and unit factors in the range [0, 1],
  emission and specular tint nonnegative and IOR at least 1.
- The importer supports `KHR_materials_ior`, `KHR_materials_emissive_strength`,
  [`KHR_materials_anisotropy` and `KHR_materials_sheen`](fibers.md),
  [`KHR_materials_specular`](textures.md#dielectric-reflection),
  [`KHR_materials_volume`](frost.md#absorption-through-glass),
  `KHR_materials_unlit`, `KHR_materials_variants`, `KHR_texture_transform` and the factors and [scalar maps](#material-textures) of
  `KHR_materials_transmission` and `KHR_materials_clearcoat`. Other required
  extensions produce an error.
- [Vertex colors](vertex_colors.md) round-trip as linear `COLOR_0` RGBA.
- Perspective and orthographic [camera nodes and punctual lights](cutscene.md)
  round-trip with the active hierarchy. Use `--input-camera 0` or
  `--input-lights` to render with them. Film exposure, environment maps and
  grading remain local. Export uncompressed meshes before importing assets
  with compressed geometry.

### Named nodes and sockets

A flat scene still exports one root per instance. Use `add_node` when a
mesh needs a parent, a local pivot or a named attachment point. Add the
parent first. Pass -1 for a root or a node with no instance. For example,
after adding a door mesh as instance zero, attach its center half a metre
from its hinge and place a spawn marker in the same room.

```goose
import shot from "../src";

fn main() {
    var scene = Scene {};
    var panel = Mesh {};
    box(panel,v(1,2,0.2));
    instance(scene,add_mesh(scene,panel),Transform {},Material {});
    let room = add_node(scene,-1,at(v(3,0,2)),"Room");
    let pivot = add_node(scene,room,at(v(1,0,0)),"Hinge");
    add_node(scene,pivot,at(v(0.5,0,0)),"Door",0);
    add_node(scene,room,at(v(0,0,2)),"PlayerSpawn",-1,"{\"team\":1}");
    scene.nodes[pivot].local.rotation = spin(v(0,1,0),1.57);
    assert(evaluate_nodes(scene) == "");
}
```

`evaluate_nodes` updates flat world transforms from local poses. A film calls
it automatically after drawing an authored scene. The glTF writer uses
the local poses directly. An instance may belong to one node. Unbound
instances export as additional roots. OBJ only sees the evaluated meshes.

After loading, use `find_node(scene,"PlayerSpawn",room)` with a freshly
looked up parent. Indices may change during import. Omit the parent to
search the whole tree. A missing or ambiguous name returns -1.
`node_name` and `node_extras` read the name and opaque JSON of a node.
The importer visits the active scene breadth first. A multi-primitive
mesh gets one identity child per primitive. Fully hidden branches are
omitted. A sampled skin in world space may export separately from its
original node. Static composed shear keeps its local hierarchy on export,
but editing a pose that needs shear baking requires reimporting it.

On a static glTF or GLB export, Goose Shot puts the primitives back
on their owner in source order. This avoids moving the mesh behind
single-primitive siblings in a breadth-first reload and decomposing a
rotated pivot a second time. Repeated groups share a mesh when their
ordered geometry, materials, variant mappings and tangent streams agree.
Named children and sockets stay attached to their original owner.

The writer keeps the individual nodes if you transform a generated
child, give it a name, extras, a light or a camera, or attach a socket
to it. Owners carrying cameras, lights or physics bodies also retain
separate mesh children so engines can instantiate each role.
Animation, rig, morph and engine binding exports keep explicit
node indices too. Flat, anonymous mesh-only scenes and files with no
scene or node table retain the flat loading path. Check an imported assembly
by comparing its fitted view before and after a static round trip.

### Sample a transform animation

Use `--input` with `--clip` to sample an animation. By default, the film
keeps its camera and lights. Clip zero is the first animation. If the
flag is omitted the film uses the default pose. Both rendering and
inspection use the current film time. Motion blur samples the animation
at each shutter time. The CLI keeps the model document, base geometry and
images in memory for the run, then evaluates a new pose for each sample.
Start a new command to pick up file changes.

```sh
./goose-shot orbit --input model.glb --clip 0 --at f24 --still build/pose.png
./goose-shot orbit --input model.glb --clip 0 --at f36 --export build/pose.obj
```

Orbit runs at 24 fps, so these commands sample one second and 1.5 seconds.
Use a film with enough frames to cover the part of the animation you want.

In a film's `draw(s: Scene&, f: Frame)`, call
`load_scene_at(s, "machine.glb", 0, f.time)` before adding any other geometry.
Check the returned error as you would for `load_scene`. The clip index starts
at zero in the file's `animations` array. Use a finite time in seconds. Each
channel holds its first and last values outside its own time range. To play
at half speed, pass `f.time * 0.5`.

The importer samples local translation, rotation, scale and morph weights
before composing parent and child transforms. Unkeyed properties keep their
authored values.
It supports `STEP`, `LINEAR` (shortest-arc quaternion interpolation for rotations)
and `CUBICSPLINE` (Hermite interpolation with tangents per second). Use tightly
packed animation data with float32 timestamps and values. Rotation and morph
weight keys can also use normalized signed or unsigned bytes and shorts.

A node scale of `[0, 0, 0]` hides its ordinary meshes and those of its
descendants. This applies to both the authored scale and the sampled value.
A clip that keys only translation or rotation keeps an initially hidden
node hidden. Skinned meshes still follow their joints.

Hidden meshes take no instance slots, so later object IDs can shift when a
node appears or disappears. Keep at least one mesh instance visible at every
sample, including during shutter exposures. Other singular transforms and
transform channels targeting matrix nodes are unsupported.

Each library call to `load_scene_at` rereads the file and produces a
static pose. You can seek in any order. `save_scene` writes that pose without
the animation tracks. `load_scene` and `load_mesh` always use the authored
node transforms and ignore animation.

### Export a transform animation

For footsteps and hit windows, export a [gameplay event companion](events.md)
using the same starting frame, last frame and playback rate.

Capture the moving objects in a film with `--export-animation`. The output is
one GLB or an embedded glTF file containing the meshes, materials and one
animation. Try [Cascade](../examples/cascade.goose) to see a rigid body
simulation become keyframes. Its 11 dominoes and their brass inlays each
move as an instance. You can also [download the clip](gallery/cascade.glb).

```sh
./goose-shot cascade --export-animation build/dominoes.glb
./goose-shot cascade --input build/dominoes.glb --clip 0 --at f40 --still build/dominoes.png
./goose-shot orbit --range 6:10 --export-animation build/five-frames.gltf
./goose-shot orbit --at f10,f15,f21 --export-animation build/three-keys.glb
./goose-shot orbit --at f10,f15,f21 --animation-substeps 4 --export-animation build/nine-keys.glb
```

By default the exporter samples every frame once at the nominal
time. The first selected frame sets the default pose and time zero. Gaps
are preserved. Orbit runs at 24 fps, so the three keys above land at 0,
5/24 and 11/24 seconds. Playback holds the last key. For a fast spin,
sample often enough that adjacent rotations differ by less than 180°.

If a planted paw slides between keys, start with `--animation-substeps 2`
and check the midpoints in the target engine. Try 4 for sharper changes.
For consecutive frames at 60 fps these settings sample at 120 and 240 Hz.
Each interval between selected keys gets the same number of subdivisions
even with uneven `--at` gaps. For K selected frames and N subdivisions
(1–64, default 1), the clip has `(K-1)*N+1` keys. The nine-key Orbit clip
above retains all three original times and the same duration.

The film runs again at each new `Frame.time` in seconds. Use that clock
for continuous motion. `Frame.number` stays at the preceding whole frame,
so a lookup by frame number alone still moves in steps. Joints, rigid nodes
and selected material tracks share the same sample times. The larger clip
counts toward the same memory limit. Reduce N if adjacent times round
to the same float.

If the engine bakes imported tracks at a fixed rate, use the film's fps
times N. For example, Godot 4.7.2 at 24 Hz misses the fractional times
in the nine-key Orbit clip. Calling `GLTFDocument.generate_scene` with
`bake_fps` set to 96 samples the clip 45 times, including all nine source
poses. For a 60 fps run with four subdivisions use 240 Hz.

Only changing translation, rotation and scale components get channels.
Each channel uses glTF `LINEAR` interpolation. Rotations use normalized
quaternions with consecutive signs chosen for the short arc. Changing
the sign of a scale axis would collapse it through zero and is rejected.

Use [`--animate-material`](material_keys.md) for emission or base color,
even with static nodes. Keep all other material properties, textures,
geometry, bindings and instance order constant. Film cameras and lights
are opt-in. Use [`--export-camera`](cutscene.md) for a camera move alone
and `--export-lights` for moving punctual sources. Grading stays in the film.
Use [`rig::attach`](rigging.md#animate-weighted-surfaces-and-rigid-props)
to animate weighted surfaces alongside rigid props. Each surface keeps
its rest geometry and weights while the joint poses change. A stationary
selection or any other mesh edits produce an error and leave the
destination untouched. Use `--export` for one deformed pose or a [movie](films.md#choose-an-output)
for the lit shot. For imported animation, combine `--input` and `--clip`
with `--export-animation` to resample local node transforms at the
selected times. Parent links, names and extras must stay constant.

The CLI keeps the first scene, the current scene and up to 512 MiB of
transform and material samples. To write keys directly in Goose, pass increasing
`f32` seconds starting at zero and a flat array of transforms. Store
one local transform per explicit node followed by one transform per
unbound instance in scene order for each time. Use `append_pose(poses,scene)`
from a film to collect a row. The first row must match the scene. The following program moves a sphere one unit
over half a second and checks its position midway.

```goose
import shot from "../src";

fn main() {
    var scene = Scene {};
    var ball = Mesh {};
    sphere(ball, 0.3, 2);
    instance(scene, add_mesh(scene, ball), Transform {}, Material {});
    let times: f32[2] = [0, 0.5];
    let poses = [Transform {}, at(v(1,0,0))];
    assert(save_animation(scene, "move.glb", times, poses) == "");
    assert(load_scene_at(scene, "move.glb", 0, 0.25) == "");
    assert(scene.instances[0].transform.translation == v(0.5,0,0));
}
```

### Morph targets

`load_scene` and `load_mesh` apply the mesh's default `weights`, or zeros if
omitted. A node's weights override the mesh defaults. With `load_scene_at`
or `--clip`, an animated `weights` channel overrides both for that node. Weights
can be negative or greater than one. The importer adds each weighted delta
to the base geometry before applying node transforms. This lets two instances
of one mesh take different shapes. Instances of the same primitive with equal
weights share their local geometry.

The importer supports position, normal and tangent XYZ deltas, and UV
deltas on both texture coordinate sets. After blending, it normalizes
the normal and projects the tangent onto its plane. Tangent W stays
fixed through the morph. Skinning then transforms tangents by the blended
linear matrix, with a sign flip on reflection. If the base mesh has no
normals, they are generated from the deformed triangles.
`save_scene` and `--export` bake the current shape into a static mesh.

Primitives with targets in the same mesh need matching target counts.
Primitives without targets keep their original shape. Each mesh can have
up to 256 targets. One import allows up to 65,536 distinct morphed primitive
shapes, 512 MiB of morphed vertex and triangle data and 134,217,728 pairs
of vertices and targets.

### Export editable shapes

`save_morphs` writes named targets on one shared mesh in a scene. Each
`MorphTarget` carries a name, sparse `rig::Delta` entries indexed from
zero within that mesh and a default weight. Positions and normals are
additive deltas in unskinned local coordinates. The writer normalizes the
base normal and scales its deltas by the same factor. A nonzero normal
delta needs a nonzero, normalizable base normal. Vertices not listed get
zero deltas. Mesh weights apply unless replaced by a complete
`MorphOverride` on a node. A `weights` curve replaces both during
playback. Weights can be negative.

For a normal-mapped surface, pass `true` after the clip name in
`save_morphs` to export tangent deltas. The writer derives the tangent
at full weight from each posed triangle and its UVs, including affected
neighbors outside the sparse change list. All placements of the mesh
must use generated tangents on the same UV set. Automatic deltas cannot
use an independently authored base frame. A changed handedness
fails export because glTF morphs can change only XYZ. Each tangent
target adds 12 bytes per vertex. Engines interpolate those deltas
between poses, which approximates recomputing the frame at every weight.
See [Pinna](pinna.md) for an example.

On a skewed UV chart, independently averaging both texture directions
can reverse a bitangent at the shared centre. Generated tangents use
the sign of the individual triangles when they agree. Split mirrored
seams first. If opposite signs meet on the same vertex, a single VEC4
cannot represent both sides. A morph that flips a triangle relative to
its normals can still change handedness and prevent export.

The four triangles in `tests/asset_tangents.goose` have positive UV
determinants. These are the same `build/tangent-skew.glb` fixture in
Three r187 with the same normal map and lighting. Only the centre
vertex's sign differs.

| Averaged sign | Consistent chart sign |
| --- | --- |
| ![Dark wedge near the shared vertex](gallery/tangent-skew-before.png) | ![Consistent normal lighting](gallery/tangent-skew-after.png) |

```goose
import shot from "../src";

fn main() {
    var s = Scene {};
    var panel = Mesh {};
    box(panel,v(1,1,0.2));
    let mesh = add_mesh(s,panel);
    let slot = add_material(s,Material {});
    for i in 2 { instance(s,mesh,at(v(2*i,0,0)),slot); }
    let dent = [rig::Delta { 0,v(0,0,-0.05) }];
    let targets = [MorphTarget { "Dent",dent[..],0.1 }];
    let raised: f32[1] = [-0.5];
    let other = [MorphOverride { 1,raised[..] }];
    let times: f32[2] = [0,1];
    let weights: f32[2] = [0,1];
    let track = CurveTrack { 0,"weights",times[..],weights[..] };
    let err, index = save_morphs(s,"dents.glb",mesh,targets,other,[track]);
    assert(err == "" && index == -1);
}
```

Keep one scalar per target for each key, in target order, then advance
to the next time. The same layout applies to cubic tangents. Mixed
transform and weight channels can use independent schedules. Names use
the common glTF `mesh.extras.targetNames` convention. The second return
value identifies the offending target, override or channel, or -1 for a
file or scene error. Up to 256 targets and 512 MiB of expanded float32
deltas are supported.

For frame samples, `capture_morph(base,sample,base_ids,mesh,frame,changes,error)`
requires the original zero-based IDs carried along with the vertices,
matching UVs and identical triangle indices. Keep these IDs with the
source data through edits. Rebuilding an identity sequence after a
reorder defeats this check. On failure it reports the mesh and frame and
keeps the previous deltas. Pass targets as the final argument to
`save_rig` to apply their defaults before skinning. See the
[combined test](../tests/morph_export.goose) for a moving joint and
a shape with both position and normal deltas.

![A corner moves at 0, 0.5 and 1 second beside a fixed second instance](morph-lanes.png)

The [fixed camera](../bench/morph-lanes.goose) shows the last of 256
weights moving the left corner. The second instance overrides weight
129 and stays put. After `./goose-shot test`, reproduce the three frames with

```sh
./goose-shot bench/morph-lanes.goose --input build/long-morph.glb --clip 0 \
  --at f0,f12,f24 --size 300x160 --columns 3 --atlas build/morph-lanes.png --spp 8
```

### Independent keyframe tracks

`save_tracks` writes exactly the keys and interpolation you supply. Each
channel targets one local property of one node. Its time array contains
finite, nonnegative, strictly increasing seconds. The following switch
holds X at zero until 0.5 seconds, then snaps to one.

```goose
import shot from "../src";

fn main() {
    var s = Scene {};
    var m = Mesh {};
    box(m,v(0.5,0.5,0.5));
    instance(s,add_mesh(s,m),Transform {},Material {});
    let times: f32[3] = [0,0.5,1];
    let values: f32[9] = [0,0,0, 1,0,0, 1,0,0];
    let snap = CurveTrack { 0,"translation",times[..],values[..],Interpolation.Step };
    let err, channel = save_tracks(s,"switch.glb","Trigger",[snap]);
    assert(err == "" && channel == -1);
}
```

Use XYZ for `translation` or `scale` and unit XYZW quaternions for
`rotation`. Flatten the components in key order. All arrays must stay
alive through the write. A failure identifies the zero-based channel
or returns -1 for a file or scene error.

| Mode | Rule |
| --- | --- |
| `Interpolation.Step` | Hold until the next key. The new value takes effect at that exact time. |
| `Interpolation.Linear` | Linear between values, spherical interpolation for rotation. |
| `Interpolation.CubicSpline` | At least two keys. Supply `incoming` and `outgoing` arrays matching the values, in units per second, including both endpoints. |

Cubic tangents are derivatives of the components. The writer preserves
quaternion signs and tangent magnitudes. Interpolated rotations are
normalized by the player. A channel can have only one interpolation mode.
For mixed easing, use explicit cubic slopes for smooth sections where
representable or sample the source into a linear track. The latter is
an approximation between samples and cannot represent a true jump.
Keep switches on separate step channels. The [fixture](../tests/curve_tracks.goose)
combines a switch, a sliding door and a rotation on three schedules.

### Named actions and root motion

A clip can be selected by exact name or by zero-based index. Use
`--clip Walk`, `--clip 1` or `--clip-name 1` for the literal name "1".
Missing and ambiguous names report the numbered choices. From Goose,
`load_action(scene,path,name,time,choices)` also fills a growable byte
array with the available clips. It preserves the scene on failure.

The following program writes a rigid prop with three named actions.
They share a mesh, scene and sampled timeline. Both Walk and InPlace
use the same source keys.

```goose
import shot from "../src";

fn main() {
    var s = Scene {};
    var prop = Mesh {};
    box(prop,v(0.5,1,0.5));
    instance(s,add_mesh(s,prop),Transform {},Material {});
    let root = add_node(s,-1,Transform {},"Walker",0);
    let still = Transform {};
    let poses = [still,still,still,at(v(0.4,0,0)),at(v(1,0,0))];
    let actions = [ActionRange { "Idle",0,2,root,true },
                   ActionRange { "Walk",2,4,root,true },
                   ActionRange { "InPlace",2,4,root,true,true }];
    assert(save_actions(s,"actions.glb",[0.0,0.5,1.0,1.5,2.0],poses,actions) == "");
}
```

`ActionRange` takes a unique name, first and last **inclusive sample
indices**, root node index, loop intent and a translation extraction flag.
For a [rig](#export-an-editable-rig), pass ranges as the last argument
to `save_rig` and use root joint indices. Both writers use per-action
time starting at zero. Duration is the difference of the endpoint times.
No extra frame is added at the seam. For looping, match endpoint poses
except for intentional root travel. Repeated playback should count the
last key once, carry forward its displacement and restart at time zero.

Each glTF animation has `extras.goose_motion` with `version` 1, `root`
(glTF node index), `loop`, `mode` and a three-component `displacement`
in scene units. In `baked` mode the root keeps its local movement.
In `extracted` mode the root stays at its first translation. The extra
`samples` array has rows of local seconds and XYZ translation relative
to the first key. Interpolate these offsets linearly for gameplay.
Rotation stays on the root in both modes. Looping and the metadata are
application conventions outside core glTF.

In Godot use `doc.generate_scene(state, 30, false, false)` to retain
stationary tracks. Removing them may leave Walk's final position active
after switching to Idle. After [engine setup](#test-cascade-in-a-game-engine),
run `python3 tests/engine/actions.py` to check five cycles on a prop and
a skinned hip.

### Skinned meshes

For named joints, reusable bind geometry and per-instance posing, see
[Edit a skinned glTF character](characters.md). With animated joint scales
use [the affine loader](characters.md#edit-a-rig-with-stretch) to keep
each axis and sample the hierarchy without reloading the file.

Use the same `--input` and `--clip` flags for a rigged GLB. The importer
computes the joint hierarchy at each requested time. It applies local
morph deltas first, then blends joint matrices in world space with the
glTF inverse bind matrices. Missing inverse bind matrices default to
identity. A mesh node's transform is already accounted for by the joint
hierarchy and is never applied a second time.

`load_scene` and `load_mesh` use the default joint pose. `load_scene_at`
samples animated joint transforms. Supplied normals use the inverse
transpose of the blended transform where invertible. Missing normals are
generated on the posed surface. Repeated instances of a single primitive
with the same skin and shape share their posed mesh. `save_scene` and
`--export` write the posed geometry without a live rig or animation tracks.

Use up to four consecutive pairs of `JOINTS_n` and `WEIGHTS_n` attributes
starting at zero, for up to 16 influences per vertex. Joint indices can
be unsigned bytes or shorts. Weights can be float32 or normalized unsigned
bytes or shorts. The importer normalizes each vertex's weights together.
Out-of-range indices, repeated nonzero influences, zero total weight and
joints outside the selected scene produce errors. One skin supports
65,536 joints. The budget for unique skinned geometry is 512 MiB per pose.

### Export an editable rig

`save_rig` writes one bind mesh, material factors, a named joint palette
and optional animation in a GLB or embedded glTF file. Pass the original
model-space vertices before skinning. Joint names follow skeleton order.
One meshless armature parents the root joints. The separate mesh node has
identity transform. Each inverse bind maps a model-space point to a rest
joint frame.

```goose
import shot from "../src";

fn main() {
    var arm = rig::Skeleton {};
    rig::joint(arm,-1,v(0,0,0));
    rig::joint(arm,0,v(0,0.5,0));
    var panel = Mesh {};
    box(panel,v(0.3,2,0.1));
    var weights: rig::Weights[>..] = [];
    for p in panel.positions { weights.push(rig::pair(0,1,if p.y > 0 { 1.0 } else { 0.0 })); }
    let rest = rig::Pose {};
    let bend = rig::Pose { rotation: spin(v(0,0,1),0.8) };
    let keys = [rest,rest,rest,bend];
    let err = save_rig("arm.glb",panel,Material {},arm,weights,["Base","Tip"],[0.0,1.0],keys);
    assert(err == "");
}
```

Omit both sample arrays to export just the bind pose. Otherwise, supply
strictly increasing seconds starting at zero and one local `rig::Pose`
delta per joint per time, frames first. The writer composes each delta
after that joint's bind transform. It ignores the mutable current pose.
Translation and rotation use glTF linear interpolation, with spherical
interpolation for rotation. A moving clip can start away from rest.

Each `rig::Weights` holds up to four links. Supply one per vertex. A second
array adds four more. To use up to 16 influences, call `save_rig_sets` with
one to four complete vertex arrays concatenated in set order. Each set
produces a `JOINTS_n` and `WEIGHTS_n` pair. All sets share a normalization
sum per vertex. Invalid indices, duplicate positive influences, empty
totals and excess or partial sets fail the write.

Goose's `rig::skin` blends dual quaternions. Standard glTF blends matrices,
so a vertex influenced by several twisting bones may move inward or lose
volume in the game. Pass `require_exact: true` as the final flag to reject
multi-joint vertices. Use a baked pose when exact surface shape at one
time matters more than joint editing.

After installing the [engine test tools](#test-cascade-in-a-game-engine),
run `python3 tests/engine/rig.py`. Godot independently samples the joints
and bind matrices at three keys and two midpoints. The test also translates
the mesh parent to check for doubled transforms and poses the elbow with
the player stopped. A second fixture checks two weighted surfaces sharing
an armature and a rigid watch on the logical elbow at 61 sample times.

[Subsurface scattering](subsurface.md#game-handoff) and [rough refraction](frost.md) use optional material extras.

### Unlit materials

For `KHR_materials_unlit` assets, the base color factor and its sRGB
texture become `emission` and `emission_texture`. The importer keeps the
base map's UV set and transform and ignores the other shading maps. Black
albedo and an IOR of 1 remove the surface's response to lights. Inspect
the result with `--pass emission`. A base map with non-opaque texels also
supplies alpha for inspection and export. Use
[alpha masks](textures.md#cutout-materials) for binary coverage.

For imported unlit surfaces, linear vertex RGB tints the emission pass.
GLB and glTF exports restore the base color slot and the unlit extension
so other viewers apply the same tint. Ordinary emissive materials keep
their emission independent of vertex color.

### Material textures

`load_scene` and `load_scene_at` read [PNG and JPEG images](images.md#load-a-texture)
from buffer views, local files or base64 data URIs. Use `image/png` or
`image/jpeg` as the MIME type. Local filenames ending in `.png`, `.jpg` or
`.jpeg` can omit the MIME type. Each material can carry the following maps.

| Goose material field | glTF slot | Pixel values |
| --- | --- | --- |
| `texture` | `baseColorTexture` | sRGB color, multiplied by `albedo` |
| `emission_texture` | `emissiveTexture` | sRGB color, multiplied by `emission` |
| `normal_texture` | `normalTexture` | Linear tangent-space XYZ, with signed `normal_scale` applied to X and Y |
| `metallic_roughness_texture` | `metallicRoughnessTexture` | Linear roughness in green and metallic in blue, multiplied by the corresponding factors |
| `occlusion_texture` | `occlusionTexture` | Linear red attenuates indirect light according to `occlusion_strength` |
| `clearcoat_texture` | `clearcoatTexture` | Linear red multiplied by `clearcoat` |
| `coat_roughness_texture` | `clearcoatRoughnessTexture` | Linear green multiplied by `coat_roughness` |
| `anisotropy_texture` | `anisotropyTexture` | Linear RG direction and B strength |
| `sheen_color_texture` | `sheenColorTexture` | sRGB fabric tint |
| `sheen_roughness_texture` | `sheenRoughnessTexture` | Linear alpha scales sheen roughness |
| `specular_texture` | `specularTexture` | Linear alpha multiplied by `specular` |
| `specular_color_texture` | `specularColorTexture` | sRGB multiplied by the linear `specular_color` |
| `transmission_texture` | `transmissionTexture` | Linear red multiplied by `transmission` |
| `thickness_texture` | `thicknessTexture` | Linear green multiplied by the mesh-space `thickness` estimate |

Color maps are decoded to linear light before filtering. Data maps retain
the normalized channel values. References to the same image share texels
within each of these two groups. Loading another scene can change texture
indices, including the index of the retained environment.

### Lightmap UVs and packed occlusion

Use `mesh.uvs` for `TEXCOORD_0` and `mesh.uvs1` for `TEXCOORD_1`.
Leave the second array empty or supply one coordinate per vertex. Split a
vertex at each chart seam. Both `load_mesh` and `load_scene` keep the second
set even if no texture uses it. Goose Shot preserves existing islands and
padding. It does not unwrap new ones.

Godot uses UV2 (`Mesh.ARRAY_TEX_UV2`) for lightmaps. Leave automatic UV2
generation off when importing authored charts. Godot 4.7.2 imported an
unreferenced `TEXCOORD_1` into UV2. A base color texture on set 0 with
ambient occlusion on set 1 also kept the charts in UV2 and enabled
`ao_on_uv2`. Without a base color texture the importer can swap the sets.
For the packed box below it put the charts in `Mesh.ARRAY_TEX_UV` and
the tiled coordinates in UV2. Inspect both arrays before baking lighting.

Subdivision interpolates both UV sets along each indexed edge. Skinning,
morphing and soft-body deformation keep both layouts. When combining
meshes with and without a second set, the missing coordinates in a
flattened mesh are zero. Newly appended primitives and solidify's boundary
walls also get zeros in an existing second set. Author charts for those
new surfaces before baking lighting.

Material slots default to set 0. For a tiled base and unique ambient
occlusion, use `uv_sets: UVSets { occlusion: 1 }`. Each slot can select
0 or 1 independently, including a `texCoord` override inside
`KHR_texture_transform`. Maps on one material share the same scale, rotation
and offset, applied in that order. Incompatible transforms return an error.
Missing UVs for a referenced image report the zero-based material and
primitive. `load_mesh` skips image decoding. The glTF reader and writer retain
[wrap and filter modes](textures.md#image-samplers) per texture. Two
samplers can address the same decoded image.

The glTF round trip keeps the optional `name` and opaque `extras` JSON
on each referenced image, texture and sampler. Two named textures can
point to the same image and use identical filtering without losing their
individual labels. A map used for both color and linear data can produce
two PNGs. Both carry the image metadata. Resolve the labels through each
material binding because array indices may change. The renderer does
not interpret application-specific fields in these records.

The [six-chart box test](../tests/lightmap.goose) reuses one packed image
for occlusion, roughness and metallic. It also checks two normal maps on the
same geometry with different UV orientations.

`save_scene` embeds referenced images as 8-bit RGB or RGBA PNGs. This preserves the
decoded samples from JPEG sources without another lossy compression step.
Values above 1 clip per channel. The writer keeps both authored UV sets
and the material transform. Authored scene tangents survive static export,
even for a primitive without a normal map. The CPU renderer interpolates
the authored frame for normal maps and directional materials. An instance
transforms XYZ as a direction and reverses W on reflection. Without an
authored frame the glTF importer uses the same area-weighted per-vertex
frame as the writer after posing. It rechecks generated frames after map
overrides, changes to the mesh and edits to material variants. This works
when a single UV set serves all normal maps or directional materials on
the primitive. Conflicting variant UV sets and procedural surfaces without
a stream use the active triangle’s UV gradients. Both normal bakers encode
in the destination frame, which can differ from the input frame.
For [material variants](variants.md#export-and-verify), a default
anisotropy texture without a normal map requires a tangent stream.
The writer generates object-space tangents before
applying the material transform. Split hard edges and mirrored
UV seams into separate vertices. Collapsed UV charts receive a perpendicular
fallback tangent in the exported file.

The [frame test](../tests/authored_tangents.py) uses the same normal map,
UVs and camera for all three panels. From left to right the tangent points
along X, along Y and along X with a reversed bitangent.

![Normal pass with three authored frames](gallery/tangent-after.png)

Unsupported image formats such as WebP on import and most procedural textures
on export leave the material's constant factors in place. The specular
strength and thickness slots require images. An unreadable PNG
or JPEG returns an error. To embed procedural base color,
[bake it to an image](bake_texture.md) before saving.

The two coat slots and transmission use `KHR_materials_clearcoat` and
`KHR_materials_transmission`. They work with optional and required extensions.
The coat shares the base shading normal. If an asset uses a separate
`clearcoatNormalTexture`, scene import skips it for an optional extension
and returns an error for required clearcoat. `load_mesh` still reads the geometry.

## Wavefront OBJ

The reader accepts separate position, UV and normal indices, negative indices,
groups and objects. It triangulates simple planar polygons, using ear clipping
for concave faces. The writer emits one object per instance with baked
transforms. OBJ V coordinates are flipped during both import and export.
Material libraries are ignored.

Nonzero `vn` normals take precedence. For corners without one, the default
and `s off` or `s 0` give each polygon one flat normal, even when it splits
into several triangles. A positive `s` group number averages the polygon
normals by area at each shared position index in that group, including
across UV seams. `s on` means group 1. The writer emits explicit normals
so the shading survives a round trip.

## Verification

Run the tests from the repository root. They generate their fixtures under
`build/` without downloading any assets.

```sh
./scripts/build tests/interchange.goose
build/interchange --allow-files . --
./scripts/build tests/asset_animation.goose
build/asset_animation --allow-files . --
./scripts/build tests/asset_morph.goose
build/asset_morph --allow-files . --
./scripts/build tests/asset_skin.goose
build/asset_skin --allow-files . --
./scripts/build tests/asset_flat.goose
build/asset_flat --allow-files . --
./scripts/build tests/asset_tangents.goose
build/asset_tangents --allow-files . --
./scripts/build tests/texture_jpeg.goose
build/texture_jpeg --allow-files . --
```

The tests cover geometry sharing, PBR factors, mirrors, nested transforms,
sparse and interleaved accessors, normalized UVs, shared PNG and JPEG maps, UV
transforms, local buffers, OBJ seams and malformed inputs.
`tests/asset_animation.goose` checks nested animation, all three interpolation
modes, packed quaternions and out-of-order seeking with `build/pose.glb` and
`build/pose.gltf`. Run `./goose-shot orbit --input build/morph.gltf --clip 0 --at f36 --export build/morph.obj`
after the morph test to export a triangle bending and moving at the same time.
`tests/asset_flat.goose` checks flat and authored normals across morphing,
skinning, shear, shared instances and GLB and OBJ round trips.
`tests/asset_tangents.goose` checks the exported tangent data and PNG color
metadata. The generated `build/slots.glb`, `build/slots.gltf`,
`build/tangent-test.glb`, `build/jpeg-view.glb` and `build/jpeg-round.glb`
can also be checked with the [Khronos glTF Validator](https://github.com/KhronosGroup/glTF-Validator).

## Test Cascade in a game engine

[Play Cascade in Godot](cascade.md) to start the fall yourself or replay
the exported motion. Run `python3 tests/engine/cascade.py` after the setup
below to check the playable project before and after regeneration.

This optional integration check needs Node.js 18 or newer, Python 3 and
Godot 4.7.2 stable. Put `godot` on PATH or set `GODOT` to the executable.
After the usual Goose Shot setup, install the pinned Khronos validator
once from the repository root.

```sh
npm install --prefix build/engine --ignore-scripts --no-save --no-audit --no-fund gltf-validator@2.0.0-dev.3.10
```

Run the check with one command.

```sh
python3 tests/engine/check.py
```

The check exports the full Cascade animation and static poses at frames
0, 35 and 71. It validates the clip, loads it in headless Godot and checks
the duration and world transforms of each domino and its brass inlay
against those poses. A second valid GLB doubles the first tile's width.
The test requires that playback of this file fail the scale comparison.
A separate [physics import](rigid.md#collision-shapes-in-game-engines)
checks a static sphere and the 11 domino colliders, then drives a tile
and inlay together with a Godot impulse. The check exits nonzero on any
unexpected result. These tools are independent
of the film build and the default test suite.
