# The Atelier arm

A ceramic hand lifts, turns to show its back plate, pauses, drops and
stops abruptly. The arm is an animated game prop. Use the cutaway to
see the layers that drive its silhouette.

| Cutaway | Sleeve removed | Dressed |
| --- | --- | --- |
| ![Exposed flexor, tendon, padding, skin and cuff](gallery/gesture-1.png) | ![Painted landmarks after the palm turn](gallery/gesture-40.png) | ![Folded sleeve around the bent elbow](gallery/gesture-63.png) |

```sh
film=examples/rig/gesture.goose
./goose-shot "$film" --at f0,f18,f27,f42,f48,f60 --size 576x384 --spp 24 --stills build/atelier
./goose-shot "$film" --at f27 --set cutaway=1 --size 576x384 --spp 24 --still build/inside.png
./goose-shot "$film" --at f27 --set mask=40 --size 576x384 --spp 24 --still build/markers.png
./goose-shot "$film" --at f18 --set mask=3 --set reduced=1 --still build/anatomy.png
```

Add the bits in `mask` to choose what the [film](../examples/rig/gesture.goose)
draws. Use an integer from 1 to 63. Keep `cutaway=0` for intact surfaces.
The cutaway removes rows of faces only after simulation.

| Bit | Layer |
| --- | --- |
| 1 | Bones |
| 2 | Flexor, extensor and their tendons |
| 4 | Outer surface of the fat layer |
| 8 | Sliding skin and painted landmarks |
| 16 | Sewn sleeve |
| 32 | Shoulder hardware and articulated palm with a rigid glove |

The default 63 draws everything. Use 47 to keep every layer except
the sleeve. Visibility never changes how the arm moves.

## Follow one tick

The [study](../studies/gesture.goose) is a single instance in model space.
Lengths are metres, angles radians and time seconds. Frame numbers are
zero based at 30 fps. The simulation runs at 60 Hz. `gesture::seek(tick,
reduced)` takes an integer from 0 to 120. It reuses forward progress,
does nothing on a repeated sample and replays from rest on a rewind or
resolution change. The film rounds to the nearest tick.

1. Pose the [skeleton and its visible bones](bones.md). The elbow
   flexes to 1.49 radians between frames 3 and 18. The palm rolls
   1.28 radians through frame 27. Hold until 36, then lower the shoulder
   and straighten the elbow through 48. Only the secondary layers move
   between frames 48 and 60.
2. Follow the [muscle and tendon](muscle.md) landmarks. Drive the flexor's
   effort from the bend and let the opposing muscle relax. Shape the
   shoulder-to-wrist support around both profiles.
3. Attach [fat](fat.md) to that support with 8 mm of padding in the middle
   of the upper arm and 2 mm at the ends. Step the damped lag once.
4. Bind the [skin](skin.md) 3.5 mm above the padded surface. Allow 2 mm
   of sliding and apply residual bend and bend-plus-turn sculpts.
5. [Drive the sleeve](garment-motion.md) from triangle frames on this
   **final skin**. The cuff follows exactly. Pins at the shoulder pull
   with weight 0.57. Five capsules follow the joints with 5 mm of extra
   clearance. Gathered rows outside the elbow supply slack. Both the
   mask and the cutaway leave the full pin surface available.

This is a one-way art rig. The cloth cannot push the skin. The open ends,
simple colliders, elastic fabric and sculpted envelope are choices for
this movement. Inspect new poses before reusing them.

## Measure the movement

```sh
scripts/build bench/gesture.goose build/gesture-bench
build/gesture-bench --allow-files . --
```

The [benchmark](../bench/gesture.goose) checks all 121 ticks in each
resolution. The [audit](../studies/inspect_arm.goose) compares elbow and
wrist landmarks, tendon endpoints and the muscles' integrated profile
volumes. It sums signed triangular prisms between the support and
padding. It tests skin edges against padded triangles and the reverse.
It measures distances between the triangles of adjacent layers, including
edge pairs. Between solver probes, the triangle gaps can be smaller.
These measurements cover the sampled poses. They do not bound
intersections between ticks or sleeve self-contact.

| Extreme over the movement | Full | Reduced |
| --- | ---: | ---: |
| Support / skin / cloth vertices | 777 / 2,993 / 504 | 360 / 360 / 270 |
| Padding at rest, minimum to maximum (ml) | 387.66, 384.50 to 410.48 | 379.23, 376.19 to 399.90 |
| Padding lag / skin slide (mm) | 2.24 / 1.13 | 2.14 / 1.76 |
| Minimum padding / skin solver probe gaps (mm) | 2.00 / 1.94 | 2.00 / 1.94 |
| Minimum support to padding triangle gap (mm) | 1.92 | 1.83 |
| Minimum padding to skin triangle gap (mm) | 1.75 | 1.34 |
| Minimum skin to cloth triangle gap (mm) | 2.03 | 2.85 |
| Weighted shoulder pin drift (mm) | 1.70 | 1.35 |
| Peak edge extension | 27.58% | 24.56% |
| Cloth speed after stop (m/s) | 2.10 | 1.54 |

Both runs kept the joint discrepancy below 0.00007 mm. The wrist
travelled at most 37.58 mm per tick and stayed still after frame 48.
Tendon, cuff and seam drift were zero. Peak relative muscle volume error
was 3.58 × 10⁻⁷. The padding can change volume. No crossing was found
between skin and padding. Rewinding directly to frame 18 reproduced the
sequential joints, both muscle section arrays, padding positions and
skin and cloth positions and normals byte for byte. Switching resolution
at frame 18 and then switching back also reproduced that pose.

One release run through goose-to-wasm and wtime averaged these costs over
120 advancing ticks. Timing excludes audits, rendering and initialization.
Bytes count live array contents including solver buffers and output
meshes. Allocator slack, transient scratch, drawing assets and the VM
are excluded.

| Layer | Full ms/tick | Bytes | Reduced ms/tick | Bytes |
| --- | ---: | ---: | ---: | ---: |
| Rig | 0.021 | 2,611 | 0.010 | 2,611 |
| Muscles and support | 0.961 | 44,260 | 0.874 | 21,364 |
| Padding | 2.797 | 180,636 | 1.199 | 83,136 |
| Skin | 10.720 | 842,012 | 1.562 | 104,576 |
| Sleeve | 14.420 | 159,138 | 7.419 | 84,342 |
| Total | 28.919 | 1,228,657 | 11.064 | 296,029 |

Setup took 46.6 ms full and 19.7 ms reduced. The reduced preset removes
one skin subdivision and uses fewer limb and garment rows. It retains
the same time step and solver passes. It runs about 2.6× faster here,
with coarser folds and a smaller reaction to the stop.

## Bake the two moving surfaces for Godot

The [vertex animation texture exporter](vat.md) takes the first instance.
Bake each moving layer separately with two samples per film frame. Both
files carry the same 121 times. The ornamental hardware, underlayers and
film materials are omitted. The UVs remain available for game materials.

```sh
film=examples/rig/gesture.goose
./goose-shot "$film" --set mask=8 --export-vat build/skin.gsvat --vat-substeps 2
./goose-shot "$film" --set mask=16 --export-vat build/sleeve.gsvat --vat-substeps 2
python3 tests/engine/gesture.py
# With a display, also draw and verify the spatial shader.
python3 tests/engine/gesture.py --render
```

Copy both caches, `engine/godot/goose_vat.gd` and its `.gdshader` into
a Godot 4 project root. Add `*.gsvat` to its non-resource export filter.
Attach this script to a Node3D and set `cloth.model.visible` as desired.

```gdscript
extends Node3D
const VAT = preload("res://goose_vat.gd")
var skin := VAT.new()
var cloth := VAT.new()
var elapsed := 0.0

func _ready():
    for key in ["skin", "sleeve"]:
        var player = skin if key == "skin" else cloth
        var error: String = player.load_cache("res://%s.gsvat" % key)
        if error:
            push_error(error)
            set_process(false)
            return
        add_child(player.model)
    cloth.material.set_shader_parameter("base_color", Color("29989b"))

func _process(delta):
    elapsed = minf(2.0, elapsed + delta)
    skin.seek(elapsed)
    cloth.seek(elapsed)
```

| Godot rest | Maximum bend | Stop |
| --- | --- | --- |
| ![Rest shader pose](gallery/gesture-godot-0.png) | ![Bent shader pose](gallery/gesture-godot-18.png) | ![Lowered shader pose](gallery/gesture-godot-48.png) |

The [Godot check](../tests/engine/gesture.gd) reads the exported textures
and compares every vertex at all 121 times with [direct Goose
samples](../tests/gesture.goose). On Godot 4.7.2 Compatibility the maximum
position deviations were as follows.

| Layer | File bytes | Rest (mm) | Bend (mm) | Stop (mm) | Any tick (mm) | Worst normal angle |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Skin | 11,694,480 | 0 | 0.000060 | 0.000075 | 0.000147 | 0.000025° |
| Sleeve | 1,968,644 | 0 | 0.000067 | 0.000075 | 0.000134 | 0.000163° |

The combined size is 13,663,124 bytes. Each vertex reads two positions
and two normals from floating-point textures with linear interpolation
in time. The display check renders both layers through the shader and
verifies the silhouette repeats after seeking back to the bend. The
deviation numbers use Godot's CPU texture probes at simulation ticks.
Between them the engine interpolates, while the film rounds to a tick.
