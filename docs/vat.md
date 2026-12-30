# Bake vertex motion for games

Turn one deforming mesh into a rest surface and two float textures. This
works for [Bonbon](soft.md), [indexed cloth](garment.md), skinned characters and any
other surface whose vertices and faces keep their identities. The result
plays backwards, pauses and seeks without running a simulation in the engine.

| Rest | Impact | Recovery |
| --- | --- | --- |
| ![Candy aloft in Godot](gallery/vat-0.png) | ![Candy deformed on impact in Godot](gallery/vat-19.png) | ![Candy rebounding in Godot](gallery/vat-33.png) |

These are Godot 4 captures of the supplied shader. The bake contains
geometry and UVs. Vertex colors are omitted. Sampling into a reused mesh
clears its previous colors. Choose the surface material and lighting in
your engine.

For three synchronized surfaces, spray and an optional R8 foam mask, see [Breakwater](breakwater.md#what-the-engine-reads).

## Export a film

```sh
./goose-shot bonbon --export-vat build/bonbon.gsvat --vat-substeps 4
./goose-shot bonbon --at f0,f19,f33 --vat-instance 0 --vat-limit 2048 --vat-mib 8 --export-vat build/poses.gsvat
```

By default the CLI bakes instance zero over the entire film. Use an
instance index from `--scout`. World transforms are already applied, in
the same scene coordinates as the sampled geometry. Use a single output
and disable the shutter. A range or an ascending list of at least two
frames sets the keys. Time starts at zero on the first selected frame
and preserves the actual gaps between selected frames. The second command
above only records three poses. It skips the motion between them.

`--vat-substeps N` divides each selected interval into N equal-time
steps (1 to 64, default 1). The drawing function gets the exact
`Frame.time` in film seconds and the preceding integer `Frame.number`.
Animate by time to benefit from subframes. For K selected frames this
stores `(K-1)*N+1` keys. The first draw determines the full allocation
plan before evaluating the rest of the film. The CLI reports texture
dimensions and total file bytes on success.

Keep the selected instance, mesh index, vertex slots, both UV channels
and ordered triangles stable. A changed count, index triplet or UV reports
the first incompatible frame and sample. The file is replaced atomically
only after the whole bake succeeds. Moving positions alone cannot distinguish
a swap of otherwise identical vertices from intentional motion. If an
upstream tool can reorder vertices, pass persistent IDs with the API below.

## Bake from Goose

The API keeps the exact coordinate space of the supplied mesh. Use it for
character-local motion you intend to move around the level. This small
clip moves a cloth panel with fixed UVs and explicit source IDs.

```goose
import shot from "../src";

fn main() {
    var panel = Mesh {};
    plane(panel,1,1);
    let ids: i32[4] = [8,2,14,9];
    var clip = vat::Clip { limits:vat::Limits { side:1024,bytes:4194304 } };
    let plan = vat::estimate(panel.positions.len,panel.faces.len,2,false,clip.limits);
    assert(plan.status == vat::Status.Ok);
    assert(vat::record(clip,panel,0.0,ids).status == vat::Status.Ok);
    for &p in panel.positions { p.y += 0.3; }
    assert(vat::record(clip,panel,0.2,ids).status == vat::Status.Ok);
    var preview = Mesh {};
    assert(vat::sample(preview,clip,0.1));
    assert(vat::save("build/panel.gsvat",clip).len == 0);
}
```

Times are finite, nonnegative and strictly increasing. Use one distinct,
nonnegative i32 ID per render vertex, including UV or hard-normal splits.
Omitting IDs declares stable slot order. `record` checks all correspondence
before appending a sample. Its report gives a zero-based sample index and
a vertex or face when available. Stop on any error and use `vat::reason`
for the diagnostic. `vat::plan` measures a recorded clip and `vat::encode`
writes it to memory. Use `vat::save` for validated, atomic file output.

## Play in Godot 4

Copy [goose_vat.gd](../engine/godot/goose_vat.gd) and
[goose_vat.gdshader](../engine/godot/goose_vat.gdshader) into the same
project directory. Include `*.gsvat` in the export preset's non-resource
filters. A Node3D script can load and loop the bake as follows.

```gdscript
extends Node3D

const VAT = preload("res://goose_vat.gd")
var player := VAT.new()
var clock := 0.0

func _ready():
    var error := player.load_cache("res://bonbon.gsvat")
    if error != "":
        push_error(error)
        set_process(false)
        return
    add_child(player.model)
    player.material.set_shader_parameter("surface_roughness", 0.36)

func _process(delta):
    clock = fmod(clock + delta, player.times[-1])
    player.seek(clock)
```

The loader constructs an ArrayMesh from frame zero, reverses each
triangle for Godot's clockwise front faces and preserves vertex slots.
It sets the culling box from the swept bounds. The shader looks up
`VERTEX_ID` in two nearest, mipless RGBA32F textures. Keep the vertex order
intact through any mesh processing. The CPU method `player.vertex(i)`
returns a position and normal at the current time, useful for attachments
or collision proxies. The shader alone does not move physics geometry.
`player.ids[i]` maps a slot to its original ID. A failed reload keeps
the previous model available.

## Limits and interchange format

`vat::estimate(V,F,K,has_uv1,limits)` uses render vertices V, triangles F
and total stored samples K. Each texture dimension defaults to a maximum
of 4096 pixels and the whole file defaults to a limit of 256 MiB. The
hard caps are 16384 pixels and 512 MiB. Match the target's capabilities
with `--vat-limit`, `--vat-mib` and the loader's optional `max_side` and
`max_bytes`. These budgets exclude CPU staging, engine mesh buffers,
additional image copies and simulation memory.

For side limit L, width is `min(L,max(V,ceil(V*K/L)))` and height is
`ceil(V*K/width)`. A height above L fails. Both textures together occupy
`32*width*height` bytes. Add `64+4*K+12*V+12*F` bytes for metadata and
the mesh, plus `8*V` if UV1 exists. All numbers are little endian.

| Offset | Data |
| --- | --- |
| 0 | Eight ASCII bytes `GSVAT001` |
| 8 | Five u32 values V, F, K, width, height |
| 28 | u32 flags, bit 0 means UV1 present |
| 32 | Two float32 XYZ triples for the minimum and maximum across all poses |
| 56 | Two u32 values, first texture offset and total file bytes |
| 64 | K float32 sample times in seconds, V i32 IDs, V float32 UV pairs, optional V UV1 pairs, F i32 triangle triplets |
| First texture | Float32 XYZW positions, W = 1 |
| Second texture | Float32 XYZW unit normals, W = 0 |

For sample j and slot i, `k=j*V+i`. Address texel `(k%width,floor(k/width))`
from row zero. A sample can straddle rows. The unused tail is zero.
Sample zero supplies the rest geometry. Clamp out-of-range time and find
the two surrounding keys by binary search. Linearly blend positions and
renormalize linearly blended normals. Use the earlier normal when the
squared blended length is at most 1e-12.

## Accuracy at impact

Bonbon uses 2,263 vertices. At 30 Hz the 66-key file is 4,857,052 bytes.
At 120 Hz the 261-key file is 18,978,952 bytes. The table gives maximum
per-vertex Euclidean position error in metres and angular normal error
in degrees against freshly simulated geometry. Frame times use 30 fps.
The last probe jumps directly from frame 65 back to 19.

| Frame | 30 Hz distance | 30 Hz angle | 120 Hz distance | 120 Hz angle |
| --- | ---: | ---: | ---: | ---: |
| 0, 19, 33, 65 and 19 again | < 4e-9 | < 0.000004° | < 4e-9 | < 0.000004° |
| 19.5 | 0.025751 | 87.110° | < 4e-9 | < 0.000004° |
| 19.625 | 0.021184 | 31.201° | 1.34e-7 | 4.623° |
| 33.125 | 0.001671 | 0.790° | 1.72e-7 | 0.035° |
| 33.5 | 0.004388 | 1.786° | < 4e-9 | < 0.000004° |

Use four substeps for this impact. At a sharp fold, normals recomputed
from the moving surface can change far faster than a blend between two
stored normals. Check the actual motion before choosing a sample rate.

```sh
python3 tests/engine/vat.py
python3 tests/engine/vat.py --render
```

Both commands build the two bakes and run Godot's texture decoder against
the source and Goose interpolation probes. The second requires a display
and draws the shader with Godot's Compatibility renderer. It checks that
the silhouette moves and returns to the same place after a seek. The
pixel captures are in `build/engine/`.
