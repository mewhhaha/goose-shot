# Projected decals

For timed footprints, drying and attachment to deforming surfaces, see
[contact marks](marks.md).

[Northbound](../examples/game/crest.goose) carries a painted goose across
the seam between two mirrored UV islands. A polished thumbprint catches
the blue light on the lower right. Both marks follow the shield as it
turns. The [shield and artwork](../studies/crest.goose) are generated
entirely in Goose.

![Teal shield with a flying goose, brass trim and a glossy fingerprint](crest.png)

| Albedo | Normal | Roughness |
| --- | --- | --- |
| ![Paint across the center seam](crest-albedo.png) | ![Smooth curved face](crest-normal.png) | ![Ridges visible only on the finish](crest-roughness.png) |

```sh
scripts/build examples/game/crest.goose build/crest
build/crest --allow-files . --allow-fork -- --at f0 --spp 8 --still build/northbound.png
build/crest --allow-files . -- --at f0 --pick 400,352 --lights --json
build/crest --allow-files . -- --at f0 --pass roughness --still build/fresh.png
build/crest --allow-files . -- --at f0 --pass roughness --set print=0 --still build/clean.png
build/crest --allow-files . -- --at f24 --still build/reverse.png
```

At the pick above, `decals` lists ID 23, its order, local UV,
signed depth and 0.396219 coverage. The mark pulls roughness from
0.54 toward 0.075, giving 0.355758. Removing it changes the roughness
pass. Albedo and normal PNGs stay byte-identical at 288×288, 4 spp.

## Place a mark from a pick

Use the hit's `object`, `position` and outward `geometric_normal` for a
front-facing surface. Choose a world up vector that does not point
along the normal. `decal::picked` converts those coordinates into the
receiver's local frame, including rotation and nonuniform or negative
scale. The size and depth limits stay in local units.

```goose
import shot from "../src";

fn main() {
    var s = Scene {};
    var plate = Mesh {};
    panel(plate);
    let mesh = add_mesh(s,plate);
    let metal = add_material(s,Material { metallic:0.72,roughness:0.56 });
    instance(s,mesh,at(v(2,0,0)),metal);
    instance(s,mesh,at(v(4,0,0)),metal);
    let paint = decal::Paint { color:v(0.9,0.12,0.02),color_mix:1,
        roughness:0.27,roughness_mix:0.8,metallic_mix:1 };
    let seed = decal::Projector { receiver:0,id:17,size:float2 { 0.42,0.16 },
        behind:0.02,ahead:0.01,edge:0.08,cutoff_deg:45,paint:paint };
    let p,err = decal::picked(s,seed,v(2.12,0.08,0),v(0,0,1));
    assert(err == "" && decal::place(s,p) == "");
    assert(decal::find(s,0,17) == 0 && decal::find(s,1,17) == -1);
    assert(s.instances[0].material == s.instances[1].material);
}
```

For direct placement set `center`, `outward` and `up` in object space.
`size` is the full width and height. Positive signed depth is measured
toward `outward`. Samples must be between `-behind` and `ahead`, within
the rectangle and within `cutoff_deg` of the geometric face normal.
Hard edges include their boundary with a rounding allowance of two
millionths of the corresponding dimension. The depth allowance is
capped at 0.01% of the larger half-depth.
Only front faces receive the mark. Multiple front-facing sheets inside
the same box on one receiver can all be painted. Narrow the depth
limits or give those sheets separate instance IDs to isolate one.

- Every receiver has its own nonnegative IDs. Lower `order` is evaluated
  first, then lower ID. Use `decal::place(s,p,true)` to update a mark
  and `decal::remove(s,receiver,id)` to lift it. A failed edit leaves the
  previous stack intact.
- Use `mask` with a `ScalarChannel` to select linear red, green, blue or
  alpha. An omitted mask covers the rectangle. `opacity` multiplies
  the mask and a smooth edge fade. Set `edge` between 0 and 0.5 as a
  fraction of each dimension. All decal images clamp at their borders.
- The five independent weights are `color_mix`, `roughness_mix`,
  `metallic_mix`, `normal_mix` and `emission_mix`. Zero preserves the
  existing channel. `color_map` multiplies `color` and blends in linear
  RGB. Vertex tint still applies to paint. Opacity controls paint
  coverage and does not change the mesh's alpha or silhouette.
- A constant `normal` is a signed direction. A `normal_map` overrides it
  with linear RGB decoded from [0,1] into [-1,1]. Positive X points
  right and positive Y points down the image. Each layer builds a frame
  around the current shading normal so flat detail preserves earlier
  bumps. The sign of the receiver scale preserves mirror handedness.

The renderer evaluates the same stack for primary and secondary rays,
material inspection, EXR layers and impostors. A projector follows the
rigid transform of its instance. It has no mesh UV dependency. Use
`decal::project` on a `SamplePoint` with its object index and geometric
normal to inspect one mark's coverage. Live projectors require a lit
material. [Bake selected layers or export an editable sidecar](decal_delivery.md)
before shipping the asset. Ordinary glTF export rejects live projectors
to prevent losing paint.
