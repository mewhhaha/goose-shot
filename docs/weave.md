# Cut garments on the grain

A thread direction changes how a garment carries weight. The [fabric
study](../examples/cloth/weaves.goose) uses the same [wrist
turn](garment-motion.md) for a light woven sleeve in teal, a stiff denim
sleeve in indigo and a stretch knit in orange. Follow the printed grid
around the elbow and compare the loose folds after the wrist stops.

![Three sleeves with the same cut at maximum elbow bend](gallery/weave-bend.png)

![Woven, denim and knit at the end of the fast turn](gallery/weave-stop.png)

```sh
./goose-shot examples/cloth/weaves.goose --at f18,f45 --size 874x380 --spp 28 --stills build/weave
./goose-shot examples/cloth/weaves.goose --set fabric=2 --at f18 --size 480x480 --still build/denim.png
```

Set `fabric` to 0 for the comparison, 1 for woven, 2 for denim or 3 for
knit. The single-sleeve view keeps the fabric at instance zero for a
[vertex animation bake](vat.md).

## Assign directions

Call `garment::weave` after [binding or sewing](garment.md). It calculates
a rest frame for each triangle, distributes mass by area, builds signed
bending hinges and resets the dynamics. Apply any payloads after this
step. Rebinding selects the original isotropic fabric again.

```goose
import shot from "../src";

fn main() {
    var panel = Mesh {};
    rectangle(panel,v(0,0.2,0),v(0.12,0,0),v(0,-0.24,0));
    let top: i32[2] = [0,1];
    let hem: i32[2] = [2,3];
    let settings = garment::Settings { hz:360,iterations:8 };
    var cloth = garment::State {};
    assert(garment::bind(cloth,panel,settings,[],[],top).status == garment::Status.Ok);
    let along = garment::Grain { direction:v(0,1,0) };
    assert(garment::weave(cloth,garment::woven(),along).status == garment::Status.Ok);
    assert(garment::add_load(cloth,hem,0.024).status == garment::Status.Ok);
    assert(garment::solve(cloth,0.4).status == garment::Status.Ok);
    let strain,ok = garment::strain(cloth,0);
    assert(ok && strain.warp > 0);
}
```

- **Panel coordinates** use UV0 from the render mesh, retaining each side
  of a seam. The default `v(0,1,0)` follows V. Use `v(1,0,0)` for U.
  The direction is mapped through the UV triangle to the rest surface
  and normalized there. A 45° bias uses `v(1,1,0)` when U and V are
  equally scaled and orthogonal in physical space. With a stretched UV
  chart, compensate for its scale or use a model direction.
- **Model coordinates** use
  `garment::Grain { garment::GrainSpace.Model,v(0,-1,0) }` to project
  a specified rest-space axis into each triangle. This works without UVs.
- **A field of directions** can be passed as the fourth argument, one
  Grain per face in original order. This overrides the single grain and
  lets you change the cut across panels. In both spaces weft lies in
  the tangent plane perpendicular to warp.

A collapsed UV triangle, an axis parallel to the face normal or a zero
direction returns `Status.BadGrain` and the offending face index. A
failed assignment preserves the previous material and simulation. The
optional `add_load` splits a total mass in kilograms equally among
distinct free particles. It accepts render indices before the first tick.
A welded duplicate, a fixed point or a payload too small to change the
stored masses fails validation.

## Material starting points

| Function | Warp N/m | Weft N/m | Shear N/m | Bend N m | Density kg/m² | Damping 1/s |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `woven()` | 500 | 160 | 22 | 0.000014 | 0.115 | 3.8 |
| `denim()` | 1250 | 780 | 250 | 0.000360 | 0.410 | 6.8 |
| `knit()` | 110 | 65 | 18 | 0.000008 | 0.220 | 4.1 |

These are authoring presets. Increase an axial stiffness for less
extension along that thread. Reduce shear stiffness to let the two yarn
directions rotate more easily under diagonal tension. Bend controls
changes from the signed rest dihedral angle across each interior edge.
Zero bend leaves the hinges free. Higher damping dissipates motion faster.

The solver uses extended position-based dynamics (XPBD). Each triangle
maps its two deformed edges into the images of two orthogonal unit
directions at rest. `garment::strain` reports each vector's length minus
one and their dot product as shear. A warp strain of 0.04 means 4%
extension. The shear value is dimensionless and signed. For an axial or
shear stiffness K and rest area A, the compliance term is
`hz²/(K*A)`. Hinges use `hz²*span/(bend*edge_length)` where span is the
sum of the two rest altitudes divided by three. Multipliers accumulate
across solver passes within the tick. To compare rates on the same
material, reset the cloth before changing `cloth.settings.hz`. The next
prediction rescales the compliance terms without losing point loads.

Finite passes still affect the response. A fine mesh carrying a large
point load can stretch more because a correction needs to propagate
through more particles. Raise the tick rate as spacing decreases, check
convergence and record solver settings with the material. The driven
sleeve also has a shared strain limiting pass. Its threshold triggers
another projection and does not guarantee a strict final strain cap.

## Compare equal loads

```sh
scripts/build bench/weave.goose build/weave-bench
build/weave-bench --allow-files . --
```

The [strip fixtures](../studies/swatch.goose) use the light woven preset,
32 × 8 cm swatches and a 24 g payload. The vertical test hangs the load
from the free short edge and measures mean length change. The horizontal
test fixes both short edges, loads the centre row and measures mean sag.
Both sample at two seconds with two solver passes per tick. The second
grid halves the spacing and doubles the frequency.

| Grid | Rate | Cut | Elongation | Sag |
| --- | ---: | --- | ---: | ---: |
| 8 × 2 | 1920 Hz | Warp | 0.749% | 31.92 mm |
| 8 × 2 | 1920 Hz | Weft | 2.093% | 44.42 mm |
| 8 × 2 | 1920 Hz | 45° | 3.851% | 52.91 mm |
| 16 × 4 | 3840 Hz | Warp | 0.749% | 31.92 mm |
| 16 × 4 | 3840 Hz | Weft | 1.986% | 44.19 mm |
| 16 × 4 | 3840 Hz | 45° | 3.964% | 53.88 mm |

The [tests](../tests/garment_weave.goose) also exchange the warp and
weft stiffnesses. At one second on the smaller grid, rotating the grain
by 90° gave 1.967% elongation and 42.795 mm sag. Exchanging the two
stiffnesses gave 1.965% and 42.798 mm. A separate affine stretch test
checks both axial readings and shear directly.

## Compare the same gesture

Each sleeve has 418 particles, the same gathers, four upper straps and
a fixed cuff. All three use 180 Hz, 12 structural passes and a 5% strain
threshold. The benchmark samples 61 poses at 30 fps. Shear is the root
mean square over all faces and samples. Speed is the largest particle
speed sampled after the 1.5 s stop.

| Fabric | Mass | Peak edge extension | RMS shear | Speed after stop |
| --- | ---: | ---: | ---: | ---: |
| Woven | 30.95 g | 16.0% | 0.0356 | 0.888 m/s |
| Denim | 110.36 g | 18.3% | 0.0396 | 0.626 m/s |
| Knit | 59.22 g | 14.9% | 0.0443 | 1.145 m/s |

No cuff drift or triangle intrusion was measured at these poses. The
heavy denim develops a large localized peak in the turn while damping
more quickly after the stop. Use the strip fixtures to isolate the
effect of direction. The gesture combines inertia, contact, bending,
stretch limits and attachment forces.
