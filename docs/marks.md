# Footprints and skid marks

In [After rain](../examples/game/footprints.goose), a boot skids on the
third step. The first print has already lost most of its shine when the
fifth lands. All five prints darken the same tiled mesh without changing
its vertices, UVs or base material.

![Five damp boot prints crossing blue slate beside scattered autumn leaves](footprints.png)

```sh
./goose-shot examples/game/footprints.goose --at f52 --size 960x540 --spp 16 --still build/after-rain.png
./goose-shot examples/game/footprints.goose --at f20,f23,f52,f87,f137 --pass roughness --stills build/drip
./goose-shot examples/game/footprints.goose --at f20,f23,f52,f87,f137 --pass albedo --stills build/ink
```

## Place and scrub a print

A `Track` stores events and the dabs sampled from each one. A `Layer`
owns the projectors currently drawn in a scene. Supply the complete
history before a direct seek. These calls use seconds and instance IDs.

```goose
import shot from "../src";

fn main() {
    var s = Scene {};
    var stone = Mesh {};
    plane(stone,4,4);
    instance(s,add_mesh(s,stone),Transform {},Material { roughness: 0.9 });
    let wet = marks::Brush {
        projector: decal::Projector {
            receiver: 0,center: float3_0,outward: v(0,1,0),up: v(0,0,-1),
            size: float2 { 0.3,0.65 },edge: 0.25,
            paint: decal::Paint { color: rgb(0.1),color_mix: 1,
                                  roughness: 0.1,roughness_mix: 1 },
        },
        color: marks::Fade { 0.25,1.0 },
        roughness: marks::Fade { 0.25,0.5 },
    };
    var history = marks::Track {};
    var layer = marks::Layer {};
    assert(marks::stamp(history,s,42,1.0,wet) == "");
    assert(marks::seek(s,layer,history,1.5).active == 1);
    assert(s.decals[0].paint.roughness_mix == 0.5);
    assert(marks::seek(s,layer,history,2.25).active == 0);
    assert(marks::seek(s,layer,history,1.0).active == 1);
}
```

Set `projector.opacity` for overall intensity. The
[decal mask and placement rules](decals.md) apply to each dab. Each
`Fade { hold,fade }` holds its channel at full intensity, then decays to
zero with smoothstep. Use a positive hold with zero fade for a hard
cut. The dab is visible at birth and absent at `birth + (hold + fade)`
for that channel. The `detail` fade controls normal, emission and metallic weights.
For an opaque mask over a surface with albedo 0.7 and roughness 0.9,
the example above produces these linear values.

| Age in seconds | Albedo | Roughness |
| --- | --- | --- |
| 0 | 0.1 | 0.1 |
| 0.5 | 0.19375 | 0.5 |
| 0.75 | 0.4 | 0.9 |
| 1.25 | 0.7 | 0.9 |

## Record motion once

- Use `marks::stamp(history,s,id,time,brush)` with a receiver-local
  center, outward normal, up direction and dimensions. For a world
  contact, pass `marks::contact(history,s,touch,brush)` a `Touch` with
  the event ID, time, receiver, position, normal, up and intensity.
  Convert contacts against the instance pose **at birth**. Later
  translation, rotation, scale and reflection move the print with it.
- For [rigid simulation](rigid.md), call
  `marks::touch(state,index,body,receiver,id,up,intensity)` after a
  solved tick. It returns a `Touch` and an error string. The contact
  index selects the solver manifold point, and body selects the side
  to paint. Plane IDs follow the final body. Give each landing a
  stable ID instead of reusing the transient contact index. Record at
  fixed ticks to include earlier hits when rendering a late frame.
- For sliding, pass `marks::stroke(history,s,id,brush,path,spacing)`
  at least two local `Knot` values with strictly increasing times. Each
  supplies center and intensity. Zero direction vectors inherit the
  brush frame. The sampler carries distance across turns and pauses,
  interpolating time, pressure and both directions along segments.
  Spacing defaults to 35% of the smaller projector dimension and can
  be up to 50%. Sparse masks may need a closer spacing. A stroke
  records a complete path, including any fractional step at the end.
  A step landing on a pause uses the arrival time. A step at the
  terminal knot paints it once.
- For a deforming receiver, register against its rest pose before
  moving vertices. Pass `follow: true` to project each dab onto the
  nearest eligible triangle within the brush depths. Any miss rejects
  the whole event. To choose a triangle directly, use
  `marks::pin(history,s,id,time,brush,face,weights)` with the local
  `face` and barycentric `weights` from
  [a pick](films.md#select-and-inspect-a-pose). The up vector needs a tangent
  component. The center follows the three vertices and the frame turns
  with the face. The projected patch keeps its local size.

## Render, rewind and limit the stack

Use one layer per scene and track. In a film, keep history and layer
between calls to `draw`. Repeating exactly the same event ID and data
does nothing. Changed content under a recorded ID fails. To edit the
history, clear the layer with `marks::clear(s,layer)` and build a
new track. ID, time, hold and fade must be nonnegative. Each fade
curve must end at a later finite `f32` timestamp. Use relative times
for short effects in long-running simulations.

Call `marks::seek(s,layer,history,f.time,limit)` after applying the
pose. It works on a rebuilt scene or the previous one. The default
limit is 64 live dabs, with a range of 0 through 1024. The newest dabs
win, breaking ties by larger event ID then later sample ordinal. The
report counts active, discarded, future and expired or zero-weight
samples. `layer.discarded` gives the exact event and ordinal for every
dropped dab. Seeking back can restore them. A track accepts up to
65,536 events, 262,144 source knots and 262,144 resampled dabs.

Keep receiver, mesh and image IDs stable. A changed bound mesh, vertex
or face count, ordered triangle indices or collapsed triangle gives
`report.error` and `report.failed` for the affected live dab. An error
leaves both the managed layer and the scene's decal stack intact.
Unrelated faces can change. Dabs reserve decal IDs starting at
`Track.first_id` (268435456 by default) in registration order. Give
separate tracks disjoint ID ranges and keep manual decals outside
them. Use `projector.order` for paint order. Live projectors render in
Goose Shot and require removal before static glTF export. Surface
displacement belongs to the terrain or character solver.
