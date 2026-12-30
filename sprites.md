# Sprite atlases

A sprite atlas stores one animation in an RGBA PNG. Its JSON companion
describes the playback time, anchor and pixel rectangle of each frame.
Both files have the same stem.

![Seven pickup frames in a three-column sheet. The fourth frame is an intentional blink.](sprite-sheet.png)

```sh
./goose-shot examples/game/pickup.goose --atlas build/shard.png \
    --at f0,f1,f3,f5,f7,f9,f11 --columns 3 --padding 2 --extrude 2 --pivot 48,68
```

This packs the [floating pickup](../examples/game/pickup.goose) into
`build/shard.png` and writes `build/shard.json`. The seven cells play for
one second at 12 ticks per second. Cell four holds two ticks of transparent
pixels. Two cells in the last row have no metadata and never play.

## Select frames and place the pivot

Use `--range 4:8` for five consecutive frames or an increasing `--at` list
for selected poses. The default is the whole film. Each selected pose stays
visible until the next source frame number. The last pose lasts one tick.
For example, frames 1 and 4 play for three ticks and one tick respectively.
There is no gap at the start of playback. The pivot stays in the same place
even when a frame is empty. Choose an [orthographic camera](films.md#fixed-scale-isometric-tiles)
for a consistent number of pixels per world unit.

| Option | Default | Meaning |
| --- | --- | --- |
| `--columns N` | Automatic | Fill left to right, then top to bottom. Automatic mode aims for a square image within the size limit. |
| `--padding N` | 1 | Clear pixels on each side outside the extrusion. |
| `--extrude N` | 1 | Copies of the nearest edge texel on each side, including corners. |
| `--pivot X,Y` | Cell center | Anchor in source pixels from the top left. Fractional values are allowed. |
| `--atlas-limit N` | 8192 | Maximum width and height in pixels. Set a smaller value for the target device. |

The frame size comes from `--size` and optional `--crop`. Cropped frames
measure the pivot from the crop's upper-left edge. The first pixel center
is at (0.5, 0.5). To draw a frame, place the upper-left edge at the world
anchor minus the pivot. No trimming or frame-dependent centering is applied.

Each cell reserves `2 × (padding + extrusion)` extra pixels along each axis.
One extruded pixel covers a bilinear sample footprint up to each rectangle
edge at mip level zero. Use the inner rectangles as UV bounds. Disable
automatic mipmaps on the packed sheet or build each level per cell and
repeat the borders. Coarser levels generated across the whole sheet can
mix neighboring cells.

The packer checks dimensions before rendering. The hard limit is 8192 ×
8192, or 256 MiB of raw RGBA8, and at most 65,536 frames. A sheet and one
frame's render buffers are held in memory. Before rendering, the CLI checks
the layout, 32-bit frame numbers and rate, and both output paths. An invalid
layout or a directory at either path leaves existing files unchanged.
PNG and JSON are each replaced atomically. If either save
fails, regenerate both together before use.

## Read the version 1 format

| JSON field | Meaning |
| --- | --- |
| `image`, `size` | Sibling PNG filename and full texture size in pixels. |
| `origin`, `alpha`, `color_space` | `top-left`, `straight`, and `srgb` or `linear`. Alpha is always linear coverage. |
| `source_size`, `pivot` | Width and height before padding, and the shared anchor in source pixels. |
| `columns`, `rows`, `padding`, `extrude` | Grid size and the two border widths per side. |
| `fps` | Number of source ticks per second. |
| `frames[i].source`, `rect` | Original frame number and the inner rectangle `[x,y,width,height]` in pixels. |
| `frames[i].ticks`, `seconds` | Integer duration and its equivalent in seconds. Use ticks to avoid cumulative rounding drift. |

The CLI uses the same [coverage and display pipeline](images.md#transparent-sprites)
as loose PNGs. For a custom baker, `sprite::plan` checks the layout without
allocating an image. Call `sprite::begin`, then `sprite::push` with each
source number and tightly packed straight RGBA8, then `sprite::save`.
Use `sprite::rect` for each inner rectangle.

## Play in Godot 4

Copy [sprite_sheet.gd](../examples/game/sprite_sheet.gd), `shard.json`
and `shard.png` into a project. This runtime loader reads the original
PNG bytes. Include the raw PNG and JSON files in exported game packages.
It expects an sRGB sheet and creates an `AnimatedSprite2D` with the shared
pivot, a filtered `AtlasTexture` for each region and durations in source ticks.

```gdscript
extends Node2D
const Sheet = preload("res://sprite_sheet.gd")

func _ready():
    var pickup := Sheet.create("res://shard.json")
    if pickup != null:
        add_child(pickup)
        pickup.position = Vector2(180, 110)
```

Run `python3 tests/engine/sprites.py` with Godot 4 installed to check
two complete loops at a fixed 120 Hz, including the blank frame and a
scaled root. The loader also rejects inconsistent frame durations, fractional
rectangle coordinates and out-of-bounds pivots. The standard test suite
independently decodes the sheet and
loose PNGs and compares their pixels.
