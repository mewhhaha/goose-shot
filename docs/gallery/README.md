# Films made in Goose

[Play all twelve films in the showcase](https://mewhhaha.github.io/goose-shot/#showcase).
Each film opens with links to its Goose source, a guide and the full-size still.
Copy the address while a film is open to share it, as in
[Tide](https://mewhhaha.github.io/goose-shot/#film/tide) or
[the reel](https://mewhhaha.github.io/goose-shot/#reel).
The [paper](../flight.goose) and [porcelain](../glide.goose) geese on the
homepage are Goose scenes too.

The [Postmark character demo](https://mewhhaha.github.io/goose-shot/postmark.html)
includes the [walk](postmark.mp4), a [slow-motion impact comparison](postmark-impact.mp4)
and the [Catch muscle study](catch.mp4). The [site guide](../site/README.md#rebuild-postmark)
explains how to render those clips and posters. The game previews use Godot.

In [Footfall](../footfall.md), compare the [dog](footfall-dog.png),
[cat](footfall-cat.png) and [horse](footfall-horse.png) skins. Generate
each still with `./scripts/footfall-clips dog --poster`, substituting
the animal name.

Run `./scripts/gallery` from the repository root to reproduce the showcase
stills in `build/gallery/`. It uses four workers and
the films' lighting, cameras, exposure and grades. The script sets the
denoising strength for each shot. It takes several minutes on a four-CPU machine.

[![Tide, three glowing lanterns on a rippled pool](tide.png)](../../examples/tide.goose)

[Tide](../../examples/tide.goose) uses a simulated pool to float lanterns
on three crossing waves. Frame 0, 960 × 540, 96 samples and two bounces.

| [Kinetic](../../examples/kinetic.goose) · frame 27 | [Puff](../../examples/puff.goose) · frame 21 |
| --- | --- |
| ![An articulated lamp with a brass lens hovering above a dial](kinetic.png) | ![A chick with a windblown crest and thousands of fine gold strands](puff.png) |
| [Cascade](../../examples/cascade.goose) · frame 40 | [Silk](../../examples/silk.goose) · frame 31 |
| ![Porcelain dominoes falling in an arc](cascade.png) | ![A blue cloth draped over a sphere](silk.png) |
| [Celadon](../../examples/celadon.goose) · frame 57 | [Endgame](../../examples/endgame.goose) · frame 29 |
| ![A lathed ceramic cup with a green glaze](celadon.png) | ![Chess pieces on a marble board](endgame.png) |
| [Estuary](../../examples/estuary.goose) · frame 38 | [Orbit](../../examples/orbit.goose) · frame 12 |
| ![A carved limestone sculpture](estuary.png) | ![A blue torus wrapped around a floating orange sphere](orbit.png) |

[Port Celadon from Bloodshot](../from-bloodshot.md) walks through the cup
study. [Open the full frame](celadon.png) to inspect the green glaze and
soft shadows at 1920 × 1080, 48 samples per pixel and five bounces.
[Watch the complete camera lift in preview mode](celadon-preview.mp4)
to see the reflection sweep across the glaze. The two-second clip has
120 frames at 60 fps. It uses four samples per pixel and shared lighting.

```sh
./goose-shot movie celadon build/lighting-preview.mp4 --preview \
    --size 1920x1080 --seed 191 --shutter 0
```

Compare [two sun sizes over the chessboard](../films.md#light-a-scene-with-the-sun)
to see how angular radius changes shadow edges and specular highlights.

[Download Cascade as an animated GLB](cascade.glb) to inspect the falling
dominoes in a 3D viewer. The [export guide](../interchange.md#export-a-transform-animation)
shows how to reproduce all 72 keys per moving channel at 30 fps and bring
the motion back into the film. [Push the first domino in Godot](../cascade.md)
to compare live physics and playback from this same GLB.

## Motion studies

| [Bonbon](../../examples/bonbon.goose) · frame 19 | [Bonbon](../../examples/bonbon.goose) · frame 33 |
| --- | --- |
| ![A candy compressing against a plinth](bonbon.png) | ![The candy rebounds into the air](rebound.png) |

[Bonbon](../soft.md) follows the compression and rebound of a flexible
shell. Both views use 768 × 432, 24 samples per pixel and one bounce.

[![A jade block split into 26 gold-faced shards](jade.png)](../../examples/jade.goose)

[Jade](../fracture.md) assigns a separate material to each cut and uses
rigid bodies to move the pieces. Frame 46, 960 × 540, 24 samples and two bounces.

[![A warm disk of light behind a small windblown copper tree](ember.png)](../../examples/ember.goose)

[Ember](../foliage.md) sways the trunk, branches and folded leaves with
one wind vector. Frame 36, 640 × 360, 12 samples and one bounce.

## Motion

[Watch the 16-second reel](reel.mp4) or render it with `./scripts/reel`.
The [edit list](../../scripts/reel) sets the first and last frame, spatial
samples, bounces and filter for each shot. FFmpeg joins two encoded sections
without re-encoding. The output is a silent H.264 movie at
640 × 360 and 24 fps. Each cut uses consecutive source frames, so footage
from a 30 or 60 fps film plays more slowly here.

The [reel script](https://github.com/mewhhaha/goose-shot/blob/e80533f/scripts/reel)
and the Kinetic export below convert full-range RGB to video-range Rec. 709
and tag both clips with the sRGB transfer curve used by the films.

```sh
./scripts/reel --draft
./scripts/reel
```

The quick cut writes `build/reel-draft.mp4` at 320 × 180 with one sample
per pixel, one bounce and one denoising pass. Both versions use the same
384 frames. The full cut writes `build/reel.mp4`. Supply a different output
path as the last argument to keep a second copy. Set `SHOT_JOBS` to change
the number of workers.

| Start | Film | Source frames | Detail |
| ---: | --- | ---: | --- |
| 0 s | [Orbit](../../examples/orbit.goose) | 2–31 | A blue hoop rolls around an orange sphere |
| 1.25 s | [Kinetic](../../examples/kinetic.goose) | 12–41 | The lamp tracks the dial |
| 2.5 s | [Cascade](../../examples/cascade.goose) | 22–51 | A rigid body chain reaction |
| 3.75 s | [Endgame](../../examples/endgame.goose) | 16–45 | The focus shifts across the chessboard |
| 5 s | [Celadon](../../examples/celadon.goose) | 23–52 | A rising camera reveals the glazed interior |
| 6.25 s | [Estuary](../../examples/estuary.goose) | 24–53 | The camera circles carved limestone |
| 7.5 s | [Silk](../../examples/silk.goose) | 12–41 | Cloth slides over a sphere |
| 8.75 s | [Puff](../../examples/puff.goose) | 18–47 | A blink and a windblown crest |
| 10 s | [Tide](../../examples/tide.goose) | 0–47 | Reflections bend around three paper lanterns |
| 12 s | [Bonbon](../../examples/bonbon.goose) | 7–36 | A striped candy compresses on impact and rebounds |
| 13.25 s | [Jade](../../examples/jade.goose) | 11–46 | A fractured stone reveals its gold cut faces |
| 14.75 s | [Ember](../../examples/ember.goose) | 21–50 | The wind lifts a crown of copper leaves |

### Kinetic at its original frame rate

[Download Kinetic as a three-second MP4](kinetic.mp4). The animation
uses inverse kinematics to guide a lens around a dial. A skinned cable
follows the joints. The clip has 90 silent frames at 30 fps, rendered at 16 samples per pixel.

```sh
./goose-shot movie kinetic build/kinetic.mp4 --size 640x360 --spp 16 \
    --bounces 1 --denoise 0.94 --jobs 4
```

[Direct a film](../films.md) · [Return to the project](../../README.md)
