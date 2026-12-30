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

For a biped from measurements, foot locks and a torque-limited elbow, see
[Build and drive a body](body.md).

For crossfades, masked gestures and additive motion, see [Mix joint actions](actions.md).

See [Retarget motion and plant feet](retarget.md) for characters with different proportions.

See [Bones, axes and moving landmarks](bones.md) for a mirrored arm study.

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

See [Drive a face from dialogue cues](dialogue.md) for a reusable mouth track.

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

## Animate weighted surfaces and rigid props

For a measured biped, [generate initial skin weights](body_weights.md)
from rest positions. One edit updates both sides of a UV seam.

Use `rig::attach` for a sleeve, trouser leg or other continuous surface
that crosses a moving joint. Build the sleeve once in rest coordinates.
A band of vertices near the elbow shares two influences. A watch can
stay rigid on the same arm.

Save this film as `films/sleeve.goose` in a Goose Shot checkout.

```goose
import shot from "../src";

fn draw(s: Scene&, f: Frame) {
    var arm = rig::Skeleton {};
    let shoulder = rig::joint(arm,-1,v(0,1,0));
    let elbow = rig::joint(arm,shoulder,v(1,0,0));
    arm.joints[elbow].delta.rotation = spin(v(0,0,1),1.2*f.time);
    rig::evaluate(arm);

    let names = ["Shoulder","Elbow"];
    for &j,i in arm.joints {
        let local = rig::combine(j.bind,j.delta);
        add_node(s,j.parent,Transform { local.translation,local.rotation },names[i]);
    }

    var sleeve = Mesh {};
    var spine: SweepPoint[>..] = [];
    for i in 17 { spine.push(SweepPoint { v(i/8.0,1,0),0.14 }); }
    sweep(sleeve,spine,24,true);
    var weights: rig::Weights[>..] = [];
    for p in sleeve.positions {
        let t = ease(ramp(p.x,0.65,1.35),Ease.Smooth);
        weights.push(rig::pair(shoulder,elbow,t));
    }
    let fabric = add_material(s,Material { albedo: v(0.13,0.47,0.67) });
    let issue = rig::attach(s,arm,sleeve,weights,fabric,"Sleeve");
    if issue != "" { abort(issue); }

    var watch = Mesh {};
    rounded_box(watch,v(0.20,0.36,0.36),0.05,3);
    instance(s,add_mesh(s,watch),Transform {},Material { albedo: v(0.82,0.31,0.07) });
    add_node(s,elbow,at(v(0.88,0,0)),"Watch",s.instances.len-1);
    s.camera = Camera { eye: v(1,1.5,4),aim: v(1,1.5,0),ortho_height: 2.75 };
    point_light(s,v(-1,4,3),v(54,52,48));
}

fn main() {
    film(Film { title: "Sleeve",frames: 25,fps: 24 },draw);
}
```

```sh
./goose-shot films/sleeve.goose --at f0,f24 --scout --json
./goose-shot films/sleeve.goose --at f24 --export build/pose.glb
./goose-shot films/sleeve.goose --export-animation build/sleeve.glb
./goose-shot films/sleeve.goose --input build/sleeve.glb --clip 0 --at f12 --still build/bend.png
```

Create named logical nodes in skeleton order, each with its current
`bind × delta` local transform. For another actor, pass the index of its
first joint node as the optional seventh argument to `attach`. Offset
its non-root parent indices by the same amount. Roots use `-1`. Every
joint in the skeleton needs a node, including helpers. Supply up to four
distinct positive influences per vertex. Weights are normalized. The
function returns an empty string on success or an error message and
leaves the scene intact on failure.

Call `attach` again with a different mesh and name for each additional
surface. Keep rest data, node order, material bindings and weights fixed
between samples. Apply motion through the joints before attaching the
surfaces. `attach` uses glTF linear blend skinning, so a strong twist can
narrow the surface. The renderer, picks, scout bounds and static
`--export` use the resulting pose.

The [animation writer](interchange.md#export-an-editable-rig) stores one
rest mesh per part and a shared set of inverse bind matrices per actor.
`--export-animation`, `save_animation`, `save_actions` and `save_tracks`
keep the ordinary `Shoulder/Elbow/Watch` path. Each actor also gets a separate bone
hierarchy, such as `Armature_0` with `Skin_0_Shoulder` and
`Skin_0_Elbow`, driven by the same animation samplers. Godot places
the skinned meshes under the imported skeleton. Runtime changes to a
logical joint after import must also be applied to its matching bone.

## Attach a badge to a moving surface

A `rig::SurfacePin` holds a zero-based face index in a `Mesh` and three
barycentric weights in that face's `x, y, z` corner order. A weight of
`v(1,0,0)` picks the first corner. `v(1,1,1)` picks the centroid.
Keep the same pin and sample the posed mesh after skinning, morphing or
cloth simulation. Rebind it if you change the topology or corner order.

For an existing shot, [pick the attachment point](films.md#read-picks-and-bounds-as-json-lines)
with `--pick X,Y --json`. Copy the reported `face` and `weights` into the pin.
For imported geometry, [extract the local mesh](modeling.md#extract-and-combine-parts)
with `extract_mesh(part, scene, item.mesh)` and pass `item.transform` to
`sample_pin`. This preserves the corner order even on a mirrored instance.

This brass badge follows the lower right corner of a flexible blue sheet.

```goose
import shot from "../src";

fn draw(s: Scene&, f: Frame) {
    var rest = Mesh {};
    panel(rest);
    let lift = [rig::Delta { vertex: 1, position: v(0,0,0.7) }];
    var sheet = Mesh {};
    rig::morph(sheet, rest, [rig::Morph { lift[..], trig::sin(f.time*3.141593) }]);
    recompute_normals(sheet);
    let owner = Transform { translation: v(0,0.8,0), scale: v(2.4,1.8,1) };
    instance(s, add_mesh(s, sheet), owner, Material { albedo: v(0.03,0.16,0.3) });

    let pin = rig::SurfacePin { face: 0, weights: v(0.3,0.35,0.35) };
    var t, ok = rig::sample_pin(sheet, pin, owner);
    if ok {
        var badge = Mesh {};
        rounded_box(badge, v(0.46,0.26,0.08), 0.035, 3);
        t.translation += rotate(t.rotation, v(0,0,0.041));
        instance(s, add_mesh(s, badge), t, Material {
            albedo: v(0.85,0.5,0.14), metallic: 0.8, roughness: 0.28
        });
    }
    s.camera = Camera { eye: v(-1,1.35,3.8), aim: v(0,0.8,0), fov: 34 };
    point_light(s, v(-1.5,3,3), v(45,42,38));
}

fn main() { film(Film { title: "Badge", fps: 30, frames: 60 }, draw); }
```

The returned transform has unit scale. Local +X follows the first edge
and +Z points along the geometric face normal. The example offsets the
badge by half its thickness plus a small clearance along +Z. Pass the
sheet's instance transform for scene coordinates, including mirrored or
uneven scaling. Omit it for mesh coordinates.

Check `ok` before placing an attachment. Missing faces or vertices,
collapsed or nearly collinear edges, singular transforms and nonfinite
inputs return `false` with an identity transform. Weights must be finite,
nonnegative and have a positive sum. The sampler normalizes them.

## Reach with joint limits

For a position target on a longer arm, call `ik::solve` from a film that
imports `shot`. This example gives the elbow 90 degrees of travel around
its local Z axis. The wrist can swing 30 degrees around local X and twist
15 degrees in either direction. The shoulder turns freely.

```goose
import shot from "../src";

fn main() {
    var arm = rig::Skeleton {};
    let shoulder = rig::joint(arm, -1, float3_0);
    let elbow = rig::joint(arm, shoulder, v(1,0,0));
    let wrist = rig::joint(arm, elbow, v(1,0,0));
    let tip = rig::joint(arm, wrist, v(1,0,0));
    let limits = [
        ik::Limit { elbow, v(0,0,1), 0, 1.57079633 },
        ik::Limit { wrist, v(1,0,0), -0.26179939, 0.26179939, 0.52359878 }
    ];
    let goal = v(2,1.5,0);
    let result = ik::solve(arm, shoulder, tip, goal, v(0,-2,0), limits);
    assert(result.status == ik::Status.Reached && result.residual <= 0.00001);
}
```

- Supply the goal and pole as points in skeleton space. The pole suggests
  the first bend. The solver tries the opposite side if needed. Each limit
  applies to a joint's local delta relative to its rest frame. Set
  `min_twist` and `max_twist` in radians within ±π. `swing` is the cone
  half-angle from zero to π. Zero makes a hinge. Equal twist bounds with
  zero swing fix a joint. Give at most one limit per rotating joint.
- The solver starts from bind rotations on the path from the chosen root
  through the tip's parent. It preserves translations, parent poses and
  the tip's local rotation. This makes seeking independent of earlier IK
  calls when the other inputs are unchanged. Reapply authored translations
  and ancestor poses before each solve if those are animated.
- The optional last arguments are `tolerance` in scene units (default
  0.00001) and `iterations` (default 96, valid range 1–1024). Each cyclic
  coordinate descent sweep costs linear time in chain length. The setup
  and final hierarchy evaluation visit the skeleton once each.
- `ik::Status.Reached` means the tip is within tolerance.
  `Constrained` returns the best legal pose sampled by the local search.
  This can also mean the iteration budget ran out before convergence.
  Inspect `residual` for the final tip distance and `iterations` for the
  sweep count. `Invalid` leaves the rig unchanged, for example when a
  limit references the tip, a link is shorter than 1e-7 scene units, or
  the selected root is outside the chain. This solver targets position
  and does not resolve mesh collisions.

## Transfer a binding to a new mesh

Put both meshes in the skeleton's rest space. Run `weights::transfer` once
when building the asset. The resulting records follow the **target** vertex
order and work directly with `rig::skin` on every frame. This example adds
vertices to a panel and pins one corner to the parent joint.

```goose
import shot from "../src";

fn main() {
    var arm = rig::Skeleton {};
    let shoulder = rig::joint(arm,-1,float3_0);
    let elbow = rig::joint(arm,shoulder,v(0.1,0,0));
    var coarse = Mesh {};
    panel(coarse);
    var detailed = Mesh {};
    panel(detailed);
    subdivide(detailed,1);
    var source: rig::Weights[>..] = [];
    for p in coarse.positions {
        source.push(rig::pair(shoulder,elbow,p.x+0.5));
    }
    let edits = [weights::Correction { 0,rig::pair(shoulder,elbow,0.0) }];
    let limits = weights::Settings { max_distance: 0.1, warn_distance: 0.02,
                                     max_influences: 2, inspect_joint: elbow };
    var binding = weights::Binding {};
    let err = weights::transfer(binding,arm,coarse,source[..],detailed,limits,[],edits);
    assert(err.len == 0 && binding.unmapped == 0);
    for &report,i in binding.reports {
        if report.far { print(i," distance ",report.distance); }
        print(i," elbow ",report.inspected);
    }
    rig::orient(arm,elbow,spin(v(0,0,1),0.7));
    var live = Mesh {};
    rig::skin(live,detailed,arm,binding.weights[..]);
}
```

The optional face mask after the settings takes one boolean per source
triangle. An empty mask permits every face. Restrict it to the correct
body part when nearby surfaces overlap. A spatial index finds the nearest
point on any permitted nondegenerate face, including edges and corners.
Exact distance ties choose the lowest source face index.

Each source corner contributes its normalized weights in proportion to
its barycentric coordinate. Empty corners contribute nothing. Duplicate
joints merge before the largest one to four influences are selected.
Equal weights favor the lower joint ID. `dropped` reports the discarded
fraction before the retained weights are normalized. `inspected` is the
final weight of the requested joint, or zero when absent or disabled.

- `Projected` records carry the source face, its barycentric coordinates
  and the distance in rest-space units. A distance above `warn_distance`
  sets `far` and increments `warnings`, even for rejected projections.
- `TooFar` retains that information for points beyond `max_distance`.
  `NoSurface` means no usable triangle. `Unweighted` means no positive
  influences. These three statuses increment `unmapped` and leave the
  vertex unbound. The binding also counts permitted degenerate faces.
- Pass the same corrections on subsequent transfers to keep manual edits.
  They bypass projection and distance checks and use the same influence
  limit. A positive correction gets `Corrected`. Remap the indices if
  you reorder the target vertices.

A nonempty error message means the inputs were invalid. Check for duplicate
corrections, out-of-range indices, nonfinite values or a missing source
record. The previous binding stays intact on error.
