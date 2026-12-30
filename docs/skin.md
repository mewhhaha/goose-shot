# Slide and sculpt a visible skin

The [elbow study](../examples/rig/crease.goose) carries a detailed skin
over the moving [fat layer](fat.md). Watch the inner elbow crease, the gold
bands stretching over the outside and the two blue markers painted in UV
space. Turning the palm adds a second fold to the bend.

| After tissue motion and sliding | With the bend sculpt |
| --- | --- |
| ![Smooth elbow](gallery/skin-base.png) | ![Crease on the inner elbow](gallery/skin-crease.png) |

```sh
./goose-shot examples/rig/crease.goose --at f0,f33,f69,f120 --size 420x320 --spp 24 --stills build/crease-frames
./goose-shot examples/rig/crease.goose --at f33 --size 420x270 --spp 24 --set close=1 --still build/fold.png
./goose-shot examples/rig/crease.goose --at f33 --size 420x270 --spp 24 --set close=1 --set crease=0 --still build/plain.png
```

Frames 0 and 120 return to the same rest pose. Frame 33 bends the hinge
by 90° and frame 69 adds a 1.4 radian palm turn. Set `slide=0` to hold
the material to its original surface pins. This study evaluates the fat
layer at equilibrium in each pose to isolate the skin response.

## Bind in one coordinate system

Start with two meshes in the same model space. The support may be coarse.
The visible surface can have a different topology, a small positive gap and
extra vertices along seams. Supply consistently wound triangles with
outward normals. The visible mesh also needs UVs.

```goose
import shot from "../src";

fn main() {
    var support = Mesh {};
    plane(support,0.2,0.15);
    var detail = Mesh {};
    plane(detail,0.2,0.15);
    for &p in detail.positions { p.y = 0.003; }
    subdivide(detail,1);

    var paint: skin::Paint[>..] = [];
    for uv in detail.uvs {
        paint.push(skin::Paint { slide:uv.x,reach:0.002 });
    }
    var binding = skin::Binding {};
    assert(skin::bind(binding,support,detail,paint[..]).status == skin::Status.Ok);
    for &p in support.positions { p.x *= 1.2; }

    var s = rig::Skeleton {};
    var posed = Mesh {};
    let report = skin::deform(posed,binding,support,s);
    assert(report.status == skin::Status.Ok && report.max_slide <= 0.00201);
    assert(posed.faces == detail.faces && posed.uvs == detail.uvs);
}
```

Each skin point projects to a nearest support triangle at bind time. Its
pin stores barycentric coordinates, a local offset and a frame aligned
with the first edge and interpolated support normal. `Settings.max_distance`
limits this initial search in metres. Nearby body parts can be ambiguous,
so bind them separately when a nearest point could choose the wrong limb.

Evaluate the skeleton and tissue first. `deform` carries the offsets in the
updated pin frames. An iterative pass relaxes changes in edge length along
the local tangent planes. Paint `slide` between zero and one per visible
vertex. Zero fixes a landmark and one allows the full `reach` in metres.
The default is fixed. A partially painted vertex moves at most
`slide * reach`. Start with 2 mm on the upper arm. Each pose starts from
the transported rest offsets, so sampling order cannot accumulate drift.

Coincident vertices share motion, including split UV seams. Give them
the same paint. Output retains visible vertex order, faces and both UV
sets. Normals are recomputed by triangle area, joining smooth UV seams
while keeping separate normals at authored hard edges.

## Add a pose corrective

1. Evaluate the intended extreme pose through tissue and sliding. For
   a combination shape, include any existing single-axis corrections.
2. Copy the resulting skin and sculpt only the remaining change. Call
   `skin::sculpt(changes,binding,support,posed,sculpted)`. It records the
   difference between those two meshes in each local pin frame. The
   original muscle bulge and any existing single-axis response cancel.
3. Put the changes in a named `skin::Target` and pass the target list to
   `deform`. Each `skin::Driver` reads signed twist about an axis of one
   joint's local pose delta. Use the hinge axis for a bend. Between
   `start` and `full` in radians a smooth ramp raises the weight from zero
   to one. Reverse the range for a negative turn. Twist uses the shortest
   rotation in (−π, π]. At an exact half turn both directions represent
   the same pose, so only the positive endpoint is used.
4. For a combination, include both drivers in one target. Their weights
   multiply together with the target strength. The solver rejects repeated
   target names, duplicate nonempty change lists and duplicate vertex IDs
   within one target. Corrections run after sliding and before the final
   surface check and normal reconstruction.

The arm helpers build a shoulder-to-wrist mesh with `arm::limb`, apply
a regional map with `arm::padding`, create a subdivided offset skin with
`arm::cover` and generate inner and outer residuals with `arm::crease`.
`arm::elbow_v` returns the hinge's material coordinate for a given layout.
The study uses a 3.5 mm skin offset and limits slide to 2.3 mm.

## Diagnose the result

Check `Report.status` before using a new pose. `BadMesh` flags a missing
normal, degenerate face or changed support layout. `Seam` reports a split
with inconsistent data. `TooFar` identifies an unbound point. `Crossing`
reports a vertex behind its support, below `Settings.clearance` or passing
through another part of the support. `Folded` catches a reversed triangle
or offset edge. A failed deformation leaves the previous mesh intact.

`min_clearance` is the minimum signed gap along a pin normal.
`max_slide` is the largest tangential correction before the sculpts.
`max_stretch` is the largest fractional increase in a visible edge length.
The optional spatial crossing check follows segments from pins to visible
vertices. It can miss intersections between samples. Sliding uses a local
tangent plane, so choose a reach well below the local radius of curvature.

The [tests](../tests/skin.goose) exercise both bend directions, a palm
turn, a painted marker, exact recovery at rest, rigid transport and a
captured sculpt. They also check invalid bindings and corrections,
surface crossings, UVs and seams. The source film renders identical
PNG bytes at frames 0 and 120 with the first command above.

See the [Atelier arm](gesture.md) for a dynamic skin driving a removable
garment through the bend, a palm turn and a sudden stop.
